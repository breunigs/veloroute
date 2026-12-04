defmodule Data.Article.Blog.WiesendammWest do
  use Article.Default

  def title(), do: "Wiesendamm – Borgweg bis Saarlandstraße (Bezirksroute N6)"

  def updated_at(), do: ~D[2026-12-04]

  def summary(),
    do:
      "(fast) durchgängige Radfahrstreifen. Wegen Baumerhalt Breite von 1,85m bis 2,50m. Mehr Abstellbügel und Parkbänke."

  def type(), do: :planned

  def tags(), do: ["br-nord-n6"]

  def map_image do
    {name(),
     [
       {"Bezirksamt Hamburg-Nord",
        "https://www.hamburg.de/politik-und-verwaltung/bezirke/hamburg-nord/wirtschaft-bauen-umwelt-70292"}
     ]}
  end

  def links(_assigns) do
    [
      {"2. Entwurf, Lagepläne und Erläuterung", ~d[2026-12],
       "https://sitzungsdienst-hamburg-nord.hamburg.de/bi/vo020.asp?VOLFDNR=1017407"},
      {"1. Entwurf, Lageplan und Erläuterung", "Mai 2024",
       "https://sitzungsdienst-hamburg-nord.hamburg.de/bi/vo020.asp?VOLFDNR=1014007"}
    ]
  end

  def text(assigns) do
    ~H"""
    <h4>Stand Dezember 2026</h4>
    <p>Der zweite Entwurf bringt vor allem Detailänderungen. Wichtigste Neuigkeit: durch den Bau der U5 hat die Umsetzung kein Zeitfenster mehr. Aus dem gleichen Grund wird auch das Planungsgebiet kleiner. Das Stück zwischen Barmbeker Straße und Borgweg inkl. Kreuzung wird getrennt geplant.</p>

    <h4>Alter Zustand</h4>
    <p><.v bounds="10.011874,53.584906,10.047674,53.591509" lon={10.015996} lat={53.589922} dir="forward" ref={BrNordN6}>Richtung Bahnhof Barmbek</.v> gibt es anfangs keine eigenen Radwege – es wird im <.ref>Mischverkehr</.ref> geradelt. <.v bounds="10.011527,53.587427,10.026449,53.5915" lon={10.018371} lat={53.589547} dir="forward" ref={BrNordN6}>Etwas später</.v> beginnt ein <.ref>Hochbordradweg</.ref> ohne erkennbare Aufleitung, der auch teilweise in der <.ref>Dooring-Zone</.ref> verläuft. Nach der <.v bounds="10.017782,53.587138,10.032368,53.591234" lon={10.020781} lat={53.589243} dir="forward" ref={BrNordN6}>Brücke über den Goldbekkanal</.v> beginnt dann ein rund 1,5m breiter <.ref>Radfahrstreifen</.ref>. Kurz vor der <.v bounds="10.028178,53.586153,10.038572,53.590294" lon={10.031333} lat={53.587957} dir="forward" ref={BrNordN6} highlight="Saarlandstraße">Kreuzung mit der Saarlandstraße</.v> kann wahlweise im Mischverkehr oder auf einem Hochbordradweg weitergefahren werden.</p>

    <p><.v bounds="10.010602,53.586818,10.03583,53.591603" lon={10.032761} lat={53.588126} dir="backward" ref={BrNordN6}>Richtung Bahnhof Borgweg</.v> gibt es einen rund 1,0m breiten Hochbordradweg in der Dooring-Zone. Ab <.v bounds="10.011317,53.5883,10.021055,53.591582" lon={10.019416} lat={53.589539} dir="backward" ref={BrNordN6}>Wiesenstieg</.v> wird dieser auf einen 1,5m breiten Radfahrstreifen überführt, der <.v bounds="10.011317,53.5883,10.021055,53.591582" lon={10.019416} lat={53.589539} dir="backward" ref={BrNordN6}>kurz vorm Borgweg</.v> wieder endet.</p>

    <.h4_planning ref={@ref} checked={@show_map_image}/>
    <p>Im gesamten Abschnitt werden Radfahrstreifen vorgesehen. Wegen Baumerhalt werden sie 1,85m bis 2,5m breit. Um Dooring-Unfällen vorzubeugen sind 50cm Sicherheitsabstand geplant.</p>

    <p>An Bushalten wird der Radweg unterbrochen, sodass man entweder im KFZ-Verkehr vorbeifahren oder hinter dem Bus warten muss. Am östlichen Ende werden bis zum Umbau der <.a ref={KreuzungSaarlandstrasseWiesendamm}>Kreuzung Saarlandstraße/Wiesendamm</.a> Überleitungen zu vorhandenen Radwegen eingerichtet. Am westlichen Ende beginnen bzw. enden die Radfahrstreifen ohne Überleitung.</p>

    <p>Hinzu kommen zahlreiche neue Radbügel, auch für Lastenräder, ggf. eine StadtRAD Station, und ein paar neue Sitzbänke und Bäume.</p>


    <h4>Meinung</h4>
    <p>Im Vergleich zu heute erhält der Radverkehr durchgängige und klare Wege. Die fehlende Trennung vom KFZ-Verkehr, vor allem von Falschparkern, ist schade. Sie ist aber gut begründet und der Kompromiss mit Radfahrstreifen akzeptabel.</p>

    <p>Die Querungsstellen für den Fußverkehr könnten jedoch konsequent mit Zebrastreifen aufgewertet werden. Das erleichtert auch das Erreichen der richtigen Straßenseite mit dem Fahrrad und hilft Geister- oder Gehwegradeln zu vermeiden. Immerhin hat der 2. Entwurf der Schule einen Zebrastreifen zugestanden.</p>

    <h4>Quelle</h4>
    <.structured_links ref={@ref}/>
    """
  end
end
