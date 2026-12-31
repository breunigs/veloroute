use std::collections::{HashMap, HashSet};
use std::fs;
use std::io::{BufWriter, Write};

use flate2::read::GzDecoder;
use flate2::write::GzEncoder;
use flate2::Compression;
use rayon::prelude::*;
use rustler::NifResult;
use serde::{Deserialize, Serialize};

// ── Data structures ────────────────────────────────────────────────────

type Pt = [f64; 2];

// Hamburg approximate meters per degree
const KX: f64 = 66_200.0;
const KY: f64 = 111_320.0;

// Grid cell size ~5m in degrees
const CELL_X: f64 = 5.0 / KX;
const CELL_Y: f64 = 5.0 / KY;

// Thresholds
const MATCH_DIST_M: f64 = 3.0;
const ANGLE_THRESH_RAD: f64 = 15.0 * std::f64::consts::PI / 180.0;

// Within one knoten: a line is a duplicate if DUP_COVER of it lies within DUP_TOL_M of a longer line.
const DUP_TOL_M: f64 = 0.03;
const DUP_COVER: f64 = 0.95;
const DUP_CELL_M: f64 = 2.0;
const UNTRACE_MAX_GAP_M: f64 = 0.5;

// DEBUG: only process these knotennummern (empty = process all)
const DEBUG_ONLY: &[&str] = &["0716", "1060", "0036"];

#[derive(Deserialize, Serialize)]
struct GeoJson {
    #[serde(rename = "type")]
    typ: String,
    features: Vec<Feature>,
}

#[derive(Deserialize, Serialize)]
struct Feature {
    #[serde(rename = "type")]
    typ: String,
    #[serde(default, skip_serializing_if = "Option::is_none")]
    id: Option<serde_json::Value>,
    geometry: Geometry,
    properties: Properties,
}

#[derive(Deserialize, Serialize)]
struct Geometry {
    #[serde(rename = "type")]
    typ: String,
    coordinates: Vec<Vec<Vec<f64>>>,
}

#[derive(Deserialize, Serialize)]
struct Properties {
    knotennummer: String,
    dwg_name: String,
    polizeidatum: String,
    lsbgdatum: String,
    obreite: String,
}

struct GroupInfo {
    feature_indices: Vec<usize>,
    aabb: AABB,
    timestamp: Option<i64>,
}

#[derive(Clone, Copy)]
struct AABB {
    min_x: f64,
    min_y: f64,
    max_x: f64,
    max_y: f64,
}

// A segment between two consecutive points in a line
struct Seg {
    mid: Pt,
    angle: f64,
    length: f64,
    feature_idx: usize,
    line_idx: usize,
}

// ── AABB ───────────────────────────────────────────────────────────────

impl AABB {
    fn new() -> Self {
        AABB {
            min_x: f64::INFINITY,
            min_y: f64::INFINITY,
            max_x: f64::NEG_INFINITY,
            max_y: f64::NEG_INFINITY,
        }
    }

    fn expand_point(&mut self, x: f64, y: f64) {
        self.min_x = self.min_x.min(x);
        self.min_y = self.min_y.min(y);
        self.max_x = self.max_x.max(x);
        self.max_y = self.max_y.max(y);
    }

    fn expand(&mut self, other: &AABB) {
        self.min_x = self.min_x.min(other.min_x);
        self.min_y = self.min_y.min(other.min_y);
        self.max_x = self.max_x.max(other.max_x);
        self.max_y = self.max_y.max(other.max_y);
    }

    fn overlaps(&self, other: &AABB) -> bool {
        self.min_x <= other.max_x
            && self.max_x >= other.min_x
            && self.min_y <= other.max_y
            && self.max_y >= other.min_y
    }
}

fn compute_aabb(coordinates: &[Vec<Vec<f64>>]) -> AABB {
    let mut aabb = AABB::new();
    for line in coordinates {
        for pt in line {
            if pt.len() >= 2 {
                aabb.expand_point(pt[0], pt[1]);
            }
        }
    }
    aabb
}

