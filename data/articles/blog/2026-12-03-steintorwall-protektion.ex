defmodule Data.Article.Blog.SteintorwallProtektion do
  use Article.Default

  def title(), do: "Nordseite Steintorwall (Altmannbrücke bis Steintordamm)"

  def summary(),
    do: "Der 2m breite Radfahrstreifen soll zur Protected-Bike-Lane aufgewertet werden."

  def type(), do: :planned
  def start(), do: ~d[2027Q2]
  def stop(), do: ~d[2027Q2]

  def tags(), do: ["radroute-2", "radroute-concept-a", "br-mitte-03", "1GR", "FR5", "FR6"]

  def map_image do
    {name(),
     [
       {"LSBG Hamburg", "https://lsbg.hamburg.de/ueber-uns/kontakt"}
     ]}
  end

  def links(_assigns) do
    [
      {"fertiger Entwurf, Erläuterungen und Karte", ~d[2026-11],
       "https://sitzungsdienst-hamburg-mitte.hamburg.de/bi/vo020.asp?VOLFDNR=1020839"}
    ]
  end

  def text(assigns) do
    ~H"""
    <h4>Alter Zustand</h4>
    <p>In Fahrtrichtung Norden ist ein 2,0m breiter <.ref>Radfahrstreifen</.ref> vorhanden.</p>

    <.h4_planning ref={@ref} checked={@show_map_image}/>
    <p>Der Radfahrstreifen soll mittels Trennelementen besser vom KFZ-Verkehr abgegrenzt werden. Die rote Einfärbung wird stellenweise ergänzt.</p>

    <h4>Quelle</h4>
    <.structured_links ref={@ref}/>
    """
  end
end
