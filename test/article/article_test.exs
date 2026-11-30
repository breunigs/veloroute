defmodule ArticleTest do
  require Guards
  use ExUnit.Case, async: true

  test "all articles can be rendered" do
    render_issues =
      Article.List.all()
      |> Parallel.map(fn art ->
        try do
          _content =
            Article.Decorators.html(art, %{
              __changed__: %{},
              search_query: nil,
              search_results: Phoenix.LiveView.AsyncResult.ok([]),
              limit_to_map_bounds: false,
              show_map_image: false
            })

          nil
        rescue
          err -> "#### #{art} ####\n\n#{Exception.format(:error, err, __STACKTRACE__)}"
        end
      end)
      |> Util.compact()

    assert [] == render_issues, Enum.join(render_issues, "\n\n\n")
  end

  test "articles do not have duplicated links" do
    duplicated_links =
      Article.List.all()
      |> Enum.filter(fn art ->
        hrefs =
          art.links(%{})
          |> Enum.map(fn
            {_name, _extra, href} -> href
            {_name, href} -> href
            _other -> nil
          end)
          |> Util.compact()

        hrefs != Enum.uniq(hrefs)
      end)

    assert [] == duplicated_links
  end

  test "articles specify color in lower case hex" do
    invalid_colors =
      Article.List.all()
      |> Enum.reject(fn art ->
        art.color() == nil || String.match?(art.color(), ~r/^#([a-f0-9]{3}|[a-f0-9]{6})$/)
      end)

    assert [] == invalid_colors
  end

  test "articles with structured links use the tag" do
    render = fn art, gpx ->
      %{ref: art, gpx: gpx}
      |> Components.TagHelpers.structured_links()
      |> Util.render_heex()
    end

    missing_tag =
      Article.List.all()
      |> Enum.filter(fn art -> art.links(%{}) != [] end)
      |> Enum.reject(fn art ->
        # don't know how to get the raw, so check the render instead
        html = Article.Decorators.html(art)

        String.contains?(html, render.(art, false)) || String.contains?(html, render.(art, true))
      end)

    assert [] == missing_tag
  end

  test "articles with map_image use map_image_toggle" do
    default_tag = "<.h4_planning ref={@ref} checked={@show_map_image}/>"

    bork =
      Article.List.all()
      |> Enum.map(fn art ->
        html = Article.Decorators.html(art)

        needs_tag = !!art.map_image()
        has_tag = String.contains?(html, ~s|type="checkbox" name="toggle-map-image"|)

        if needs_tag && !has_tag,
          do: "#{art} is missing a <.map_image_toggle …/> or #{default_tag} tag"
      end)
      |> Util.compact()

    assert [] == bork
  end

  test "no duplicated tracks" do
    duplicated_tracks =
      Article.List.all()
      |> Enum.reject(fn art ->
        idents = Enum.map(art.tracks(), &{&1.group, &1.direction})
        idents == Enum.uniq(idents)
      end)

    assert [] == duplicated_tracks
  end

  test "historic track reference has valid hash" do
    broken =
      Enum.reject(list_historic_tracks(), fn ref ->
        Guards.valid_hash(ref.historic_hash)
      end)

    assert [] == broken
  end

  @tag requires_mount: true
  test "historic track reference exists on file system" do
    {:ok, known} = Settings.r(:video_target_dir_abs) |> File.ls()
    known = MapSet.new(known)

    missing_files =
      Enum.reject(list_historic_tracks(), fn ref ->
        MapSet.member?(known, ref.historic_hash)
      end)

    assert [] == missing_files
  end

  test "historic track reference has valid date" do
    broken =
      Enum.reject(list_historic_tracks(), fn ref ->
        is_struct(ref.historic_date, Data.RoughDate)
      end)

    assert [] == broken
  end

  test "historic tracks includes track itself" do
    broken =
      Article.List.all()
      |> Enum.flat_map(fn art -> Enum.map(art.tracks(), &{art, &1, Video.Generator.get(&1)}) end)
      |> Enum.reject(fn
        {_art, %{historic: nil}, _rendered} ->
          true

        {_art, track, rendered} ->
          hash = rendered && rendered.hash()
          Map.has_key?(track.historic, hash)
      end)
      |> Enum.map(fn {art, track, rendered} ->
        "#{art} track '#{track.text}' should contain #{rendered && rendered.hash()}"
      end)

    assert [] == broken
  end

  test "newer articles have a summary" do
    missing_summary =
      Article.List.all()
      |> Enum.filter(fn art ->
        date = art.updated_at() || art.created_at()
        is_newer = date != nil && Date.compare(date, ~D[2022-01-01]) == :gt
        is_newer && art.summary() == ""
      end)

    assert [] == missing_summary
  end

  test "articles have per-language summaries" do
    missing_summaries =
      Article.List.all()
      |> Enum.reject(fn art ->
        summaries = Enum.map(art.languages(), &art.summary(&1))
        count = summaries |> Enum.uniq() |> length()
        empty = Enum.all?(summaries, &(&1 == ""))

        empty || count == length(art.languages())
      end)

    assert [] == missing_summaries
  end

  test "names consist of allowed characters only" do
    bad_names =
      Article.List.all()
      |> Enum.reject(&String.match?(&1.name(), ~r{^[a-z0-9/-]*$}))
      |> Enum.map(
        &"Expected #{&1}'s name to consist only of lowercase alpha, numbers, slash and dash but got: #{&1.name()}"
      )

    assert [] == bad_names
  end

  test "names are unique" do
    names = Article.List.all() |> Enum.map(& &1.name())
    duplicated = names -- Enum.uniq(names)
    assert [] == duplicated
  end

  test "all tags are strings only" do
    bad_tags =
      Article.List.all()
      |> Enum.filter(fn art ->
        Enum.any?(art.tags(), fn
          "" <> _tag -> false
          _not_a_binary -> true
        end)
      end)
      |> Enum.map(&{&1, &1.tags()})

    assert [] == bad_tags
  end

  test "auto-generated names are sensible" do
    broken =
      %{
        "2020-06-21-von-essen-strasse" => Data.Article.Blog.VonEssenStrasse,
        "2019-10-09-veloroute-6-aenderungen" => Data.Article.Blog.Veloroute6Aenderungen,
        "alltagsroute-11" => Data.Article.Static.Alltagsroute11,
        "rsw-stade" => Data.Article.Static.RSWStade,
        "changes" => Data.Article.Static.Changes
      }
      |> Enum.map(fn {expected, mod} ->
        quoted = Article.auto_generate_name(mod)
        {actual, _binding} = Code.eval_quoted(quoted)
        if actual != expected, do: %{expected: expected, actual: actual, mod: mod}
      end)
      |> Util.compact()

    assert [] == broken
  end

  test "tracks have no overlapping video segments" do
    # small overlaps (<= 100ms) are intentional crossfades
    max_crossfade_ms = 100

    ts_to_ms = fn
      :start -> 0
      :seamless -> 0
      :end -> :infinity
      ts -> Video.Timestamp.in_milliseconds(ts)
    end

    overlap_ms = fn s1, e1, s2, e2 ->
      real_e1 = if e1 == :infinity, do: 999_999_999, else: e1
      real_e2 = if e2 == :infinity, do: 999_999_999, else: e2
      min(real_e1, real_e2) - max(s1, s2)
    end

    overlaps =
      Article.List.all()
      |> Enum.flat_map(fn art ->
        Enum.flat_map(art.tracks(), fn track ->
          track.videos
          |> Enum.map(fn vid ->
            {elem(vid, 0), ts_to_ms.(elem(vid, 1)), ts_to_ms.(elem(vid, 2))}
          end)
          |> Enum.group_by(&elem(&1, 0))
          |> Enum.flat_map(fn {source, segments} ->
            for {_, s1, e1} <- segments,
                {_, s2, e2} <- segments,
                {s1, e1} != {s2, e2},
                s1 < e2,
                s2 < e1,
                overlap_ms.(s1, e1, s2, e2) > max_crossfade_ms do
              "#{art.id()} track '#{track.text}': #{source} segments overlap"
            end
          end)
        end)
      end)
      |> Enum.uniq()

    assert [] == overlaps, Enum.join(overlaps, "\n")
  end

  test "articles tag at least one route that runs through their area" do
    min_overlap_m = 100

    routes =
      Cache.Map.relations()
      |> Map.values()
      |> Enum.map(&{Article.List.find_exact(Map.Relation.name(&1)), &1})
      |> Enum.filter(fn {art, _rel} -> art && art.route_group() end)
      |> Enum.map(fn {art, rel} ->
        # bridges and tunnels only pass over or under the article's area
        segments =
          rel
          |> Map.Relation.ways()
          |> Enum.uniq_by(& &1.id)
          |> Enum.reject(&(&1.tags[:layer] in ["1", "-1"]))
          |> Enum.flat_map(&Enum.chunk_every(&1.nodes, 2, 1, :discard))

        {art, Geo.CheapRuler.bbox(Map.Relation.nodes(rel)), segments}
      end)

    missing =
      Cache.Map.ways()
      |> Map.values()
      |> Enum.filter(&(&1.tags[:type] == "article" && hd(&1.nodes) == List.last(&1.nodes)))
      |> Enum.group_by(& &1.tags[:name], & &1.nodes)
      |> Enum.map(fn {name, polygons} -> {Article.List.find_exact(name), polygons} end)
      |> Enum.reject(fn {art, _polygons} ->
        !art || art.route_group() || (art.type() == :finished && art.tracks() != [])
      end)
      |> Parallel.map(fn {art, polygons} ->
        bbox = polygons |> Enum.map(&Geo.CheapRuler.bbox/1) |> Geo.CheapRuler.union()

        overlapping =
          routes
          |> Enum.filter(fn {_route, route_bbox, _segs} ->
            Geo.CheapRuler.overlap?(bbox, route_bbox)
          end)
          |> Enum.map(fn {route, _route_bbox, segments} ->
            {route, length_inside(segments, polygons)}
          end)
          |> Enum.filter(fn {_route, len} -> len >= min_overlap_m end)

        tagged =
          Enum.any?(overlapping, fn {route, _len} -> Util.overlap?(route.tags(), art.tags()) end)

        if overlapping != [] && !tagged do
          details =
            Enum.map_join(overlapping, ", ", fn {r, len} -> "#{r.id()} (#{round(len)}m)" end)

          "#{art.name()}: #{details}"
        end
      end)
      |> Util.compact()
      |> Enum.sort()

    assert [] == missing, "articles should tag one of these routes:\n" <> Enum.join(missing, "\n")
  end

  defp length_inside(segments, polygons) do
    segments
    |> Enum.filter(fn [a, b] ->
      mid = %{lon: (a.lon + b.lon) / 2, lat: (a.lat + b.lat) / 2}
      Enum.any?(polygons, &Geo.CheapRuler.inside_polygon_euclid?(mid, &1))
    end)
    |> Enum.map(fn [a, b] -> Geo.CheapRuler.dist(a, b) end)
    |> Enum.sum()
  end

  defp list_historic_tracks do
    Article.List.all()
    |> Enum.flat_map(fn art -> Enum.map(art.tracks(), &{art, &1}) end)
    |> Enum.flat_map(fn {art, track} ->
      Enum.map(
        track.historic || %{},
        &%{article: art, text: track.text, historic_hash: elem(&1, 0), historic_date: elem(&1, 1)}
      )
    end)
  end
end