// ── Grid spatial index ────────────────────────────────────────────────

struct GridIndex {
    cells: HashMap<(i32, i32), Vec<usize>>,
}

impl GridIndex {
    fn new() -> Self {
        GridIndex {
            cells: HashMap::new(),
        }
    }

    fn cell_key(x: f64, y: f64) -> (i32, i32) {
        ((x / CELL_X).floor() as i32, (y / CELL_Y).floor() as i32)
    }

    fn insert(&mut self, x: f64, y: f64, idx: usize) {
        let key = Self::cell_key(x, y);
        self.cells.entry(key).or_default().push(idx);
    }

    fn query_neighborhood(&self, x: f64, y: f64) -> impl Iterator<Item = usize> + '_ {
        let (cx, cy) = Self::cell_key(x, y);
        (-1..=1).flat_map(move |dx| {
            (-1..=1).flat_map(move |dy| {
                self.cells
                    .get(&(cx + dx, cy + dy))
                    .map(|v| v.as_slice())
                    .unwrap_or(&[])
                    .iter()
                    .copied()
            })
        })
    }
}

// ── Segment extraction ────────────────────────────────────────────────

fn collect_segments(features: &[Feature], feature_indices: &[usize]) -> Vec<Seg> {
    let mut segs = Vec::new();
    for &fi in feature_indices {
        let feat = &features[fi];
        for (li, line) in feat.geometry.coordinates.iter().enumerate() {
            for si in 0..line.len().saturating_sub(1) {
                if line[si].len() < 2 || line[si + 1].len() < 2 {
                    continue;
                }
                let mid = [
                    (line[si][0] + line[si + 1][0]) / 2.0,
                    (line[si][1] + line[si + 1][1]) / 2.0,
                ];
                let dx = (line[si + 1][0] - line[si][0]) * KX;
                let dy = (line[si + 1][1] - line[si][1]) * KY;
                let angle = dy.atan2(dx);
                let length = (dx * dx + dy * dy).sqrt();
                segs.push(Seg {
                    mid,
                    angle,
                    length,
                    feature_idx: fi,
                    line_idx: li,
                });
            }
        }
    }
    segs
}

fn build_grid(segs: &[Seg]) -> GridIndex {
    let mut grid = GridIndex::new();
    for (i, s) in segs.iter().enumerate() {
        grid.insert(s.mid[0], s.mid[1], i);
    }
    grid
}

// ── Geometry helpers ──────────────────────────────────────────────────

fn dist_m(a: Pt, b: Pt) -> f64 {
    let dx = (b[0] - a[0]) * KX;
    let dy = (b[1] - a[1]) * KY;
    (dx * dx + dy * dy).sqrt()
}

/// Direction-agnostic angle difference in [0, PI/2].
/// Segments A→B and B→A are the same line, so 180° apart = 0 difference.
fn angle_diff(a: f64, b: f64) -> f64 {
    let d = (a - b).rem_euclid(std::f64::consts::PI);
    d.min(std::f64::consts::PI - d)
}

// ── Duplicate detection (per-line) ────────────────────────────────────

fn seg_has_match(sl: &Seg, winner_segs: &[Seg], winner_grid: &GridIndex) -> bool {
    for idx in winner_grid.query_neighborhood(sl.mid[0], sl.mid[1]) {
        let sw = &winner_segs[idx];
        if angle_diff(sl.angle, sw.angle) > ANGLE_THRESH_RAD {
            continue;
        }
        let (short, long) = if sl.length < sw.length {
            (sl.length, sw.length)
        } else {
            (sw.length, sl.length)
        };
        if long > 0.01 && short / long < 0.5 {
            continue;
        }
        if dist_m(sl.mid, sw.mid) <= MATCH_DIST_M {
            return true;
        }
    }
    false
}

