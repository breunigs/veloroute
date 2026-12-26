defmodule Data.Article.Blog.NeueStrasse do
  use Article.Default

  def title(),
    do: "Neue Straße – Am Soldatenfriedhof bis Buxtehuder Straße (Radroute 10, Freizeitroute 6)"

  def start(), do: ~d[2024-10-28]
  def stop(), do: ~d[2025-05-16]
  def construction_site_id_hh(), do: [1_122_273]

  def summary(), do: "Abschnitt soll abgeflachtes Pflaster bekommen."

  def type(), do: :finished

  def tags(), do: ["radroute-10", "10", "FR6"]

  def links(_assigns) do
    [
      {"Fertigstellung", ~d[2025-06],
       "https://harburg-aktuell.de/news/verkehr/bauarbeiten-fertig-ab-heute-abend-wieder-freie-fahrt-in-der-neuen-stra%C3%9Fe.html"},
      {"Letzter Bauabschnitt", ~d[2025-04],
       "https://www.hamburg.de/politik-und-verwaltung/bezirke/harburg/aktuelles/pressemeldungen/vollsperrung-neue-strasse-1050624"},
      {"Baufortschritt", ~d[2024-12],
       "https://www.hamburg.de/politik-und-verwaltung/bezirke/harburg/aktuelles/pressemeldungen/strassenbauarbeiten-vollsperrung-neue-strasse-1004646"},
      {"Pressemitteilung zum Umbau", ~d[2024-10],
       "https://www.hamburg.de/politik-und-verwaltung/bezirke/harburg/aktuelles/pressemeldungen/vollsperrung-neue-strasse-980960"},
      {"hamburg.de/baustellen", ~d[2024-10],
       "https://bauweiser.hamburg.de/cockpit/steckbriefeweb"},
      {"Direktlink Baustellen Steckbrief", ~d[2024-10],
       "https://bauweiser.hamburg.de/api/steckbriefeweb/id/1122273"}
    ]
  end

  def text(assigns) do
    ~H"""
    <h4>Alter Zustand</h4>
    <p>Die Straße ist mit klassischem Kopfsteinpflaster befestigt. Entsprechend holprig ist die Fahrt.</p>

    <h4>Vorhaben</h4>
    <p>Laut Baustellenankündigung soll die <.ref>Fahrbahn</.ref> neu gepflastert werden. Dabei soll ein „glattes“ Pflaster eingebaut werden. Vermutlich ist abgeflachtes bzw. geschliffenes Pflaster gemeint, was z.B. auch auf dem <.v bounds="9.982951,53.465614,9.988446,53.467453" lon={9.985716} lat={53.466357} dir="forward" ref={Freizeitroute6}>Gehweg beim Kanalplatz</.v> verbaut wurde.</p>

    <p>Auch das Pflaster um die <.v bounds="9.979481,53.463228,9.981618,53.464361" lon={9.980392} lat={53.463744} dir="backward" ref={Alltagsroute10}>Lämmertwiete</.v> soll vereinheitlicht werden.</p>

    <h4>Links</h4>
    <.structured_links ref={@ref}/>
    """
  end
end
