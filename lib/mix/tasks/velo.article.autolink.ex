defmodule Mix.Tasks.Velo.Article.Autolink do
  use Mix.Task

  @shortdoc "Compute lon/lat/bounds for `.v` tags of an article"

  @moduledoc """
  Prints ready-to-paste `.v` attributes for places mentioned in an article.

  `lon`/`lat` are snapped to the article's own tracks, `bounds` is derived from
  the construction areas drawn for it in `data/map.osm` and clamped to them.

      mix velo.article.autolink 2026-12-31-waidmannstrasse-grosse-bahnstrasse \\
        "Holstenkamp=9.93625,53.57310" \\
        "Memellandallee=9.942781,53.568832,radius:110,back:45" \\
        "Waidmannstraße=9.9395,53.56881,arm:lon>9.9385,enter:60"

  Target options, comma separated after the coordinates:

    * `radius:130` – construction area corners within that many metres define
      the bounds
    * `arm:lat<53.5699` – use all corners on one side of a cut instead
    * `back:45` – move the track point this many metres back along the track,
      so a side street is still in view despite GPS/FOV offsets
    * `enter:60` – ignore the coordinates and start this many metres after the
      track enters the construction area, so playing on stays inside it

  Each track is reported with how far it keeps running inside the construction
  area from the chosen point onwards.

  Street extents and house numbers come from the Nominatim export:

      mix velo.article.autolink --streets "Stenvort" "Waidmannstraße"
      mix velo.article.autolink --housenumbers "Große Bahnstraße"
  """

  @requirements ["app.start"]

  @pad 20

  def run(["--streets" | names]) when names != [], do: streets(names)
  def run(["--housenumbers" | streets]) when streets != [], do: housenumbers(streets)

  def run([article | targets]) when targets != [] do
    art = Article.List.find_exact(article) || Mix.raise("no article named #{article}")
    areas = areas(article)
    limit = Cache.Map.way_bbox_by_name(article) |> Geo.CheapRuler.buffer_bbox(@pad)

    tracks =
      Enum.map(tracks(art), fn
        {name, {:error, reason}} -> {name, {:error, reason}}
        {name, coords} -> {name, coords, Enum.map(coords, &inside?(areas, &1))}
      end)

    Enum.each(targets, fn target ->
      {label, point, opts} = parse_target(target)
      IO.puts("#{label}  bounds=\"#{bounds(areas, limit, point, opts)}\"")

      Enum.each(tracks, &report(&1, point, opts))
    end)
  end

  def run(_) do
    Mix.shell().info(@moduledoc)
    Mix.raise("expected an article name and at least one target")
  end

  defp report({name, {:error, reason}}, _point, _opts) do
    IO.puts("    #{String.pad_trailing(name, 40)} #{reason}")
  end

  defp report({name, coords, inside}, point, opts) do
    index = snap(coords, inside, point, opts)
    at = Enum.at(coords, index)
    ahead = inside_ahead(coords, inside, index)

    IO.puts(
      "    #{String.pad_trailing(name, 40)} " <>
        "#{round(Geo.CheapRuler.dist(point, at))}m  " <>
        "lon={#{round6(at.lon)}} lat={#{round6(at.lat)}}  " <>
        "#{if ahead > 0, do: "#{round(ahead)}m inside ahead", else: "OUTSIDE"}"
    )
  end

  # the already rendered videos, i.e. the same ones the player picks for a track
  defp tracks(article) do
    Enum.map(article.tracks(), fn track ->
      case Video.Generator.get(track) do
        nil -> {Video.Track.name(track), {:error, "not rendered yet"}}
        rendered -> {Video.Track.name(track), coords(rendered)}
      end
    end)
  end

  defp coords(rendered) do
    %{polyline: polyline, precision: precision} = Video.Rendered.polyline(rendered)

    polyline
    |> Polyline.decode(precision)
    |> Enum.map(fn {lon, lat} -> %{lon: lon, lat: lat} end)
  end

  # all construction areas drawn for the article, including the ones hidden from
  # the map, as closed rings
  defp areas(article) do
    Cache.Map.ways()
    |> Map.Element.filter_by_tag(:type, "article")
    |> Enum.filter(&(&1.tags[:name] == article))
    |> Enum.map(&closed_ring(&1.nodes))
    |> case do
      [] -> Mix.raise("no construction area drawn for #{article} in data/map.osm")
      rings -> rings
    end
  end

  defp closed_ring(nodes) do
    nodes = Enum.map(nodes, &%{lon: &1.lon, lat: &1.lat})
    if List.first(nodes) == List.last(nodes), do: nodes, else: nodes ++ [List.first(nodes)]
  end

  # the areas are independently drawn rings that may overlap, so they are tested
  # one by one rather than as a multipolygon, which would cancel out overlaps
  defp inside?(areas, coord),
    do: Enum.any?(areas, &Geo.CheapRuler.inside_polygon_euclid?(coord, &1))

  defp parse_target(target) do
    with [label, rest] <- String.split(target, "=", parts: 2),
         [lon, lat | opts] <- String.split(rest, ",") do
      {label, %{lon: parse_float(lon), lat: parse_float(lat)}, parse_opts(opts)}
    else
      _ -> Mix.raise(~s|cannot parse target #{target}, expected "Label=lon,lat[,option:value]"|)
    end
  end

  defp parse_opts(opts) do
    Enum.reduce(opts, %{}, fn opt, acc ->
      case String.split(opt, ":", parts: 2) do
        ["radius", value] -> Map.put(acc, :radius, parse_float(value))
        ["back", value] -> Map.put(acc, :back, parse_float(value))
        ["enter", value] -> Map.put(acc, :enter, parse_float(value))
        ["arm", value] -> Map.put(acc, :arm, value)
        _ -> Mix.raise("cannot parse target option #{opt}")
      end
    end)
  end

  defp parse_float(str) do
    case str |> String.trim() |> Float.parse() do
      {float, ""} -> float
      _ -> Mix.raise("#{str} is not a number")
    end
  end

  # starts where the track enters the construction area for the longest stretch,
  # then moves on along the track
  defp snap(coords, inside, _point, %{enter: metres}) do
    {first, last} =
      longest_run_inside(coords, inside) ||
        Mix.raise("this track never enters the construction area, so `enter:` cannot work")

    walk(coords, first, last, metres)
  end

  # moves the point back along the track, so that a side street is still in the
  # camera's view when the video jumps there
  defp snap(coords, _inside, point, opts) do
    nearest =
      coords
      |> Enum.with_index()
      |> Enum.min_by(fn {coord, _index} -> Geo.CheapRuler.dist(point, coord) end)
      |> elem(1)

    walk(coords, nearest, 0, opts[:back] || 0)
  end

  # walks from `from` towards `to` until `metres` of track are behind us
  defp walk(_coords, from, to, metres) when from == to or metres <= 0, do: from

  defp walk(coords, from, to, metres) do
    points = List.to_tuple(coords)
    step = if to > from, do: 1, else: -1

    Enum.reduce_while((from + step)..to//step, {from, 0.0}, fn index, {_previous, walked} ->
      walked = walked + Geo.CheapRuler.dist(elem(points, index), elem(points, index - step))
      if walked >= metres, do: {:halt, {index, walked}}, else: {:cont, {index, walked}}
    end)
    |> elem(0)
  end

  # ranked by length, not by number of samples: waiting at a red light produces
  # many samples over a few metres
  defp longest_run_inside(coords, inside) do
    inside
    |> Enum.with_index()
    |> Enum.chunk_by(&elem(&1, 0))
    |> Enum.filter(&elem(hd(&1), 0))
    |> Enum.map(&{elem(hd(&1), 1), elem(List.last(&1), 1)})
    |> Enum.max_by(
      fn {first, last} ->
        coords |> Enum.slice(first..last) |> Geo.CheapRuler.line_distance()
      end,
      fn -> nil end
    )
  end

  defp inside_ahead(coords, inside, index) do
    if Enum.at(inside, index) do
      coords
      |> Enum.drop(index)
      |> Enum.zip(Enum.drop(inside, index))
      |> Enum.take_while(&elem(&1, 1))
      |> Enum.map(&elem(&1, 0))
      |> Geo.CheapRuler.line_distance()
    else
      0.0
    end
  end

  defp bounds(areas, limit, point, opts) do
    areas
    |> List.flatten()
    |> select(point, opts)
    |> Geo.CheapRuler.bbox()
    |> Geo.CheapRuler.buffer_bbox(@pad)
    |> Geo.CheapRuler.clamp_bbox(limit)
    |> case do
      nil -> Mix.raise("the selected corners lie outside the construction area")
      bbox -> Geo.BoundingBox.to_string_bounds(bbox, ",")
    end
  end

  defp select(corners, point, opts) do
    case do_select(corners, point, opts) do
      [] -> Mix.raise("no construction area corner matched #{inspect(opts)}")
      selected -> selected
    end
  end

  defp do_select(corners, _point, %{arm: arm}) do
    case Regex.run(~r/^(lon|lat)([<>])(.+)$/, arm, capture: :all_but_first) do
      [axis, op, value] ->
        value = parse_float(value)
        axis = String.to_existing_atom(axis)
        compare = if op == "<", do: &</2, else: &>/2
        Enum.filter(corners, &compare.(Map.fetch!(&1, axis), value))

      nil ->
        Mix.raise(~s|cannot parse #{arm}, expected something like "arm:lat<53.5699"|)
    end
  end

  defp do_select(corners, point, opts) do
    radius = opts[:radius] || 130
    Enum.filter(corners, &(Geo.CheapRuler.dist(point, &1) <= radius))
  end

  defp round6(float), do: Float.round(float, 6)

  defp streets(names) do
    names = MapSet.new(names)

    nominatim()
    |> Stream.filter(&(&1["class"] == "highway" && &1["name"]["name"] in names))
    |> Stream.reject(&(&1["bbox"] in [nil, ""]))
    |> Enum.group_by(& &1["name"]["name"], &Basemap.Nominatim.polyline_to_bbox(&1["bbox"]))
    |> Enum.sort()
    |> Enum.each(fn {name, bboxes} ->
      bbox = Geo.CheapRuler.union(bboxes)

      IO.puts(
        "#{String.pad_trailing(name, 24)} bbox=#{Geo.BoundingBox.to_string_bounds(bbox, ",")}"
      )
    end)
  end

  defp housenumbers(streets) do
    nominatim()
    |> Stream.filter(&(&1["address"]["street"] in streets && &1["address"]["housenumber"]))
    |> Enum.map(&{&1["address"]["street"], &1["address"]["housenumber"], &1["_geo"]})
    |> Enum.uniq_by(&{elem(&1, 0), elem(&1, 1)})
    |> Enum.sort_by(&{elem(&1, 0), housenumber_order(elem(&1, 1))})
    |> Enum.each(fn {street, number, geo} ->
      IO.puts("#{String.pad_trailing("#{street} #{number}", 30)} #{geo["lng"]},#{geo["lat"]}")
    end)
  end

  defp housenumber_order(number) do
    case Integer.parse(number) do
      {int, rest} -> {int, rest}
      :error -> {0, number}
    end
  end

  defp nominatim() do
    Basemap.Nominatim.ensure()

    Basemap.Nominatim.export(:search)
    |> File.stream!(:line, [:compressed])
    |> Stream.map(&Jason.decode!/1)
  end
end