/// Returns set of (feature_idx, line_idx) for lines where >50% of segments match.
fn find_duplicate_lines(
    loser_segs: &[Seg],
    winner_segs: &[Seg],
    winner_grid: &GridIndex,
) -> HashSet<(usize, usize)> {
    // Group segments by (feature_idx, line_idx), count matches per line
    let mut line_counts: HashMap<(usize, usize), (usize, usize)> = HashMap::new(); // (total, matched)

    for sl in loser_segs {
        let key = (sl.feature_idx, sl.line_idx);
        let entry = line_counts.entry(key).or_insert((0, 0));
        entry.0 += 1;
        if seg_has_match(sl, winner_segs, winner_grid) {
            entry.1 += 1;
        }
    }

    line_counts
        .into_iter()
        .filter(|&(_, (total, matched))| matched * 2 > total) // >50%
        .map(|(key, _)| key)
        .collect()
}

// ── Self overlap and duplicates within a knoten ──────────────────────

fn to_m(p: &[f64]) -> Pt {
    [p[0] * KX, p[1] * KY]
}

fn seg_len(a: Pt, b: Pt) -> f64 {
    ((b[0] - a[0]).powi(2) + (b[1] - a[1]).powi(2)).sqrt()
}

fn line_len(c: &[Pt]) -> f64 {
    c.windows(2).map(|w| seg_len(w[0], w[1])).sum()
}

/// Parameter interval of p→q within DUP_TOL_M of segment a→b; round ends only where `round_a`/`round_b`.
fn capsule_interval(p: Pt, q: Pt, a: Pt, b: Pt, round_a: bool, round_b: bool) -> Option<(f64, f64)> {
    let tol = DUP_TOL_M;
    let d = [q[0] - p[0], q[1] - p[1]];
    let mut lo = f64::INFINITY;
    let mut hi = f64::NEG_INFINITY;
    let sl = seg_len(a, b);
    if sl > 1e-12 {
        let e = [(b[0] - a[0]) / sl, (b[1] - a[1]) / sl];
        let u0 = (p[0] - a[0]) * e[0] + (p[1] - a[1]) * e[1];
        let v0 = -(p[0] - a[0]) * e[1] + (p[1] - a[1]) * e[0];
        let du = d[0] * e[0] + d[1] * e[1];
        let dv = -d[0] * e[1] + d[1] * e[0];
        let (mut t0, mut t1) = (0.0f64, 1.0f64);
        for (x0, dx, min, max) in [(u0, du, 0.0, sl), (v0, dv, -tol, tol)] {
            if dx.abs() < 1e-15 {
                if x0 < min || x0 > max {
                    t0 = 1.0;
                    t1 = 0.0;
                }
            } else {
                let (ta, tb) = ((min - x0) / dx, (max - x0) / dx);
                t0 = t0.max(ta.min(tb));
                t1 = t1.min(ta.max(tb));
            }
        }
        if t0 <= t1 {
            lo = lo.min(t0);
            hi = hi.max(t1);
        }
    }
    for (c, round) in [(a, round_a), (b, round_b)] {
        if !round {
            continue;
        }
        let f = [p[0] - c[0], p[1] - c[1]];
        let qa = d[0] * d[0] + d[1] * d[1];
        let qb = 2.0 * (f[0] * d[0] + f[1] * d[1]);
        let qc = f[0] * f[0] + f[1] * f[1] - tol * tol;
        if qa < 1e-15 {
            if qc <= 0.0 {
                lo = lo.min(0.0);
                hi = hi.max(1.0);
            }
            continue;
        }
        let disc = qb * qb - 4.0 * qa * qc;
        if disc < 0.0 {
            continue;
        }
        let r = disc.sqrt();
        let (t0, t1) = (((-qb - r) / (2.0 * qa)).max(0.0), ((-qb + r) / (2.0 * qa)).min(1.0));
        if t0 <= t1 {
            lo = lo.min(t0);
            hi = hi.max(t1);
        }
    }
    (lo <= hi).then_some((lo, hi))
}

