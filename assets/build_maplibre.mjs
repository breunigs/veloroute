import { mkdirSync, readFileSync, rmSync, writeFileSync } from 'fs';

// We only ever load MVT tiles, but maplibre statically pulls in @maplibre/mlt
// to decode MLT ones, which is ~65kb of its bundle. Stubbing the one class
// that reaches the decoder leaves it unreferenced, so esbuild drops all of it.
// Done on a copy of the prebuilt dist rather than by bundling maplibre from
// source, because esbuild's own output is ~17kb gzip larger than theirs.
// Each bundle inlines its own copy of the decoder, so both need the patch.
const SRC = 'node_modules/maplibre-gl/dist';
const DEST = 'vendor/maplibre';
const FILES = ['maplibre-gl.mjs', 'maplibre-gl-worker.mjs'];

// matches: pT=class{constructor(e){this.layers={};let t=cT(new Uint8Array(e));
//          this.layers=t.reduce((e,t)=>({...e,[t.name]:new fT(t)}),{})}}
const MLT_TILE =
  /(\w+)=class\{constructor\((\w+)\)\{this\.layers=\{\};let (\w+)=\w+\(new Uint8Array\(\2\)\);this\.layers=\3\.reduce\(\(\w+,\w+\)=>\(\{\.\.\.\w+,\[\w+\.name\]:new \w+\(\w+\)\}\),\{\}\)\}\}/g;
const STUB = '$1=class{constructor(){throw Error("MLT tiles are not supported")}}';

const { version } = JSON.parse(readFileSync('node_modules/maplibre-gl/package.json', 'utf-8'));

// leave nothing behind when the patch no longer applies: the next esbuild run
// would otherwise silently bundle the copy made from an older maplibre
rmSync(DEST, { recursive: true, force: true });

const patch = (code, file) => {
  const hits = code.match(MLT_TILE)?.length ?? 0;

  if (hits !== 1) {
    throw new Error(
      `Found ${hits} MLT tile classes in ${SRC}/${file}, expected exactly 1.\n` +
        `maplibre-gl ${version} must have changed how it decodes tiles. Re-derive the\n` +
        'pattern in assets/build_maplibre.mjs against the new dist, or drop that file,\n' +
        'its npm script and the --alias in the esbuild maplibre profile to go back to\n' +
        'the unpatched package.',
    );
  }

  return code.replace(MLT_TILE, STUB);
};

// The sky shader stays: the renderer draws that pass even with no sky in the style.
const UNUSED_SHADERS = [
  'projectionGlobe',
  'heatmap',
  'heatmapTexture',
  'colorRelief',
  'fillExtrusion',
  'fillExtrusionPattern',
  'hillshadePrepare',
  'hillshade',
  'terrain',
  'terrainDepth',
  'terrainHeight',
  'atmosphere',
  'fog',
];

// matches: l9={prelude:u9(e9,t9),projectionMercator:u9(`...
const SHADER_TABLE = /\w+=\{prelude:(\w+)\(/;

// Skips template literals, so a backtick holding a paren cannot end the scan early.
const callEnd = (code, open) => {
  let depth = 0;
  for (let i = open; i < code.length; i++) {
    const char = code[i];
    if (char === '`') {
      i++;
      while (code[i] !== '`' || code[i - 1] === '\\') i++;
    } else if (char === '(') {
      depth++;
    } else if (char === ')' && --depth === 0) {
      return i + 1;
    }
  }
  throw new Error('unterminated shader call');
};

const emptyUnusedShaders = (code) => {
  const table = code.match(SHADER_TABLE);

  if (!table) {
    throw new Error(
      `Could not find the shader table in ${SRC}/maplibre-gl.mjs.\n` +
        `maplibre-gl ${version} must have changed how it stores shader sources. Re-derive\n` +
        'SHADER_TABLE in assets/build_maplibre.mjs against the new dist, or drop\n' +
        'emptyUnusedShaders to ship every shader again.',
    );
  }

  const prepare = table[1];

  for (const name of UNUSED_SHADERS) {
    const start = code.indexOf(`,${name}:${prepare}(`);

    if (start === -1) {
      throw new Error(
        `maplibre-gl ${version} no longer has a "${name}" shader.\n` +
          'Drop it from UNUSED_SHADERS in assets/build_maplibre.mjs.',
      );
    }

    const open = start + `,${name}:${prepare}`.length;
    code = code.slice(0, open) + '(``,``)' + code.slice(callEnd(code, open));
  }

  return code;
};

const files = FILES.map((file) => {
  const code = readFileSync(`${SRC}/${file}`, 'utf-8');
  const patched = patch(code, file);
  return [file, file === 'maplibre-gl.mjs' ? emptyUnusedShaders(patched) : patched];
});

mkdirSync(DEST, { recursive: true });
files.forEach(([file, code]) => writeFileSync(`${DEST}/${file}`, code));

console.log(`maplibre-gl ${version} without MLT or unused shaders written to ${DEST}`);
