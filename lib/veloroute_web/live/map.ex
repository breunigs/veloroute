defmodule VelorouteWeb.Live.Map do
  use VelorouteWeb, :live_component
  require Logger
  require Settings

  @default_route_groups Settings.c(:map_layers)
                        |> Enum.map(&struct!(Layer, &1))
                        |> Enum.filter(fn %Layer{active: a} -> a end)
                        |> Enum.map(fn %Layer{route_group: rg} -> rg end)
                        |> Enum.uniq()

  @default_assigns %{
    styles: Settings.c(:map_styles),
    layers: Settings.c(:map_layers),
    server_route_groups: @default_route_groups,
    initial: true,
    highlight_route: nil
  }

  @static_map_sizes [
    {500, 250},
    {340, 480},
    {500, 500},
    {900, 350},
    {1100, 450},
    {700, 700},
    {1300, 500},
    {1300, 600},
    {1600, 600},
    {1800, 750},
    {1920, 960}
  ]

  def static_map_sizes, do: @static_map_sizes

  def mount(socket) do
    {:ok, assign(socket, @default_assigns)}
  end

  def update(assigns, socket) do
    socket =
      socket
      |> assign(assigns)
      |> filter_styles_by_env()
      |> assign_active_style_id()
      |> update_server_route_groups()
      |> reset_layers_on_change()
      |> maybe_enable_forced_layers()
      |> highlight_route()
      |> maybe_map_preview()
      |> push_changes()

    {:ok, socket}
  end

  defp filter_styles_by_env(%{assigns: %{styles: styles}} = socket) do
    env = Application.get_env(:veloroute, :env)

    styles =
      Enum.filter(styles, fn style ->
        envs = Map.get(style, :only, [env])
        Enum.member?(envs, env)
      end)

    assign(socket, :styles, styles)
  end

  @spec render(%{:styles => any, optional(any) => any}) :: any()
  def render(assigns) do
    assigns =
      assigns
      |> assign_active_style_id()
      |> assign_initial_layers()

    ~H"""
    <div role="region" aria-label="Straßenkarte, die ausgewählte Radrouten anzeigt" id="mapOuter" phx-mounted={JS.ignore_attributes("class")}>
      <div phx-update="ignore" phx-mounted={JS.ignore_attributes(["class"])} id={@id} data-style={@active_style_id} data-highlight={@highlight} data-layers={@initial_layers}>
        <%= @preview_image %>
        <div id="indicator"></div>
      </div>

      <div id="layerSwitcher">
        <button title="Routen und Kartenhintergründe auswählen" aria-haspopup="true" aria-controls="layerSwitcherMenu"></button>
        <div class="maplibregl-ctrl-group" id="layerSwitcherMenu" role="menu" style="visibility: collapse">
          <%= for style <- @styles do %>
            <button
              value={style.id}
              class={"style #{if style.active, do: "active"}"}
              aria-checked={if style.active, do: "true", else: "false"}
              role="menuitemradio"
              phx-target={@myself}
              phx-click="switch-style"><%= style.name %></button>
          <% end %>

          <div class="layerSpacer"></div>

          <Components.TagHelpers.map_image_toggle_layer_switcher
            ref={@current_page}
            lang={@lang}
            checked={@show_map_image}
          />

          <%= for layer <- @layers do %>
            <button
              value={layer.name}
              class={"layer #{if layer.active, do: "active"}"}
              aria-checked={if layer.active, do: "true", else: "false"}
              role="menuitemcheckbox"
              phx-target={@myself}
              phx-click={
                Phoenix.LiveView.JS.push("toggle-layer")
                |> Phoenix.LiveView.JS.dispatch("plausible", detail: %{event: "toggleLayer"})
              }><%= layer.name %></button>
          <% end %>


        </div>
      </div>
    </div>
    """
  end

  def handle_event("toggle-layer", %{"value" => val}, %{assigns: %{layers: layers}} = socket) do
    layers =
      Enum.map(layers, fn %{name: name, active: active} = layer ->
        %{layer | active: if(name == val, do: !active, else: active)}
      end)

    socket = socket |> assign(:layers, layers) |> push_changes()
    {:noreply, socket}
  end

  def handle_event("switch-style", %{"value" => val}, %{assigns: %{styles: styles}} = socket) do
    styles = Enum.map(styles, fn style -> %{style | active: style.id == val} end)
    socket = socket |> assign(:styles, styles) |> push_changes()
    {:noreply, socket}
  end

  def handle_event("show-routes", %{"name" => selected}, %{assigns: %{layers: layers}} = socket) do
    layers =
      Enum.map(layers, fn %{name: name, route_group: rg} = layer ->
        %{layer | active: name == selected || rg == nil}
      end)

    socket = socket |> assign(:layers, layers) |> push_changes()
    {:noreply, socket}
  end

  @push_to_frontend [:layers, :styles, :highlight]
  defp push_changes(%{assigns: assigns} = socket) do
    updates =
      Enum.reduce(assigns, %{}, fn {key, val}, updates ->
        updated? = key in @push_to_frontend && updated?(socket, key)
        if updated?, do: Map.put(updates, key, val), else: updates
      end)

    # need to reapply the layer selection on style switch
    updates =
      if is_map_key(updates, :styles) && !default_layers?(assigns),
        do: Map.put(updates, :layers, assigns.layers),
        else: updates

    if map_size(updates) > 0,
      do: Phoenix.LiveView.push_event(socket, :map, updates),
      else: socket
  end

  # Applying these after the first tiles rebuilds every affected bucket.
  defp assign_initial_layers(assigns) do
    layers = if default_layers?(assigns), do: nil, else: JSON.encode!(assigns.layers)
    assign(assigns, :initial_layers, layers)
  end

  @default_visibility Settings.c(:map_layers)
                      |> Enum.into(%{}, fn %{name: name, active: active} ->
                        {name, active}
                      end)
  defp default_layers?(assigns) do
    Enum.all?(assigns.layers, fn %{name: name, active: active} ->
      @default_visibility[name] == active
    end)
  end

  defp update_server_route_groups(socket) do
    route_groups =
      [socket.assigns.current_page, socket.assigns.video_parent]
      |> Util.compact()
      |> Enum.uniq()
      |> Enum.flat_map(&Article.Decorators.related_route_groups(&1))

    # always show ungrouped layers (i.e. articles)
    route_groups = if route_groups == [], do: @default_route_groups, else: [nil | route_groups]
    route_groups = route_groups |> Enum.uniq() |> Enum.sort()

    Logger.debug("Server side layers: #{inspect(route_groups)}")

    assign(socket, server_route_groups: route_groups)
  end

  defp highlight_route(socket) do
    assign(socket, highlight: socket.assigns.video_route_id || socket.assigns[:highlight])
  end

  defp reset_layers_on_change(socket) do
    if updated?(socket, :server_route_groups) do
      layers =
        Enum.map(socket.assigns.layers, fn ll ->
          %{ll | active: ll.route_group in socket.assigns.server_route_groups}
        end)

      socket
      |> assign(:layers, layers)
    else
      socket
    end
  end

  defp maybe_enable_forced_layers(%{assigns: assigns} = socket) do
    if function_exported?(assigns.current_page, :forced_map_layers, 0) do
      forced = assigns.current_page.forced_map_layers()

      layers =
        Enum.map(assigns.layers, fn %{name: name, active: active} = layer ->
          %{layer | active: if(name in forced, do: true, else: active)}
        end)

      socket |> assign(:layers, layers) |> push_changes()
    end || socket
  end

  defp updated?(socket, key) do
    Phoenix.Component.changed?(socket, key) &&
      (!Phoenix.Component.changed?(socket, :initial) ||
         socket.assigns[key] != @default_assigns[key])
  end

  def assign_active_style_id(%Phoenix.LiveView.Socket{assigns: %{styles: styles}} = socket) do
    assign(socket, :active_style_id, active_style_id(styles))
  end

  def assign_active_style_id(%{styles: styles} = assigns) do
    assign(assigns, :active_style_id, active_style_id(styles))
  end

  defp active_style_id(styles) do
    %{id: id} = Enum.find(styles, fn %{active: active} -> active end)
    id
  end

  defp maybe_map_preview(%{assigns: %{preview_image: _any}} = socket), do: socket

  defp maybe_map_preview(%{assigns: assigns} = socket) do
    cz = VelorouteWeb.VariousHelpers.to_string_center_zoom(assigns.initial_map_bounds)

    assigns =
      assign(assigns, %{
        cz: cz,
        sizes: @static_map_sizes
      })

    preview_image = ~H"""
    <picture id="mapPreview">
      <%= for {w, h} <- @sizes do %>
        <source
          media={"(max-width: #{div(3*w, 2)}px) and (max-height: #{2*h}px)"}
          srcset={"/map/___static/#{@cz}/#{w}x#{h}?highlightRoute=#{@video_route_id}"}>
      <% end %>
      <img src={"/map/___static/#{@cz}/500x250?highlightRoute=#{@video_route_id}"} fetchpriority="high">
    </picture>
    """

    assign(socket, :preview_image, preview_image)
  end
end