/// Length of `line` within DUP_TOL_M of the segments `segs` of `other` (flat ends at the ends of `other`).
fn covered_len(line: &[Pt], other: &[Pt], segs: &[usize]) -> f64 {
    let last = other.len() - 2;
    let mut total = 0.0;
    let mut iv: Vec<(f64, f64)> = Vec::new();
    for w in line.windows(2) {
        iv.clear();
        for &si in segs {
            if let Some(x) = capsule_interval(w[0], w[1], other[si], other[si + 1], si > 0, si < last) {
                iv.push(x);
            }
        }
        iv.sort_by(|x, y| x.0.total_cmp(&y.0));
        let (mut cov, mut end) = (0.0, f64::NEG_INFINITY);
        for &(lo, hi) in &iv {
            if hi > end {
                cov += hi - lo.max(end);
                end = hi;
            }
        }
        total += cov * seg_len(w[0], w[1]);
    }
    total
}

fn uncovered(short: &[Pt], long: &[Pt]) -> f64 {
    let segs: Vec<usize> = (0..long.len() - 1).collect();
    line_len(short) - covered_len(short, long, &segs)
}

/// Range of points to keep after dropping the part before or after a turnaround that runs back over the rest.
fn untrace(c: &[Pt]) -> (usize, usize) {
    let (mut a, mut b) = (0, c.len());
    'outer: loop {
        let v = &c[a..b];
        for t in 1..v.len().saturating_sub(1) {
            let (ux, uy) = (v[t][0] - v[t - 1][0], v[t][1] - v[t - 1][1]);
            let (wx, wy) = (v[t + 1][0] - v[t][0], v[t + 1][1] - v[t][1]);
            let (lu, lw) = (ux.hypot(uy), wx.hypot(wy));
            if lu < 1e-6 || lw < 1e-6 || (ux * wx + uy * wy) / (lu * lw) > -0.985 {
                continue;
            }
            let (head, tail) = (&v[..=t], &v[t..]);
            let head_short = line_len(head) <= line_len(tail);
            let (short, long) = if head_short { (head, tail) } else { (tail, head) };
            let max_gap = ((1.0 - DUP_COVER) * line_len(short)).min(UNTRACE_MAX_GAP_M);
            if uncovered(short, long) <= max_gap {
                if head_short {
                    a += t;
                } else {
                    b = a + t + 1;
                }
                continue 'outer;
            }
        }
        return (a, b);
    }
}

/// Per line: whether DUP_COVER of it lies within DUP_TOL_M of one longer line (ties: the earlier line wins).
fn duplicates(lines: &[Vec<Pt>]) -> Vec<bool> {
    let cell = |x: f64| (x / DUP_CELL_M).floor() as i32;
    let lens: Vec<f64> = lines.iter().map(|c| line_len(c)).collect();
    let mut grid: HashMap<(i32, i32), Vec<(usize, usize)>> = HashMap::new();
    for (li, c) in lines.iter().enumerate() {
        for (si, w) in c.windows(2).enumerate() {
            let (x0, x1) = (w[0][0].min(w[1][0]) - DUP_TOL_M, w[0][0].max(w[1][0]) + DUP_TOL_M);
            let (y0, y1) = (w[0][1].min(w[1][1]) - DUP_TOL_M, w[0][1].max(w[1][1]) + DUP_TOL_M);
            for cx in cell(x0)..=cell(x1) {
                for cy in cell(y0)..=cell(y1) {
                    grid.entry((cx, cy)).or_default().push((li, si));
                }
            }
        }
    }
    (0..lines.len())
        .into_par_iter()
        .map(|a| {
            if lens[a] <= 0.0 {
                return false;
            }
            let mut cand: HashMap<usize, Vec<usize>> = HashMap::new();
            for w in lines[a].windows(2) {
                let (x0, x1) = (w[0][0].min(w[1][0]), w[0][0].max(w[1][0]));
                let (y0, y1) = (w[0][1].min(w[1][1]), w[0][1].max(w[1][1]));
                for cx in cell(x0)..=cell(x1) {
                    for cy in cell(y0)..=cell(y1) {
                        for &(b, si) in grid.get(&(cx, cy)).map(|v| v.as_slice()).unwrap_or(&[]) {
                            if b != a && (lens[b] > lens[a] || (lens[b] == lens[a] && b < a)) {
                                cand.entry(b).or_default().push(si);
                            }
                        }
                    }
                }
            }
            cand.into_iter().any(|(b, mut segs)| {
                segs.sort_unstable();
                segs.dedup();
                covered_len(&lines[a], &lines[b], &segs) >= DUP_COVER * lens[a]
            })
        })
        .collect()
}

