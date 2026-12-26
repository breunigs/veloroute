defmodule Data.Article.Blog.GeorgWilhelmStrasse do
  use Article.Default

  def created_at(), do: ~D[2021-11-07]
  def updated_at(), do: ~D[2026-12-12]

  def title(), do: "Georg-Wilhelm-Straße (Freizeitroute 6)"

  def summary(),
    do:
      "Meist Protected-Bike-Lane, die an Bushalten unterbrochen wird. Ein Teil bleibt Hochbordradweg. Alle 2,0m breit. Ausnahme: 1,5m breiter Radfahrstreifen an Kreuzung Mengestraße."

  def start(), do: ~d[2021-08-02]
  def stop(), do: ~d[2026-03-31]
  def construction_site_id_hh(), do: [13785, 292_964, 303_875, 477_228, 967_714, 3_564_895]

  def type(), do: :construction
  def tags(), do: ["FR6"]

  def map_image do
    {name(),
     [
       {"LSBG Hamburg", "https://lsbg.hamburg.de/ueber-uns/kontakt"}
     ]}
  end

  def links(_assigns) do
    [
      {"Baustelleninfo", ~d[2025-10],
       "https://lsbg.hamburg.de/resource/blob/784446/e34d0b3cba89b0501c10f260b15f9f7e/georg-wilhelm-strasse-fortsetzung-bauarbeiten-zwischen-kuckuckshorn-und-kurdamm-anliegerinformation-oktober-2025-data.pdf"},
      #  "https://lsbg.hamburg.de/resource/blob/784446/d9f57cd3ed353a28a39e71c1d57f7e55/georg-wilhelm-strasse-baustopp-zwischen-kuckuckshorn-und-kurdamm-anliegerinformation-juli-2025-data.pdf"},
      # {"Baustelleninfo: Mengestraße bis Neuhöfer Straße", "September 2023",
      #  "https://web.archive.org/web/20230921083029if_/https://lsbg.hamburg.de/resource/blob/688502/cbd7324b28143d931e98fbac3969be35/georg-wilhelm-strasse-mengestrasse-bis-neuhoefer-strasse-anliegerinformation-september-2023-data.pdf"},
      {"Pressemitteilung zum Umbau", "Februar 2023",
       "https://www.hamburg.de/bvm/medien/16946456/2023-02-28-bvm-willhemsburg/"},
      {"Baustelleninfo: Neuhöfer Straße bis Harburger Chaussee", "Februar 2023",
       "https://web.archive.org/web/20230410130958if_/https://lsbg.hamburg.de/resource/blob/664806/07473997d201a9f92dd6a6dca1ff0aa3/georg-wilhelm-strasse-neuhoefer-strasse-bis-harburger-chaussee-anliegerinformation-februar-2023-data.pdf"},
      {"Baustelleninfo: Pollhornweg bis Mengestraße", "Januar 2023",
       "https://lsbg.hamburg.de/resource/blob/784446/3f79359ca9dfb4c2001dd380892e7b84/georg-wilhelm-strasse-pollhornweg-bis-mengestrasse-anliegerinformation-januar-2023-data.pdf"},
      {"Pressemitteilung zum Baustart",
       "https://www.hamburg.de/bvm/medien/16828174/2023-01-11-bvm-georg-wilhelm-strasse/"},
      {"Erläuterungsbericht",
       "https://lsbg.hamburg.de/resource/blob/784168/7d1503a0485f2ca10b1da559f16c61b9/georg-wilhelm-strasse-abgestimmte-planung-bericht-data.pdf"},
      {"Änderungen der überarbeiteten Fassung",
       "https://lsbg.hamburg.de/resource/blob/784164/1258e0913eda7992fbf84489850b8d01/georg-wilhelm-strasse-abgestimmte-planung-nachtrag-bericht-data.pdf"},
      {"überarbeitete Lagepläne",
       "https://lsbg.hamburg.de/resource/blob/784166/8c18e6d959eb1654987d047ca3478d17/georg-wilhelm-strasse-abgestimmte-planung-nachtrag-plaene-data.pdf"}
    ]
  end

  def text(assigns) do
    ~H"""
    <h4>Stand 2026</h4>
    <p>Die Planung wurde abermals angepasst. Protected-Bike-Lane ist jetzt Standard statt Ausnahme. Der Artikel wurde entsprechend überarbeitet.</p>

    <h4>Alter Zustand</h4>
    <p>In Fahrtrichtung Süden gibt es ab der <.v bounds="9.989831,53.498059,9.993479,53.502053" lon={9.991347} lat={53.500837} dir="forward" ref={Freizeitroute6}>Mengestraße</.v> keine eigene Radspur und man muss mit den Autos im <.ref>Mischverkehr</.ref> fahren. Bei Gegenverkehr wird man auch häufig ohne ausreichenden Sicherheitsabstand überholt. In Richtung Norden gibt es einen <.ref>Hochbordradweg</.ref>, der jedoch von Vielen falsch herum befahren wird. An den Bushaltestellen führt der Radweg entweder knapp hinter dem Bushäuschen oder mitten durch den Wartebereich der Fahrgäste.</p>

    <.h4_planning ref={@ref} checked={@show_map_image}/>
    <p>In <.v bounds="9.989184,53.498013,9.993594,53.501119" lon={9.991343} lat={53.500452} dir="forward" ref={Freizeitroute6}>Fahrtrichtung Süden</.v> wird größtenteils eine 2,0m breite <.ref>Protected-Bike-Lane</.ref> angelegt. Ausnahmen sind Zufahrten und Bushaltestellen. Dort muss man entweder hinter dem Bus warten oder sich in den KFZ-Verkehr einordnen um vorbeizufahren.</p>

    <p>In <.v bounds="9.989972,53.495931,9.992364,53.49853" lon={9.991024} lat={53.496083} dir="backward" ref={Freizeitroute6}>Richtung Norden</.v> wird der Hochbordradweg neu gepflastert bzw. mit Wurzelbrücken („TTE-System“) ausgestattet. Er wird auf 2,0m verbreitert. An der <.v bounds="9.990578,53.497892,9.992087,53.498597" lon={9.991198} lat={53.498015} dir="backward" ref={Freizeitroute6} highlight="Ziegelerstraße">Einmündung Ziegelerstraße</.v> erfolgt eine Ableitung auf die Fahrbahn. Ab dort wird der Radweg ähnlich gestaltet wie in Richtung Süden. Zur <.v bounds="9.990232,53.499613,9.99239,53.500678" lon={9.991452} lat={53.499908} dir="backward" highlight="Mengestraße" ref={Freizeitroute6}>Kreuzung mit der Mengestraße</.v> hin wird ein 1,5m breiter Radfahrstreifen aufgemalt.</p>

    <h4>Meinung</h4>
    <p>Es ist gut, dass die Georg-Wilhelm-Straße endlich Radwege in beide Richtungen erhält.</p>

    <p>Es ist schade, dass man weiterhin die Radwege an den Bushalten auflöst, statt den <.v bounds="9.993298,53.582858,9.996807,53.584328" lon={9.995211} lat={53.583653} dir="backward" ref={BrEimsbuettelIsebek}>Radweg wie an der Streekbrücke</.v> hinter dem Wartehäuschen vorbeizuführen.</p>

    <h4>Quelle</h4>
    <.structured_links ref={@ref}/>
    """
  end
end
