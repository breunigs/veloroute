defmodule Data.Article.Blog.WaidmannstrasseGrosseBahnstrasse do
  use Article.Default

  def title(), do: "Waidmannstraße und Große Bahnstraße (Fernbahnhof Diebsteich)"
  def summary(), do: "Teilweise Kopenhagener Radwege, meist Mischverkehr bei Tempo 50."

  def type(), do: :planned
  def start(), do: ~d[2029]
  def stop(), do: ~d[2031]

  def tags(), do: ["radroute-concept-c"]

  def tracks(),
    do:
      Data.Article.Blog.GrosseBahnstrasse.tracks() ++
        Data.Article.Static.RadrouteConceptC.tracks()

  def map_image do
    {name(),
     [
       {"LSBG Hamburg", "https://lsbg.hamburg.de/ueber-uns/kontakt"},
       {"BPR Ingenieure GmbH & Co. KG", "https://bpr-ingenieurbuero.de/#kontakt"}
     ]}
  end

  def links(_assigns) do
    [
      {"1. Entwurf: Erläuterungen und Lagepläne", ~d[2026-12],
       "https://sitzungsdienst-altona.hamburg.de/bi/vo020.asp?VOLFDNR=1019125"}
    ]
  end

  def text(assigns) do
    ~H"""
    <h4>Alter Zustand</h4>
    <p>In der <.v bounds="9.939047,53.568209,9.945922,53.570444" lon={9.943639} lat={53.568942} dir="backward" ref={@ref} highlight="Waidmannstraße">Waidmannstraße in Richtung Bahnhof</.v> ist nur kaum befahrbares Kopfsteinpflaster vorhanden. <.v bounds="9.939047,53.568209,9.945922,53.570444" lon={9.940563} lat={53.568831} dir="forward" ref={@ref} highlight="Waidmannstraße">In der Gegenrichtung</.v> gibt es einen schmalen Hochbordradweg, der mangels Fußweg auch von Fußgängern genutzt wird.</p>

    <p>In der <.v bounds="9.93376,53.569808,9.940173,53.573558" lon={9.935691} lat={53.572414} dir="forward" ref={@ref} highlight="Große Bahnstraße">Großen Bahnstraße</.v> ist gut befahrbarer Asphalt. Eigene Radwege gibt es hier nicht.</p>

    <p>Im <.v bounds="9.93469,53.572185,9.937535,53.573558" lon={9.936196} lat={53.573074} dir="forward" ref={@ref}>Holstenkamp</.v> bzw. der <.v bounds="9.942502,53.568209,9.945922,53.569593" lon={9.944216} lat={53.568888} dir="forward" ref={@ref}>Kieler Straße</.v> sind beidseitig schmale, benutzungspflichtige <.ref>Hochbordradwege</.ref> vorhanden.</p>

    <.h4_planning ref={@ref} checked={@show_map_image} />
    <p>Der Radverkehr wird hauptsächlich im <.ref>Mischverkehr</.ref> bei Tempo 50 geführt.</p>

    <p>In der Großen Bahnstraße werden von Holstenkamp bis <.v bounds="9.93376,53.569881,9.935919,53.571868" lon={9.9346} lat={53.570981} dir="forward" ref={@ref} highlight="Große Bahnstraße">ca. Hausnummer 100</.v> <.ref>Kopenhagener Radwege</.ref> angelegt. Sie werden rund 2m breit und an der Bushaltestelle unterbrochen.</p>

    <p>In der Waidmannstraße gibt es nur in Richtung Kieler Straße ab der <.v bounds="9.941413,53.568214,9.944681,53.569593" lon={9.942543} lat={53.568841} dir="forward" ref={@ref}>Memellandallee</.v> einen 2,25m breiten Kopenhagener Radweg. In Richtung Bahnhof ist kurz nach der Kreuzung noch ein 1,75m breiter <.ref>Radfahrstreifen</.ref>, der an der Bushaltestelle unterbrochen wird. Danach folgt noch ein kurzes Stück <.ref>Schutzstreifen</.ref>.</p>

    <p>In der <.v bounds="9.943519,53.568209,9.945922,53.569593" lon={9.945286} lat={53.568886} dir="backward" ref={@ref}>Langenfelder Straße</.v> sind zur Kreuzung hin 2,25m breite Radfahrstreifen geplant. Sie gehen zunächst in Schutzstreifen über, und vorm <.v bounds="9.943519,53.568209,9.945922,53.569593" lon={9.944786} lat={53.568933} dir="forward" ref={@ref}>Stenvort</.v> dann in den Mischverkehr. Wo die Hochbordradwege neu gemacht werden, erhalten sie 2,0m Breite.</p>

    <p>In den Kreuzungen Holstenkamp bzw. Kieler Straße wird man jeweils vom Hochbordradweg auf einen Radfahrstreifen abgeleitet. Es ist <.ref>indirektes Linksabbiegen</.ref> vorgesehen. Der Zick-Zack an der Kieler Straße fällt weg.</p>

    <h4>Meinung</h4>
    <p>Keine Radwege aber Tempo 50? Das geht so nicht. Wenn der Platz nicht ausreicht muss entweder eine Tempo 20 Zone her, oder die Verkehrsplanung muss KFZ-Einbahnstraßen vorsehen. Der Bahnhof muss schließlich auch für Kinder gut erreichbar sein.</p>

    <p>Immerhin kann man an der Kieler Straße und am Holstenkamp erstmals brauchbar abbiegen.</p>

    <h4>Quelle</h4>
    <.structured_links ref={@ref} />
    """
  end
end