/// Untraces every line of a knoten and empties the duplicates; returns (untraced, emptied).
fn clean_knoten(features: &mut [Feature], feature_indices: &[usize]) -> (usize, usize) {
    let mut keys = Vec::new();
    let mut lines = Vec::new();
    let mut untraced = 0;
    for &fi in feature_indices {
        for (li, line) in features[fi].geometry.coordinates.iter_mut().enumerate() {
            line.retain(|p| p.len() >= 2);
            line.dedup();
            let m: Vec<Pt> = line.iter().map(|p| to_m(p)).collect();
            let (a, b) = untrace(&m);
            if (a, b) != (0, m.len()) {
                untraced += 1;
                line.truncate(b);
                line.drain(..a);
            }
            keys.push((fi, li));
            lines.push(m[a..b].to_vec());
        }
    }
    let dup = duplicates(&lines);
    for (&(fi, li), &d) in keys.iter().zip(&dup) {
        if d {
            features[fi].geometry.coordinates[li].clear();
        }
    }
    (untraced, dup.iter().filter(|&&d| d).count())
}

// ── Date parsing ───────────────────────────────────────────────────────

fn parse_date(s: &str) -> Option<i64> {
    let s = s.trim();
    if s.is_empty() {
        return None;
    }
    // "dd.MM.yyyy HH:mm:ss"
    let mut parts = s.splitn(2, ' ');
    let date_str = parts.next()?;
    let time_str = parts.next().unwrap_or("00:00:00");

    let d: Vec<i64> = date_str.split('.').filter_map(|x| x.parse().ok()).collect();
    let t: Vec<i64> = time_str.split(':').filter_map(|x| x.parse().ok()).collect();
    if d.len() != 3 {
        return None;
    }

    Some(
        d[2] * 10_000_000_000
            + d[1] * 100_000_000
            + d[0] * 1_000_000
            + t.first().copied().unwrap_or(0) * 10_000
            + t.get(1).copied().unwrap_or(0) * 100
            + t.get(2).copied().unwrap_or(0),
    )
}

fn best_timestamp(polizeidatum: &str, lsbgdatum: &str) -> Option<i64> {
    match (parse_date(polizeidatum), parse_date(lsbgdatum)) {
        (Some(a), Some(b)) => Some(a.max(b)),
        (a, b) => a.or(b),
    }
}

// ── Line removal from features ────────────────────────────────────────

fn remove_lines(features: &mut [Feature], to_remove: &HashSet<(usize, usize)>) {
    let mut by_feature: HashMap<usize, HashSet<usize>> = HashMap::new();
    for &(fi, li) in to_remove {
        by_feature.entry(fi).or_default().insert(li);
    }

    for (&fi, line_indices) in &by_feature {
        let feat = &mut features[fi];
        let old_coords = std::mem::take(&mut feat.geometry.coordinates);
        feat.geometry.coordinates = old_coords
            .into_iter()
            .enumerate()
            .filter(|(li, _)| !line_indices.contains(li))
            .map(|(_, line)| line)
            .collect();
    }
}

// ── Main cleanup ───────────────────────────────────────────────────────

