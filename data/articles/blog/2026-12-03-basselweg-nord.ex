defmodule Data.Article.Blog.BasselwegNord do
  use Article.Default

  def title(), do: "Basselweg (nördlicher Teil; Radroute 2)"

  def type(), do: :planned
  def start(), do: ~d[2028Q4]

  def tags(), do: ["radroute-2", "VR-E008.1"]

  def summary(),
    do:
      "Basselweg wird zwischen Gazellenkamp und Borchertweg zur Fahrradstraße. KFZ-Einbahnstraße bleibt wie heute."

  def map_image do
    {name(),
     [
       {"Bezirksamt Eimsbüttel – Fachamt Management des öffentlichen Raumes",
        "https://www.hamburg.de/politik-und-verwaltung/bezirke/bezirksamt-eimsbuettel/ihr-bezirksamt/fachamt-management-des-oeffentlichen-raumes-58482"},
       {"Ingenieurbüro Münster GmbH", "https://ib-muenster.de/kontakt/"}
     ]}
  end

  def links(_assigns) do
    [
      {"1. Entwurf: Erläuterungen und Lagepläne", ~d[2026-11],
       "https://sitzungsdienst-eimsbuettel.hamburg.de/bi/vo020.asp?VOLFDNR=1012308"}
    ]
  end

  def text(assigns) do
    ~H"""
    <h4>Alter Zustand</h4>
    <p>Zwischen <.v bounds="9.931482,53.591776,9.936026,53.59514" lon={9.933819} lat={53.592552} dir="backward" ref={Radroute2}>Koppelstraße</.v> und <.v bounds="9.931482,53.591776,9.936026,53.59514" lon={9.933066} lat={53.594127} dir="backward" ref={Radroute2}>Hagenbeckallee</.v> wird der Radverkehr auf der <.ref>Fahrbahn</.ref> bei Tempo 50 km/h abgewickelt.</p>

    <p>Zwischen <.v bounds="9.931482,53.591776,9.936026,53.59514" lon={9.933066} lat={53.594127} dir="backward" ref={Radroute2}>Hagenbeckallee</.v>  und <.v bounds="9.930553,53.593941,9.935097,53.597305" lon={9.932891} lat={53.596596} dir="backward" ref={Radroute2}>Gazellenkamp</.v> wird der Basselweg zur KFZ-Einbahnstraße. In Richtung Norden steht die wahlweise die Fahrbahn oder ein linksseitiger <.ref>Hochbordradweg</.ref> zur Verfügung. In Richtung Süden darf nur der Hochbordradweg benutzt werden.</p>

    <.h4_planning ref={@ref} checked={@show_map_image} />
    <p>Ab der <.v bounds="9.931546,53.591978,9.935622,53.595613" lon={9.933556} lat={53.593032} dir="backward" ref={Radroute2}>Borchertstraße</.v> wird der Basselweg zur Fahrradstraße mit KFZ frei. Die Einbahnstraßen-Regelung bleibt wie heute. Die Breite der Fahrbahn fällt dort mit 5,30m etwas schmäler aus als heute. Im südlichen Teil mit 6,50m dagegen etwas breiter.</p>

    <p>An der Kreuzung mit der Hagenbeckallee erhält der Basselweg Vorrang. Dies wird mittels Gehwegüberfahrten verdeutlicht.</p>

    <p><.v bounds="9.931739,53.595352,9.934217,53.597517" lon={9.93277} lat={53.596788} dir="forward" ref={Radroute2} highlight="Gazellenkamp">Direkt am Gazellenkamp</.v> bleibt der Hochbordradweg in Richtung Süden wie heute. Die Ableitung auf die Fahrbahn erfolgt ca. <.v bounds="9.931739,53.595352,9.934217,53.597517" lon={9.932739} lat={53.596283} dir="forward" ref={Radroute2}>Höhe Hausnummer 96</.v>.</p>

    <p>Zudem werden erstmals Fahrradbügel aufgestellt.</p>

    <h4>Quelle</h4>
    <.structured_links ref={@ref} />
    """
  end
end
