import AppKit
import Kern

// Scrollen in der Übersicht: mitten in der Liste wandert die Markierung, am Ende scrollt die Liste normal weiter
// (bis zu den leeren Ordnern ganz unten). Erfundene Ordner und Sessions.
@MainActor
func scrollSelbsttest() {
    var geprueft = 0
    func pruef(_ ok: Bool, _ was: String) { precondition(ok, "Scrollen: " + was); geprueft += 1 }
    let of = "/x/scrolltest"
    let suite = "orchestrator-scrolltest"
    let d = UserDefaults(suiteName: suite)!
    d.removePersistentDomain(forName: suite)
    let po = Projekte(reihenfolge: [of, "/x/zweite-karte"])
    po.einstellungen = AppEinstellungen(defaults: d, umgebung: [:])
    po.setzen(["Farben", "Startseite", "Formular"].enumerated().map { i, n in
        AgentSession(id: "r\(i)", kurz: "r\(i)000000", name: n, cwd: of, kind: "background", state: "done", startedAt: Double(10 - i))
    })
    for n in ["Leer Z", "Leer M", "Kunde A"] {
        po.gruppeAnlegen(of)
        let id = po.gruppen[of]![0].id
        po.gruppeAendern(id, pfad: of) { $0.name = n }
        po.benennt = nil
    }
    po.legen("r2", inGruppe: po.gruppen[of]!.first { $0.name == "Kunde A" }!.id, pfad: of, umbenennen: false)
    po.offen = of
    let folge = po.sichtbareFolge().map(\.id)
    pruef(folge.count == 3, "drei Ziele \(folge)")
    pruef(po.gruppenAnzeige(in: of).unten.map(\.name) == ["Leer M", "Leer Z"], "leere Ordner bleiben unten \(po.gruppenAnzeige(in: of).unten.map(\.name))")

    var sc = UebersichtScroll()
    func rad(_ dy: CGFloat) -> Bool {
        sc.ereignis(deltaY: dy, praezise: false, trackpad: false, nachlauf: false,
                    amEnde: { po.amEnde(runter: $0) }, schritt: { _ = po.scrollSchritt(runter: $0) })
    }
    func pad(_ dy: CGFloat, nachlauf: Bool = false) -> Bool {
        sc.ereignis(deltaY: dy, praezise: true, trackpad: true, nachlauf: nachlauf,
                    amEnde: { po.amEnde(runter: $0) }, schritt: { _ = po.scrollSchritt(runter: $0) })
    }

    // Mausrad: mitten in der Liste wandert die Markierung, das Ereignis wird verschluckt.
    po.markiert = folge[0]
    pruef(!rad(-1) && po.markiert == folge[1], "Mausrad runter mitten in der Liste bewegt die Markierung")
    pruef(!rad(-1) && po.markiert == folge[2], "Mausrad runter auf das letzte Ziel")
    pruef(po.amEnde(runter: true) && !po.amEnde(runter: false), "Markierung auf dem letzten Ziel ist unten am Ende")
    pruef(rad(-1) && po.markiert == folge[2], "Mausrad am Ende: Liste scrollt weiter, Markierung bleibt")
    pruef(rad(-3) && po.markiert == folge[2] && sc.summe == 0, "weiteres Mausrad am Ende bleibt bei der Liste")
    pruef(!rad(1) && po.markiert == folge[1], "Mausrad hoch: Markierung wandert wieder")
    pruef(!rad(1) && po.markiert == folge[0], "Mausrad hoch auf das erste Ziel")
    pruef(rad(1) && po.markiert == folge[0], "Mausrad oben am Ende: Liste scrollt bis ganz oben")
    // Schnelles Drehen über das Ende hinaus: der Rest des Ereignisses verfällt, erst das nächste scrollt die Liste.
    po.markiert = folge[1]
    pruef(!rad(-5) && po.markiert == folge[2] && sc.summe == 0, "Rest nach dem letzten Ziel verfällt")

    // Trackpad: Schritte je 28 Punkte, am Ende frei für den Rest der Geste samt Nachlauf.
    po.markiert = folge[0]
    sc.neueGeste()
    pruef(!pad(-30) && po.markiert == folge[1], "Trackpad: erster Schritt")
    pruef(!pad(-30) && po.markiert == folge[2], "Trackpad: zweiter Schritt auf das letzte Ziel")
    pruef(pad(-30) && sc.frei && po.markiert == folge[2], "Trackpad am Ende: Liste scrollt weiter")
    pruef(pad(12) && po.markiert == folge[2], "Richtungswechsel in derselben Geste bleibt bei der Liste")
    pruef(pad(0) && pad(-40, nachlauf: true), "Ende der Geste und Nachlauf gehen an die Liste")
    sc.neueGeste()
    pruef(!sc.frei && !pad(-40, nachlauf: true), "neue Geste: Nachlauf ohne freie Liste wird verschluckt")
    pruef(!pad(30) && po.markiert == folge[1], "neue Geste hoch bewegt wieder die Markierung")
    sc.neueGeste()
    pruef(!pad(-10) && !pad(-10, nachlauf: true) && po.markiert == folge[1], "Nachlauf mitten in der Liste wird verschluckt")

    // Ohne Markierung setzt der erste Schritt sie, eine leere Liste scrollt immer frei.
    sc.neueGeste()
    po.markiert = nil
    pruef(!po.amEnde(runter: true) && !rad(-1) && po.markiert == folge[0], "ohne Markierung setzt das Scrollen sie")
    po.offen = "/x/zweite-karte"
    pruef(po.amEnde(runter: true) && po.amEnde(runter: false) && rad(-1) && rad(1), "leere Liste: Scrollen geht an die Liste")

    // Projektkarten: letzte Karte markiert, weiter runter scrollt die Kartenliste.
    po.offen = nil
    po.ansicht = .projekte
    po.markiertProjekt = of
    pruef(!rad(-1) && po.markiertProjekt == "/x/zweite-karte", "Karten: Markierung wandert")
    pruef(rad(-1) && po.markiertProjekt == "/x/zweite-karte", "Karten am Ende: Liste scrollt weiter")
    d.removePersistentDomain(forName: suite)
    print("Selbsttest Scrollen \(geprueft)/\(geprueft) grün")
}