fn cleanup(input_path: &str, output_path: &str) -> Result<String, Box<dyn std::error::Error>> {
    // 1. Decompress in background thread, parse in main thread via pipe
    eprintln!("Reading and parsing {}...", input_path);
    let (read_end, write_end) = std::io::pipe()?;
    let input_owned = input_path.to_string();
    let decompress_thread = std::thread::spawn(
        move || -> Result<(), Box<dyn std::error::Error + Send + Sync>> {
            let file = fs::File::open(&input_owned)?;
            let mut decoder = GzDecoder::new(std::io::BufReader::with_capacity(1 << 20, file));
            let mut writer = BufWriter::with_capacity(1 << 20, write_end);
            std::io::copy(&mut decoder, &mut writer)?;
            Ok(())
        },
    );
    let reader = std::io::BufReader::with_capacity(1 << 20, read_end);
    let mut geojson: GeoJson = serde_json::from_reader(reader)?;
    decompress_thread
        .join()
        .unwrap()
        .map_err(|e| -> Box<dyn std::error::Error> { e })?;

    let num_features = geojson.features.len();
    eprintln!("{} features loaded", num_features);

    // 2. Group by knotennummer, compute AABBs
    let mut groups: HashMap<String, GroupInfo> = HashMap::new();
    for (idx, feature) in geojson.features.iter().enumerate() {
        let key = feature.properties.knotennummer.clone();
        let aabb = compute_aabb(&feature.geometry.coordinates);
        let ts = best_timestamp(
            &feature.properties.polizeidatum,
            &feature.properties.lsbgdatum,
        );

        let group = groups.entry(key).or_insert_with(|| GroupInfo {
            feature_indices: Vec::new(),
            aabb: AABB::new(),
            timestamp: None,
        });
        group.feature_indices.push(idx);
        group.aabb.expand(&aabb);
        if let Some(t) = ts {
            group.timestamp = Some(group.timestamp.map_or(t, |prev| prev.max(t)));
        }
    }

    let num_groups = groups.len();

    // 2b. Remove self overlaps and duplicates within each knoten
    let (mut untraced, mut emptied) = (0, 0);
    for group in groups.values() {
        let (u, e) = clean_knoten(&mut geojson.features, &group.feature_indices);
        untraced += u;
        emptied += e;
    }
    eprintln!("{} lines untraced, {} duplicate lines within knoten removed", untraced, emptied);

    // 3. Find AABB-overlapping pairs
    let keys: Vec<String> = groups.keys().cloned().collect();
    let mut aabb_pairs: Vec<(String, String)> = Vec::new();
    for i in 0..keys.len() {
        for j in (i + 1)..keys.len() {
            if !DEBUG_ONLY.is_empty()
                && (!DEBUG_ONLY.contains(&keys[i].as_str())
                    || !DEBUG_ONLY.contains(&keys[j].as_str()))
            {
                continue;
            }
            if groups[&keys[i]].aabb.overlaps(&groups[&keys[j]].aabb) {
                aabb_pairs.push((keys[i].clone(), keys[j].clone()));
            }
        }
    }
    eprintln!(
        "{} groups, {} AABB-overlapping pairs",
        num_groups,
        aabb_pairs.len()
    );

    // 4. For each overlapping pair: find duplicate lines
    let mut all_removals: HashSet<(usize, usize)> = HashSet::new();
    let mut overlap_count = 0;

    for (key_a, key_b) in &aabb_pairs {
        let segs_a = collect_segments(&geojson.features, &groups[key_a].feature_indices);
        let segs_b = collect_segments(&geojson.features, &groups[key_b].feature_indices);

        if segs_a.is_empty() || segs_b.is_empty() {
            continue;
        }

        let grid_a = build_grid(&segs_a);
        let grid_b = build_grid(&segs_b);

        let ts_a = groups[key_a].timestamp;
        let ts_b = groups[key_b].timestamp;

        let dups = match (ts_a, ts_b) {
            (Some(a), Some(b)) if a != b => {
                if a < b {
                    let dups = find_duplicate_lines(&segs_a, &segs_b, &grid_b);
                    if !dups.is_empty() {
                        eprintln!(
                            "  {} <-> {}: {} wins, {} lines removed from {}",
                            key_a, key_b, key_b, dups.len(), key_a
                        );
                    }
                    dups
                } else {
                    let dups = find_duplicate_lines(&segs_b, &segs_a, &grid_a);
                    if !dups.is_empty() {
                        eprintln!(
                            "  {} <-> {}: {} wins, {} lines removed from {}",
                            key_a, key_b, key_a, dups.len(), key_b
                        );
                    }
                    dups
                }
            }
            _ => {
                let dups_a = find_duplicate_lines(&segs_a, &segs_b, &grid_b);
                let dups_b = find_duplicate_lines(&segs_b, &segs_a, &grid_a);
                let mut combined = dups_a;
                combined.extend(dups_b);
                if !combined.is_empty() {
                    eprintln!(
                        "  {} <-> {}: no timestamp, {} lines removed from both",
                        key_a, key_b, combined.len()
                    );
                }
                combined
            }
        };

        if !dups.is_empty() {
            overlap_count += 1;
            all_removals.extend(dups);
        }
    }

    let total_removed_lines = all_removals.len();
    eprintln!(
        "{} overlapping pairs processed, {} total lines to remove",
        overlap_count, total_removed_lines
    );

    // 5. Remove matched lines from features
    remove_lines(&mut geojson.features, &all_removals);

    // 6. Round coordinates to 7 decimal places (~1cm) and remove empty features
    let precision = 1e7;
    geojson.features.par_iter_mut().for_each(|f| {
        for line in &mut f.geometry.coordinates {
            for pt in line.iter_mut() {
                for v in pt.iter_mut() {
                    *v = (*v * precision).round() / precision;
                }
            }
            line.dedup();
        }
    });
    geojson.features.par_iter_mut().for_each(|f| {
        f.geometry.coordinates.retain(|line| line.len() >= 2);
    });
    geojson
        .features
        .retain(|f| !f.geometry.coordinates.is_empty());
    let removed_features = num_features - geojson.features.len();

    eprintln!("Writing {}...", output_path);

    // Serialize features in parallel, then stream-write
    let serialized: Vec<Vec<u8>> = geojson
        .features
        .par_iter()
        .map(|f| serde_json::to_vec(f).unwrap())
        .collect();

    let output_file = fs::File::create(output_path)?;
    let mut encoder = GzEncoder::new(BufWriter::new(output_file), Compression::fast());
    encoder.write_all(b"{\"type\":\"FeatureCollection\",\"features\":[\n")?;
    for (i, buf) in serialized.iter().enumerate() {
        if i > 0 {
            encoder.write_all(b",\n")?;
        }
        encoder.write_all(buf)?;
    }
    encoder.write_all(b"\n]}")?;
    encoder.finish()?;

    Ok(format!(
        "{} features in {} groups, {} lines untraced, {} duplicates within knoten, {} AABB overlaps, {} pairs with duplicates, {} lines removed, {} empty features removed",
        num_features, num_groups, untraced, emptied, aabb_pairs.len(), overlap_count, total_removed_lines, removed_features
    ))
}

#[rustler::nif(schedule = "DirtyCpu")]
pub fn nif_cleanup_kreuzungsskizzen(
    input_path: String,
    output_path: String,
) -> NifResult<String> {
    cleanup(&input_path, &output_path)
        .map_err(|e| rustler::Error::RaiseTerm(Box::new(e.to_string())))
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn untrace_drops_retraced_head() {
        let c = [[28.457, -99.123], [26.153, -98.626], [25.053, -98.999], [26.153, -98.626], [28.63, -99.16]];
        assert_eq!(untrace(&c), (2, 5));
    }

    #[test]
    fn untrace_keeps_zigzag() {
        let c = [[0.0, 0.0], [5.0, 0.0], [0.0, 1.0], [5.0, 2.0]];
        assert_eq!(untrace(&c), (0, 4));
    }

    #[test]
    fn duplicates_drop_shorter_covered_line() {
        let lines = vec![
            vec![[0.0, 0.0], [10.0, 0.0]],
            vec![[1.0, 0.01], [9.0, 0.01]],
            vec![[1.0, 0.5], [9.0, 0.5]],
            vec![[0.0, 0.0], [10.0, 0.0]],
        ];
        assert_eq!(duplicates(&lines), vec![false, true, false, true]);
    }
}
