defmodule Basemap.Nominatim do
  use Basemap.Renderable
  require Benchmark
  require Logger

  @full_ref {"Nominatim", {:remote, "mediagis/nominatim", "5.1"}}
  @queries [:prepare, :search, :area]
  @queries_blocking [:prepare]

  # holds the PostgreSQL cluster, i.e. the imported Nominatim database. It is
  # mounted at the parent of the versioned data directory, so that a PostgreSQL
  # upgrade in the image does not silently put the cluster into the container's
  # own (ephemeral) filesystem again.
  @pg_volume "nominatim-data"
  @pg_home "/var/lib/postgresql"
  @pg_locale "en_US.UTF-8"

  # marks a completed import, alongside the data it describes. It holds the
  # modification time of the .osm.pbf it was created from.
  @pg_import_marker "#{@pg_home}/veloroute-imported-from"

  # the image downloads the ~300MB importance dump itself, but into its own
  # project dir. Bind mounting our cached copy onto that path makes its download
  # end up in our cache, so later imports can reuse it.
  @wikipedia_download_path "/nominatim/wikimedia-importance.csv.gz"
  @wikipedia_max_age_days 180
  @wikipedia_min_bytes 100 * 1024 * 1024

  def export(query, where \\ :cache) when query in @queries,
    do: path(where, "export_#{query}.json.gz")

  defp source(where), do: Basemap.OpenStreetMap.target_extract(where)
  defp debug_path(where), do: path(where, "ENABLE_DEBUG")
  defp wikipedia_path(where), do: path(where, "wikimedia-importance.csv.gz")
  defp query_path(query, where) when query in @queries, do: path(where, "export_#{query}.sql")
  defp script_path(where), do: path(where, "export.bash")

  defp source_updated_at() do
    case File.stat(source(:cache), time: :posix) do
      {:ok, %{mtime: posix}} -> posix
      _ -> nil
    end
  end

  @impl Basemap.Renderable
  def staleness() do
    depends = [source(:cache), __ENV__.file]
    paths = Enum.map(@queries, &export(&1, :cache))

    if Enum.any?(paths, &Util.IO.absent?/1) do
      {true, "some artifacts were 0 bytes, indicating an aborted previous run"}
    else
      Util.IO.staleness(paths, depends)
    end
  end

  @doc """
  Returns list of areas that are useful to describe a route path taken. The
  bounding boxes might overlap, and are an approximation only anyway. Most
  specific result is on top.
  """
  @type area :: %{
          name: binary(),
          class: binary(),
          type: binary(),
          bbox: Geo.BoundingBox.t(),
          geometry: [[Geo.Point.t()]]
        }
  @spec areas() :: [area()]
  def areas() do
    ensure()

    export(:area)
    |> File.read!()
    |> Util.Compress.gunzip()
    |> JSON.decode!()
    |> keys_to_atoms()
    |> Enum.map(fn a ->
      name =
        a.name
        # remove everything in brackets (...)
        |> String.replace(~r/\s*\(.*?\)/, "")
        # remove e.V. and variants, including preceding numbers
        |> String.replace(~r/(von )?[0-9 -]*\s*e\.\s?V\./, "")
        # remove quotes, but not their contents
        |> String.replace(~r/[„“"]/u, "")
        # remove spaced dashes
        |> String.replace(~r/ [–-] /u, " ")
        # expand Klgv.
        |> String.replace("Klgv.", "Kleingartenverein")
        # remove numbers from "Kleingartenverein 1234"
        |> String.replace(~r/Kleingartenverein \d+/, "Kleingartenverein")
        # remove superfluous whitespace
        |> String.replace(~r/\s+/, " ")
        |> String.trim()

      bbox = polyline_to_bbox(a.bbox)
      geometry = remap_geojson(a.geometry)
      %{a | name: name, bbox: bbox, geometry: geometry}
    end)
  end

  @spec polyline_to_bbox(binary()) :: Geo.BoundingBox.t()
  def polyline_to_bbox(polyline) do
    [{min_lon, min_lat}, {max_lon, max_lat}] = Polyline.decode(polyline, polyline_precision())
    %Geo.BoundingBox{min_lon: min_lon, max_lon: max_lon, min_lat: min_lat, max_lat: max_lat}
  end

  defp keys_to_atoms(map) when is_map(map) do
    Enum.into(map, %{}, fn {k, v} -> {String.to_atom(k), keys_to_atoms(v)} end)
  end

  defp keys_to_atoms(list) when is_list(list) do
    Enum.map(list, &keys_to_atoms/1)
  end

  defp keys_to_atoms(obj), do: obj

  defp remap_geojson(%{type: "Polygon", coordinates: polygon}) do
    # a polygon is a list of multiple rings, with the first one being the
    # "outer" ring, and the subsequent ones the "holes"
    Enum.map(polygon, &Enum.map(&1, fn [lon, lat] -> %Geo.Point{lat: lat, lon: lon} end))
  end

  defp remap_geojson(%{type: "MultiPolygon", coordinates: multi}) do
    # a multi polygon is a list of polygons
    Enum.flat_map(multi, &remap_geojson(%{type: "Polygon", coordinates: &1}))
  end

  def debug() do
    File.mkdir_p!(Path.dirname(debug_path(:cache)))
    File.write!(debug_path(:cache), "container will not automatically exit while file exists")
    render(true)
    File.rm(debug_path(:cache))
  end

  @doc """
  Render imports the .osm.pbf file and runs our export SQL query to generate the
  JSON export. The container is kept around to avoid having to re-run the
  Nominatim import if merely the query changes. It checks the source's modified
  timestamp to automatically re-create the container as needed.
  """
  @impl Basemap.Renderable
  def render(debug \\ false) do
    # avoid unclean debug exits from hanging normal renders
    if !debug && File.exists?(debug_path(:cache)), do: File.rm(debug_path(:cache))

    File.mkdir_p!(path(:cache, ""))
    Enum.each(@queries, fn query -> File.write!(query_path(query, :cache), query_sql(query)) end)
    File.write!(script_path(:cache), export_script())

    source = source_updated_at()

    case Util.Docker.container_created_at(@full_ref) do
      {:error, _} ->
        Logger.info("Creating new Nominatim container (doesn't exist yet)")
        container_create_new()

      {:ok, container} when container < source ->
        Logger.info("Creating new Nominatim container (.osm.pbf is newer)")
        Util.Docker.stop_and_remove(@full_ref)
        container_create_new()

      {:ok, container} when container >= source ->
        if pg_volume_mounted?() do
          Logger.info("(Re)starting existing Nominatim container")
          Util.Docker.start(@full_ref)
        else
          Logger.info("Creating new Nominatim container (database not on #{@pg_volume} volume)")
          Util.Docker.stop_and_remove(@full_ref)
          container_create_new()
        end
    end
  end

  # Containers created before the volume was mounted at the PostgreSQL home keep
  # their database inside the container, where it is lost when it is recreated.
  defp pg_volume_mounted?() do
    case System.cmd(
           "docker",
           [
             "inspect",
             Util.Docker.names(@full_ref).container,
             "--format",
             "{{range .Mounts}}{{.Name}}:{{.Destination}} {{end}}"
           ],
           stderr_to_stdout: true
         ) do
      {out, 0} -> String.contains?(out, "#{@pg_volume}:#{@pg_home} ")
      _ -> false
    end
  end

  defp container_create_new() do
    mem_bytes = available_memory()
    cached_wikipedia = wikipedia_dump_cached?()

    if !cached_wikipedia do
      Logger.info("Letting Nominatim download the Wikipedia importance dump into our cache")
      File.write!(wikipedia_path(:cache), "")
    end

    environment = %{
      "PBF_PATH" => source(:container),
      "FREEZE" => "true",
      # a path makes the image use the cached dump, "true" makes it download
      "IMPORT_WIKIPEDIA" => if(cached_wikipedia, do: wikipedia_path(:container), else: "true"),
      "IMPORT_STYLE" => "extratags",
      "POSTGRES_WORK_MEM" => "#{round_to_multiple_of_two(mem_bytes / 15)}B"
    }

    mounts = %{
      source(:cache) => source(:container),
      target(:cache) => target(:container)
    }

    mounts =
      if cached_wikipedia,
        do: mounts,
        else: Map.put(mounts, wikipedia_path(:cache), @wikipedia_download_path)

    [exe | args] = Util.low_priority_cmd_prefix()

    Util.Docker.run(
      @full_ref,
      %{
        mounts: mounts,
        environment: environment,
        docker_args: [
          "--shm-size",
          round_to_multiple_of_two(mem_bytes / 4),
          "--entrypoint",
          exe,

          # keep container around so we can re-run our SQL query without having
          # to re-import Nominatim
          "--rm=false",
          "-v",
          "#{@pg_volume}:#{@pg_home}"
        ],
        command_args: args ++ ["bash", script_path(:container)],
        run_as_local_user: false
      },
      stdout: IO.stream(:stdio, :line),
      name: elem(@full_ref, 0)
    )
  end

  # The dump only changes every few months, so a cached copy is reused. A failed
  # download leaves a truncated file behind, which the size check rejects.
  defp wikipedia_dump_cached?() do
    path = wikipedia_path(:cache)

    case File.stat(path) do
      {:ok, %{size: size}} when size >= @wikipedia_min_bytes ->
        Util.IO.age_in_days(path) <= @wikipedia_max_age_days

      _ ->
        false
    end
  end

  # PostgreSQL keeps its data in a version specific directory, so the volume is
  # mounted at the parent and the actual directory is created here. Asking
  # pg_lsclusters avoids hardcoding a version that an image update would move,
  # which would silently put the database into the container itself again.
  defp postgres_cluster_script() do
    """
    pg_version="$(pg_lsclusters --no-header | awk 'NR==1 { print $1 }')"
    pg_data="$(pg_lsclusters --no-header | awk 'NR==1 { print $6 }')"

    if [ "$pg_data" != "#{@pg_home}/$pg_version/main" ]; then
      echo "expected the PostgreSQL data directory below #{@pg_home}, got $pg_data" >&2
      exit 1
    fi

    if [ "$(stat -c %d "#{@pg_home}")" = "$(stat -c %d /)" ]; then
      echo "#{@pg_home} is not a volume, refusing to import into the container" >&2
      exit 1
    fi

    chown postgres:postgres "#{@pg_home}"

    # the image ships a cluster with these settings, but it is hidden by our
    # volume. Creating it here instead of letting the image do it keeps the
    # encoding, which would otherwise default to SQL_ASCII (no locale is set).
    if [ ! -f "$pg_data/PG_VERSION" ]; then
      mkdir -p "$pg_data"
      chown postgres:postgres "$(dirname "$pg_data")" "$pg_data"
      sudo -u postgres "/usr/lib/postgresql/$pg_version/bin/initdb" \
        --encoding=UTF8 --locale=#{@pg_locale} --pgdata="$pg_data"
    fi

    pbf_mtime="$(stat -c %Y "#{source(:container)}")"
    """
  end

  defp export_script() do
    sudo = "sudo --preserve-env --user=nominatim"

    queries =
      Enum.map_join(@queries, "\n\n", fn query ->
        """
        #{sudo} -- \
          psql \
            --dbname=nominatim \
            --no-align \
            --tuples-only \
            --variable=ON_ERROR_STOP=1 \
            --file=#{query_path(query, :container)} \
          | gzip --fast \
          | #{sudo} -- tee #{export(query, :container)} > /dev/null \
          #{if !(query in @queries_blocking), do: "&"}
        """
      end)

    """
    set -euo pipefail

    #{postgres_cluster_script()}

    # similar to upstream start.sh but with our user id. Belongs to the
    # container, unlike the import, which belongs to the volume.
    if [ ! -f "/configured" ]; then
      if getent passwd 1000 > /dev/null; then
        userdel "$(getent passwd 1000 | cut -d: -f1)"
      fi
      useradd --create-home nominatim --uid #{Util.user_id()}
      /app/config.sh
      touch /configured
    fi

    if [ "$(cat "#{@pg_import_marker}" 2>/dev/null || true)" != "$pbf_mtime" ]; then
      rm -f "#{@pg_import_marker}"
      /app/init.sh
      echo "$pbf_mtime" > "#{@pg_import_marker}"
    else
      echo "already ran Nominatim import, just rerunning queries"
    fi

    # export
    service postgresql start
    #{queries}

    # maybe keep shell open if we want to debug
    if [ -f "#{debug_path(:container)}" ]; then
      rm "#{debug_path(:container)}"
      echo "Container is live for debugging. Exec into it like so:"
      echo "    docker exec -unominatim -it #{Util.Docker.names(@full_ref).container} psql"
      echo "and export from the REPL like so:"
      echo "   \\pset tuples_only"
      echo "   \\pset format unaligned"
      echo "   \\o #{path(:container, "export_*.json")}"
      echo "followed by the full query."
      echo "Exit by CTRL+\\\\"
      echo ""
      echo "The original queries are in #{path(:container, "export_*.sql")}"
      echo "They are being executed in the background."
      wait
      echo "Original queries have finished execution."
      sleep 1d
      exit $?
    fi

    wait
    """
  end

  # using PostgreSQL functions would be nicer, but they are considerably slower.
  # Not sure why that is, they should be inline-able and executable without
  # performance penalty.
  defp to_meili_geo(name) do
    """
    JSONB_BUILD_OBJECT(
      'lng', ROUND(ST_X(ST_CENTROID(#{name}))::numeric, 5),
      'lat', ROUND(ST_Y(ST_CENTROID(#{name}))::numeric, 5)
    )
    """
    |> String.replace("\n", " ")
  end

  defp to_importance(value) do
    "ROUND(#{value}*100000)"
  end

  def polyline_precision(), do: 5

  defp to_elixir_bbox(name) do
    """
    ST_AsEncodedPolyline(ST_SetSRID(
      ST_MakeLine(
        ST_MakePoint(ST_XMin(#{name}), ST_YMin(#{name})),
        ST_MakePoint(ST_XMax(#{name}), ST_YMax(#{name}))
      ),
    4326), #{polyline_precision()})
    """
    |> String.replace("\n", " ")
  end

  # OSM objects (mostly suburbs) sometimes carry several postcodes separated by
  # semicolons, which then get inherited by everything below them.
  defp to_single_postcode(codes, near) do
    """
    CASE WHEN #{codes} LIKE '%;%'
      THEN pick_postcode(#{codes}, #{near})
      ELSE #{codes}
    END
    """
    |> String.replace("\n", " ")
  end

  defp to_single_postcode_address(address, near) do
    """
    CASE WHEN #{address}->'postcode' LIKE '%;%'
      THEN #{address} || HSTORE('postcode', pick_postcode(#{address}->'postcode', #{near}))
      ELSE #{address}
    END
    """
    |> String.replace("\n", " ")
  end

  defp to_boost_search_result(name) do
    """
    CASE
      WHEN '#{Settings.r(:boost_search_results_within)}' = ANY(#{name}) THEN 1
      ELSE 30
    END
    """
    |> String.replace("\n", " ")
  end

  defp query_sql(:prepare) do
    bbox = Geo.BoundingBox.to_string_bounds(Settings.r(:bounds), ",")

    """
    -- stable array unique
    CREATE OR REPLACE FUNCTION array_unique(anyarray) RETURNS anyarray AS
    $body$
    SELECT
      array_agg(distinct_value ORDER BY first_index)
    FROM (
      SELECT value AS distinct_value, min(index) AS first_index
      FROM unnest($1) WITH ORDINALITY AS input(value, index)
      GROUP BY value
    ) AS unique_input
    ;
    $body$
    LANGUAGE 'sql' IMMUTABLE STRICT;

    -- picks the most plausible postcode out of a semicolon separated list: the
    -- one whose postcode centroid is closest to the given geometry. Falls back
    -- to the smallest postcode if none of them are known.
    CREATE OR REPLACE FUNCTION pick_postcode(codes TEXT, near GEOMETRY) RETURNS TEXT AS
    $body$
    SELECT candidate
    FROM REGEXP_SPLIT_TO_TABLE(codes, '\\s*;\\s*') AS input(candidate)
    LEFT JOIN location_postcode AS pc ON pc.postcode = candidate
    ORDER BY ST_Distance(pc.geometry::geography, near::geography) ASC NULLS LAST, candidate ASC
    LIMIT 1
    ;
    $body$
    LANGUAGE 'sql' STABLE;


    -- combo is basically "placex", joined with extra information from linked
    -- tables. Some columns are already condensed to avoid code repetition.
    --
    -- It needs to be materialized, because otherwise the geometry index isn't
    -- used, not sure why.
    CREATE MATERIALIZED VIEW IF NOT EXISTS combo AS (
      SELECT
        CONCAT(main1.osm_type, main1.osm_id) AS id,
        main1.osm_type,
        main1.place_id,
        main1.importance,
        main1.rank_address,
        main1.rank_search,
        main1.class,
        main1.type,
        main1.admin_level,
        main1.name,
        main1.housenumber,
        main1.address - ARRAY['country', '_inherited'] AS address,
        SLICE(
          main1.extratags,
          ARRAY['border_type', 'branch', 'name:prefix', 'vending', 'wikidata']
        ) || (
          -- remove likely addresses from operator field (Foobar GmbH, Bazstreet 123)
          HSTORE('operator', REGEXP_REPLACE(main1.extratags->'operator', 'mbH, .*', 'mbH'))
          -- but do not include NULL values
          - 'operator=>null'::HSTORE
        ) AS extratags,
        COALESCE(main1.extratags->'layer', '0') AS layer,
        main1.centroid,
        main1.geometry,
        -- merge joined names for addresses
        array_unique(ARRAY_REMOVE(ARRAY_AGG(
          main2.name->'name'
          ORDER BY help1.cached_rank_address DESC, help2.cached_rank_address DESC
        ), NULL)) AS parents_name,
        -- grab from parents because of wrong postcode on main1 object itself
        (SELECT (ARRAY_REMOVE(
          ARRAY_AGG(
            main2.address->'postcode'
            ORDER BY help1.cached_rank_address DESC, help2.cached_rank_address DESC
          ),
          NULL
        ))[1]) AS parents_postcode
      FROM placex AS main1
      LEFT JOIN place_addressline AS help1
      ON help1.isaddress = TRUE AND help1.place_id = main1.place_id
      LEFT JOIN place_addressline AS help2
      ON help2.isaddress = TRUE AND help2.place_id = main1.parent_place_id AND help1.place_id IS NULL
      LEFT JOIN placex AS main2
      ON COALESCE(help1.address_place_id, help2.address_place_id) = main2.place_id
      WHERE
        -- filter which results to keep for searching
            (main1.name->'name' IS NOT NULL OR main1.type IN ('compressed_air') OR main1.housenumber IS NOT NULL)
        AND (main1.name->'name' IS NOT NULL OR main1.extratags IS NULL OR main1.extratags->'vending' IS NULL OR main1.extratags->'vending' IN ('bicycle_tube'))
        -- auto-merged by Nominatim, so ignore
        -- see https://nominatim.org/release-docs/develop/develop/Database-Layout/#search-tables
        AND main1.linked_place_id IS NULL
        AND main2.linked_place_id IS NULL
        -- if we import Wikipedia, there will be entries for the entire world. So
        -- we filter it down to our area of interest again.
        AND main1.geometry && ST_MakeEnvelope(#{bbox}, 4326)
      GROUP BY
        main1.osm_type,
        main1.osm_id,
        main1.place_id,
        main1.importance,
        main1.rank_address,
        main1.rank_search,
        main1.class,
        main1.type,
        main1.admin_level,
        main1.name,
        main1.housenumber,
        main1.address,
        main1.extratags,
        main1.centroid,
        main1.geometry
    );
    CREATE INDEX IF NOT EXISTS combo_geo ON combo USING gist (geometry);
    CREATE INDEX IF NOT EXISTS combo_streets ON combo USING btree (osm_type, class) WHERE class='highway' AND osm_type='W';
    VACUUM ANALYZE combo;

    #{kreuzungsskizzen_sql()}
    """
  end

  # extracts all objects that should be searchable
  defp query_sql(:search) do
    """
    WITH
      -- interpol is an expanded version of "location_property_osmline", which
      -- contains house number interpolation ways.
      interpol AS (
        SELECT
          parent_place_id,
          hn::text,
          CASE
            WHEN geometrytype(linegeo) = 'POINT' THEN linegeo
            ELSE ST_LineInterpolatePoint(linegeo, (hn - startnumber) / (endnumber - startnumber))
          END AS centroid
        FROM (
          SELECT
            parent_place_id,
            startnumber,
            endnumber::float,
            linegeo,
            generate_series(startnumber, endnumber, step) AS hn
          FROM location_property_osmline
        ) AS tmp
      ),

      -- convenience for "intersections" later on
      streets AS NOT MATERIALIZED (
        SELECT * FROM combo
        WHERE class = 'highway'
        AND osm_type = 'W'
      )

    -- convert to JSON and fix incorrect escaping of backslashes
    SELECT
      regexp_replace(row_to_json(reduced)::TEXT, '\\\\', '\\', 'g')
    FROM (
      -- this converts the raw "combo" into a suitable format for export
      SELECT
        -- limit max length of ID column for Meilisearch
        --SUBSTRING(STRING_AGG(combo.id, '-'), 0, 500) AS id,
        (ROW_NUMBER() OVER())*10+1 AS id,
        #{to_importance("AVG(combo.importance)")} AS importance,
        ROUND(AVG(combo.rank_address)) AS rank_address,
        ROUND(AVG(combo.rank_search)) AS rank_search,
        combo.class,
        t.type,
        combo.admin_level,
        combo.name,
        #{to_single_postcode_address("combo.address", "ST_UNION(combo.centroid)")} AS address,
        HSTORE(STRING_AGG(NULLIF(combo.extratags::TEXT, ''), ',')) AS extratags,
        -- repeat name in boost for certain important objects
        (CASE WHEN
          (combo.class = 'place' AND t.type IN ('borough', 'city', 'county', 'hamlet', 'island', 'islet', 'municipality', 'neighbourhood', 'plot', 'quarter', 'region', 'suburb', 'town', 'village'))
          OR (combo.class = 'boundary' AND t.type = 'administrative')
          OR (combo.class = 'highway')
          THEN combo.name->'name'
          ELSE combo.housenumber
        END) AS boost,
        #{to_meili_geo("ST_UNION(combo.centroid)")} AS _geo,
        #{to_elixir_bbox("ST_UNION(combo.geometry)")} AS bbox,
        combo.parents_name,
        #{to_single_postcode("combo.parents_postcode", "ST_UNION(combo.centroid)")} AS parents_postcode,
        #{to_boost_search_result("combo.parents_name")} AS rank_boosted_areas,
        (combo.name->'name' IS NULL AND combo.housenumber IS NOT NULL) AS housenumber_only
      FROM combo
      -- merge all segments of the same named highway regardless of OSM type,
      -- but keep type for POI-like highway entries (e.g. bus stops)
      CROSS JOIN LATERAL (SELECT CASE WHEN combo.class = 'highway' AND combo.type NOT IN ('bus_stop', 'platform') THEN NULL ELSE combo.type END) AS t(type)
      WHERE (
        -- keep all named entries everywhere, but drop nameless (housenumber-only)
        -- entries outside the boost area since they are not useful for this app
        combo.name->'name' IS NOT NULL
        OR '#{Settings.r(:boost_search_results_within)}' = ANY(combo.parents_name)
      )
      GROUP BY
        combo.class,
        t.type,
        combo.admin_level,
        combo.name,
        combo.address,
        combo.housenumber,
        combo.parents_name,
        combo.parents_postcode


      UNION


      -- this builds "placex" style house number results from interpolated housenumbers
      SELECT
        -- CONCAT(combo.id, '-interpol', interpol.hn) AS id,
        (ROW_NUMBER() OVER())*10+2 AS id,
        -- same importance/ranks as other house numbers
        #{to_importance(0.00000999999999995449)} AS importance,
        30 AS rank_address,
        30 AS rank_search,
        -- the parent is always a street, so won't have more detailed tags
        'building' AS class,
        'house' AS type,
        combo.admin_level,
        NULL AS name,
        hstore(ARRAY[
          'street', combo.name->'name',
          'housenumber', interpol.hn
        ]) AS address,
        ''::hstore AS extratags,
        interpol.hn AS boost,
        #{to_meili_geo("interpol.centroid")} AS _geo,
        #{to_elixir_bbox("interpol.centroid")} AS bbox,
        combo.parents_name,
        #{to_single_postcode("combo.parents_postcode", "interpol.centroid")} AS parents_postcode,
        #{to_boost_search_result("combo.parents_name")},
        TRUE AS housenumber_only
      FROM combo
      INNER JOIN interpol ON interpol.parent_place_id = combo.place_id
      WHERE
        combo.name->'name' IS NOT NULL
        AND combo.class='highway'
        AND combo.osm_type='W'
        AND '#{Settings.r(:boost_search_results_within)}' = ANY(combo.parents_name)
      GROUP BY
        combo.id,
        combo.admin_level,
        combo.name,
        combo.parents_name,
        combo.parents_postcode,
        interpol.hn,
        interpol.centroid


      UNION


      -- artificial POIs for intersections
      SELECT
        -- limit max length of ID column for Meilisearch
        -- SUBSTRING(STRING_AGG(intersections.id, '_'), 0, 500) AS id,
        (ROW_NUMBER() OVER())*10+3 AS id,
        #{to_importance("MIN(intersections.importance)")} AS importance,
        MIN(intersections.rank_address) AS rank_address,
        MIN(intersections.rank_search) AS rank_search,
        'intersection' AS class,
        'intersection' AS type,
        MIN(intersections.admin_level) AS admin_level,
        intersections.name,
        NULL AS address,
        CASE WHEN intersections.knotennummer IS NOT NULL
          THEN HSTORE('knotennummer', intersections.knotennummer)
          ELSE ''::hstore
        END AS extratags,
        CASE WHEN intersections.knotennummer IS NOT NULL
          THEN 'Kreuzung ' || intersections.knotennummer || ' Knoten Knotennummer'
          ELSE NULL
        END AS boost,
        #{to_meili_geo("ST_UNION(intersections.geometry)")} AS _geo,
        #{to_elixir_bbox("ST_UNION(intersections.geometry)")} AS bbox,
        intersections.parents_name,
        #{to_single_postcode("MIN(intersections.parents_postcode)", "ST_CENTROID(ST_UNION(intersections.geometry))")} AS parents_postcode,
        #{to_boost_search_result("intersections.parents_name")},
        FALSE AS housenumber_only
      FROM (
        SELECT
          CONCAT(one.id, '_', two.id) AS id,
          HSTORE(
            'name',
            CONCAT(one.name->'name', ' & ', two.name->'name')
          ) AS name,
          LEAST(one.parents_postcode, two.parents_postcode) AS parents_postcode,
          ARRAY(
            SELECT *
            FROM UNNEST(one.parents_name)
            WHERE UNNEST = ANY(two.parents_name)
          ) AS parents_name,
          (one.importance+two.importance)/2 AS importance,
          (one.rank_address+two.rank_address)/2 AS rank_address,
          (one.rank_search+two.rank_search)/2 AS rank_search,
          (one.admin_level+two.admin_level)/2 AS admin_level,
          ST_ClusterDBSCAN(
            ST_Intersection(one.geometry, two.geometry),
            eps := 0.0001,
            minpoints := 2)
            OVER () AS cluster,
          ST_Intersection(one.geometry, two.geometry) AS geometry,
          k.knotennummer
        FROM streets AS one
        INNER JOIN streets AS two
        ON ST_Intersects(one.geometry, two.geometry)
        -- perf optimization. Bounding box checks are also done by ST_Intersects,
        -- but the query planner doesn't pick the geo index for looping without it.
        AND one.geometry && two.geometry
        AND one.layer = two.layer
        LEFT JOIN LATERAL (
          SELECT knotennummer FROM kreuzungsskizzen
          WHERE ST_DWithin(kreuzungsskizzen.geom, ST_Centroid(ST_Intersection(one.geometry, two.geometry)), 0.00135)
          ORDER BY ST_Distance(kreuzungsskizzen.geom, ST_Centroid(ST_Intersection(one.geometry, two.geometry)))
          LIMIT 1
        ) k ON true
        WHERE one.name->'name' < two.name->'name'
      ) AS intersections
      GROUP BY name, parents_name, cluster, knotennummer
      HAVING
        St_Area(ST_Envelope(St_Union(intersections.geometry))) < 0.00001
        AND '#{Settings.r(:boost_search_results_within)}' = ANY(intersections.parents_name)
    ) reduced;
    """
  end

  # extracts all areas which might be useful for matching GPS coords to names
  defp query_sql(:area) do
    bbox = Geo.BoundingBox.to_string_bounds(Settings.r(:bounds), ",")

    """
    -- expand areas slightly to still be able to name paths alongside it
    \\set expand_in_meter 10

    SELECT
      -- convert to JSON and fix incorrect escaping of backslashes
      regexp_replace(array_to_json(array_agg(areas))::TEXT, '\\\\', '\\', 'g')
    FROM (
      SELECT
        name->'name' AS name,
        class,
        type,
        #{to_elixir_bbox("geometry")} AS bbox,
        ST_AsGeoJSON (
          ST_Buffer(geometry::geography, :expand_in_meter)::geometry
        )::jsonb AS geometry
      FROM placex
      WHERE
        importance >= 0.15
        AND name->'name' IS NOT NULL
        AND ST_Area(geometry, true) >= 5000
        AND geometry && ST_MakeEnvelope(#{bbox}, 4326)
        AND class IN ('landuse', 'leisure', 'natural')
        AND type IN ('allotments', 'farmland', 'forest', 'meadow', 'garden', 'nature_reserve', 'park', 'wood')
      -- put most specific items on top
      ORDER BY importance ASC, ST_Area(geometry, true) ASC
    ) areas;
    """
  end

  defp kreuzungsskizzen_sql do
    centroids = Search.Kreuzungsskizzen.centroids()

    if centroids == %{} do
      """
      DROP TABLE IF EXISTS kreuzungsskizzen;
      CREATE TABLE kreuzungsskizzen (knotennummer TEXT, geom GEOMETRY(Point, 4326));
      """
    else
      values =
        Enum.map_join(centroids, ",\n    ", fn {knoten, %{lat: lat, lon: lon}} ->
          "('#{knoten}', ST_SetSRID(ST_MakePoint(#{lon}, #{lat}), 4326))"
        end)

      """
      DROP TABLE IF EXISTS kreuzungsskizzen;
      CREATE TABLE kreuzungsskizzen (knotennummer TEXT, geom GEOMETRY(Point, 4326));
      INSERT INTO kreuzungsskizzen VALUES
          #{values};
      CREATE INDEX ON kreuzungsskizzen USING gist (geom);
      ANALYZE kreuzungsskizzen;
      """
    end
  end

  @spec available_memory(non_neg_integer()) :: pos_integer()
  @gigabyte 1024 * 1024 * 1024
  defp available_memory(minimum_bytes \\ 1 * @gigabyte) do
    {:ok, pid} = GenServer.start_link(:memsup, [], name: :memsup)
    data = :memsup.get_system_memory_data()
    GenServer.stop(pid)

    available =
      Keyword.get(
        data,
        :available_memory,
        # approximation in case available memory is not present
        Keyword.get(data, :cached_memory, 0) +
          Keyword.get(data, :buffered_memory, 0) +
          Keyword.get(data, :free_memory, 0)
      )

    max(available, minimum_bytes)
  end

  @spec round_to_multiple_of_two(number()) :: pos_integer()
  defp round_to_multiple_of_two(bytes) do
    bytes = max(bytes, 2)
    exp = round(:math.log(bytes) / :math.log(2))
    round(:math.pow(2, exp))
  end
end
