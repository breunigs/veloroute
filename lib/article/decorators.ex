defmodule Article.Decorators do
  use VelorouteWeb, :verified_routes
  use Phoenix.Component
  use Memoize
  import Guards

  @spec html(Article.t(), Article.assigns()) :: binary()
  def html(art, assigns \\ %{}) do
    main = apply_with_assigns(art, :text, assigns)

    assigns = %{ref: art}
    build = ~H"<Components.TagHelpers.construction_duration_paragraph ref={@ref}/>"

    Util.render_heex(main) <> Util.render_heex(build)
  end

  @spec text(Article.t(), [binary()]) :: binary()
  def text(art, extra_ignore \\ []) do
    ignore = Enum.join(["[data-nosnippet=yes]" | extra_ignore], ",")

    art
    |> html()
    |> Floki.parse_fragment!()
    |> Floki.filter_out(ignore)
    |> Floki.text(sep: " ")
  end

  def search_result(art, relevance) do
    bbox = Article.Decorators.bbox(art)
    bounds = if bbox, do: bbox, else: Settings.r(:initial)
    type = if art.created_at(), do: "article", else: "page"

    subtext =
      if art.created_at(),
        do: "Letzte Änderung #{Article.Decorators.updated_at(art)}",
        else: art.summary()

    subtext =
      if Util.present?(art.title()),
        do: String.replace_leading(subtext, art.title(), "… "),
        else: subtext

    %Search.Result{
      bounds: bounds,
      name: Article.Decorators.full_title(art),
      url: art.path(),
      relevance: relevance,
      type: type,
      subtext: subtext
    }
  end

  def apply_with_assigns(art, fun, assigns \\ %{}) do
    default = %{
      __changed__: %{},
      search_query: nil,
      search_results: Phoenix.LiveView.AsyncResult.ok([]),
      limit_to_map_bounds: false,
      show_map_image: false,
      enable_drawing_tools: false,
      device_os: "Android",
      ref: art,
      lang: Settings.r(:default_language),
      appointments: Appointments.List.current()
    }

    assigns = Map.merge(default, assigns)
    apply(art, fun, [assigns])
  end

  @spec full_title(Article.t(), Article.language()) :: binary()
  def full_title(art, lang \\ Settings.r(:default_language)) do
    tn = type_name(art, lang)

    cond do
      String.contains?(art.title(), ":") -> art.title()
      tn != nil -> "#{tn}: #{art.title()}"
      true -> art.title()
    end
  end

  @doc """
  Returns only the tracks that are directly defined on the article, rejecting
  tracks imported from elsewhere.

      iex> Data.Article.Static.LexikonSchutzstreifen
      ...> |> Article.Decorators.own_tracks()
      ...> |> length()
      0

      iex> Data.Article.Static.Alltagsroute3
      ...> |> Article.Decorators.own_tracks()
      ...> |> length()
      2
  """
  @spec own_tracks(Article.t()) :: [Video.Track.t()]
  def own_tracks(art) do
    Enum.filter(art.tracks(), &(&1.parent_ref == art))
  end

  @spec street_names(Article.t()) :: [binary()]
  def street_names(art) do
    art
    |> own_tracks()
    |> Enum.map(&Video.Generator.get/1)
    |> Util.compact()
    |> Enum.flat_map(& &1.street_names())
    |> Enum.map(& &1.text)
    |> Enum.reject(&(&1 == ""))
    |> Enum.uniq()
  end

  @spec gpx_links(module(), binary()) :: [Phoenix.LiveView.Rendered.t()]
  def gpx_links(art, "en") when is_module(art) do
    assigns = %{name: art.name()}

    if art.tracks() != [] do
      [
        ~H"""
        <span lang="en">
        Route in
        <a href={"/geo/#{@name}.gpx"} download={"#{@name}.gpx"}>GPX format</a>
        or
        <a href={"/geo/#{@name}.kml"} download={"#{@name}.kml"}>KML format</a>
        </span>
        """
      ]
    else
      []
    end
  end

  def gpx_links(art, _other) when is_module(art) do
    assigns = %{name: art.name()}

    if art.tracks() != [] do
      [
        ~H"""
        Route im
        <a href={"/geo/#{@name}.gpx"} download={"#{@name}.gpx"}>GPX-Format</a>
        bzw.
        <a href={"/geo/#{@name}.kml"} download={"#{@name}.kml"}>KML-Format</a>
        """
      ]
    else
      []
    end
  end

  @doc """
  Returns the canonical path for a given article
  """
  @spec path(Article.t(), nil | map()) :: binary()
  def path(art, query)
  def path(art, nil), do: art.path()

  def path(art, query) when is_map(query) do
    art.path() <> "?" <> URI.encode_query(query)
  end

  @doc """
  Returns the canonical URL for a given article
  """
  @spec url(Article.t(), Article.language() | nil) :: binary()
  def url(art, lang \\ nil) do
    query =
      if lang && length(art.languages()) >= 2,
        do: "?lang=#{lang}",
        else: ""

    Settings.r(:url) <> art.path() <> query
  end

  @type_names %{
    construction: %{"de" => "Baustelle", "en" => "Construction"},
    planned: %{"de" => "Planung", "en" => "Planning"},
    changed_routing: %{"de" => "Routenänderung", "en" => "Route Change"},
    ampel: %{"de" => "Unfaire Ampel", "en" => "Unfair traffic light"},
    intent: %{"de" => "Vorhaben", "en" => "Intent"},
    outdated: %{"de" => "Veraltet", "en" => "Outdated"},
    issue: %{"de" => "Problemstelle", "en" => "Problematic area"},
    finished: %{"de" => "Abgeschlossen", "en" => "Completed"},
    event: %{"de" => "Veranstaltung", "en" => "Event"}
  }

  @spec type_name(Article.t() | Article.article_type(), Article.language()) :: binary() | nil
  def type_name(type, lang) when is_map_key(@type_names, type), do: @type_names[type][lang]
  def type_name(nil, _lang), do: nil
  def type_name(art, lang) when is_module(art), do: type_name(art.type(), lang)

  @doc """
  Calculate bounding box for the given article.

  It uses the following sources:
  - Point of interest: if specified will zoom onto that
  - Map: Relations and Ways tagged with `name == article.name()`
  - Tracks: Bounding Boxes of all videos directly specified in the article
  and unions them to find a bounding box.

  If none can be found that way, it tries to find a map relation using the tags
  specified in the article and use that bounding box.
  """
  @spec bbox(Article.t()) :: Geo.BoundingBox.t() | nil
  def bbox(art) when is_module(art) do
    bbox_point_of_interest(art) || bbox_self(art) || bbox_from_tags(art)
  end

  @spec bbox_point_of_interest(Article.t()) :: Geo.BoundingBox.t() | nil
  def bbox_point_of_interest(art) when is_module(art) do
    poi = art.point_of_interest()

    if poi do
      poi
      |> Map.put_new(:zoom, 16)
      |> Geo.CheapRuler.center_zoom_to_bounds()
    end
  end

  @spec bbox_self(Article.t()) :: Geo.BoundingBox.t() | nil
  def bbox_self(art) when is_module(art) do
    Cache.Map.relation_bbox_by_name(art.name()) || Cache.Map.way_bbox_by_name(art.name())
  end

  @spec bbox_from_tags(Article.t()) :: Geo.BoundingBox.t() | nil
  def bbox_from_tags(art) when is_module(art) do
    Enum.find_value(art.tags(), &Cache.Map.relation_bbox_by_name/1)
  end

  @spec geo_center(Article.t()) :: Geo.Point.t() | nil
  def geo_center(art) when is_module(art) do
    bbox = bbox(art)
    if bbox, do: Geo.CheapRuler.center(bbox)
  end

  @spec related_route_groups(Article.t()) :: [Layer.route_group()]
  def related_route_groups(art) when is_module(art) do
    groups =
      art.route_group() ||
        art
        |> Article.List.related()
        |> MapSet.new(& &1.route_group())
        |> MapSet.delete(nil)
        |> MapSet.to_list()

    groups = List.wrap(groups)

    # hack: do not show Veloroutes, as they are deprectated
    if :alltag in groups && :radroute in groups,
      do: List.delete(groups, :alltag),
      else: groups
  end

  @spec updated_at(Article.t(), binary()) :: binary() | nil
  def updated_at(art, lang \\ "de") when is_module(art) do
    d = art.updated_at()
    sep = if lang == "en", do: "/", else: "."
    if d, do: "#{d.day}#{sep}#{d.month}#{sep}#{d.year}"
  end

  @doc """
  Returns the current article if it has tracks. Otherwise it will try to find a
  single static page with matching tags and use that one's tracks. If no tracks
  can be found, it will still return the original article to avoid having to do
  nil checks.
  """
  @spec article_with_tracks(Article.t()) :: Article.t()
  def article_with_tracks(art) when is_module(art) do
    case art.tracks() do
      [] ->
        Article.Index.find(
          :all,
          [
            :intersect,
            {:all, :category, ["Static"]},
            {:all, :has_tracks?, [true]},
            {:all, :tags, art.tags()}
          ]
        )
        |> Article.List.overlap(art)
        |> Enum.at(0)
        |> Kernel.||(art)

      _tracks ->
        art
    end
  end

  def updated_n_days_ago(art) when is_module(art) do
    Date.diff(Date.utc_today(), art.updated_at())
  end

  @doc """
  Tries to find a picture of a related video track around the center of the
  article's bbox.
  """
  @spec start_image_path(Article.t()) :: binary() | nil
  @search_radius_m 50
  def start_image_path(art) do
    tracks = article_with_tracks(art).tracks()

    center =
      case bbox(art) do
        %{} = bbox -> Geo.CheapRuler.center(bbox)
        _ -> Settings.r(:start_image).position
      end

    tracks
    |> Video.Generator.get()
    |> Enum.reduce(nil, fn rendered, acc ->
      result = Video.Rendered.closest_point(rendered, center, @search_radius_m)

      if is_nil(acc) or result.dist < elem(acc, 2),
        do: {rendered, result.time_offset_ms, result.dist},
        else: acc
    end)
    |> case do
      {rendered, ms, _} -> ~p"/images/thumbnails/#{rendered.hash()}/#{ms}"
      _ -> nil
    end
  end

  @doc """
  Returns a medium sized map image if the given article has a bounding box
  """
  @spec map_image(Article.t()) :: binary() | nil
  def map_image(art) do
    with %{} = bbox <- bbox(art) do
      center_zoom = VelorouteWeb.VariousHelpers.to_string_center_zoom(bbox)
      ~s(/map/___static/#{center_zoom}/1280x720)
    end
  end

  @doc """
  Returns related tracks to the current article. If the article has own tracks,
  these are returned. Otherwise it will find all overlapping static pages with
  matching tags and return their combined tracks.

  The tracks are ordered by the article's tag order, i.e. tagging an article
  with `["radroute-2", "FR6"]` prefers the videos of Radroute 2 over those of
  Freizeitroute 6.
  """
  @spec related_tracks(Article.t()) :: [Video.Track.t()]
  defmemo related_tracks(art) when is_module(art) do
    case art.tracks() do
      [] ->
        tracks =
          Article.Index.find(
            :all,
            [
              :intersect,
              {:all, :category, ["Static"]},
              {:all, :has_tracks?, [true]},
              {:all, :tags, art.tags()}
            ]
          )
          |> Article.List.overlap(art)
          |> Enum.sort_by(&tag_rank(&1, art.tags()))
          |> Enum.flat_map(& &1.tracks())
          |> Enum.uniq()

        # hack: do not show Veloroutes, as they are deprectated
        {alltag, radroute} =
          Enum.reduce(tracks, {false, false}, fn track, {alltag, radroute} ->
            rg = track.parent_ref.route_group()
            {alltag || rg == :alltag, radroute || rg == :radroute}
          end)

        if alltag && radroute do
          Enum.reject(tracks, &(&1.parent_ref.route_group() == :alltag))
        else
          tracks
        end

      tracks ->
        tracks
    end
  end

  @spec tag_rank(Article.t(), [binary()]) :: non_neg_integer()
  defp tag_rank(art, tags) do
    unranked = length(tags)

    art.tags()
    |> Enum.map(fn tag -> Enum.find_index(tags, &(&1 == tag)) || unranked end)
    |> Enum.min(fn -> unranked end)
  end
end
