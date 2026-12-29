import AppKit
import SwiftUI
import Kern

// Reiter „Aktiv“ als Baum (oben und im Projekt): Zeilen, Ebenen, nur der Sessionname, Zahlen auch zugeklappt, eigener Klappzustand
// je Ansicht getrennt von den Popups, Pfeiltasten, Enter und Shift-Klick über die sichtbare Folge. Zeichnet aktiv.png und
// projekt-aktiv.png. Nur erfundene Projekte und Sessions.
@MainActor
func aktivSelbsttest() {
    var geprueft = 0
    func pruef(_ ok: Bool, _ was: String) {
        if !ok { fputs("Aktiv: \(was)\n", stderr) }   // im Release-Build zeigt precondition keinen Text
        precondition(ok, "Aktiv: " + was)
        geprueft += 1
    }
    let basis = "/Users/demo/Projekte"
    let web = "\(basis)/website-relaunch", mobil = "\(basis)/mobile-app", skripte = "\(basis)/skripte"
    func sess(_ id: String, _ name: String, _ pfad: String, _ state: String, _ zeit: Double) -> AgentSession {
        AgentSession(id: id, kurz: id + "000000", name: Projekte.name(pfad) + " - " + name, cwd: pfad, kind: "background", state: state, startedAt: zeit)
    }
    // ohneKarte: dazu eine Session in einem Ordner ohne Karte (nur für den Test, nicht im Bild).
    func daten(ohneKarte: Bool = false) -> Projekte {
        let p = Projekte(reihenfolge: [web, mobil, "\(basis)/data-pipeline"])
        for (pfad, name) in [(web, "Barrierefreiheit"), (web, "Sprint 12"), (mobil, "Release 2.4")] {
            p.gruppeAnlegen(pfad)
            p.gruppeAendern(p.gruppen[pfad]![0].id, pfad: pfad) { $0.name = name }
        }
        p.benennt = nil
        p.setzen([
            sess("a1", "_ - Login-Seite überarbeiten", web, "blocked", 1796727412),
            sess("a2", "Sprint 12 - API-Tests reparieren", web, "working", 1796735584),
            sess("a6", "Sprint 12 - Suchindex aufbauen", web, "blocked", 1796720000),
            sess("a7", "Barrierefreiheit - Kontraste prüfen", web, "working", 1796736500),
            sess("a8", "Barrierefreiheit - Tastaturnavigation", web, "working", 1796731000),
            sess("a3", "_ - Release-Notes schreiben", web, "done", 1796700000),
            sess("b1", "_ - Push-Benachrichtigungen", mobil, "working", 1796730000),
            sess("b3", "Release 2.4 - Login per Face-ID", mobil, "blocked", 1796736000),
            sess("b2", "_ - Dunkles Design", mobil, "done", 1796720000),
        ] + (ohneKarte ? [sess("s1", "_ - Backup prüfen", skripte, "working", 1796700000)] : []))
        p.zusatzSetzen(kontext: ["a1": 42, "a2": 76, "a6": 18, "a7": 55, "a8": 31, "b1": 31, "b3": 64], antwort: [:])
        p.aktivSekunden = ["a1": 2 * 3600 + 300, "a2": 1500, "a6": 640, "a7": 5400, "a8": 90, "b1": 90, "b3": 3600]
        return p
    }
    func baum(_ p: Projekte, _ pfad: String? = nil) -> [String] { p.aktivBaum(in: pfad).map { "\($0.ebene) \($0.titel)" } }
    func reiter(_ p: Projekte, _ pfad: String?, _ titel: String) -> PopupZeile? { p.aktivBaum(in: pfad).first { $0.session == nil && $0.titel == titel } }
    func zahlen(_ z: PopupZeile?) -> String { z.map { "\($0.auf ? "auf" : "zu") \($0.zahl.warten)/\($0.zahl.arbeiten)" } ?? "-" }
    func ids(_ l: [AgentSession]) -> [String] { l.map(\.id) }

    // MARK: Baumzeilen
    let p = daten(ohneKarte: true)
    let oben = ["0 website-relaunch", "1 Login-Seite überarbeiten", "1 Sprint 12", "2 Suchindex aufbauen", "2 API-Tests reparieren",
                "1 Barrierefreiheit", "2 Kontraste prüfen", "2 Tastaturnavigation",
                "0 mobile-app", "1 Push-Benachrichtigungen", "1 Release 2.4", "2 Login per Face-ID",
                "0 skripte", "1 Backup prüfen"]
    pruef(baum(p) == oben, "oben: Projekt, lose Sessions, Ordner, Sessions im Ordner \(baum(p))")
    let projekt = ["0 Login-Seite überarbeiten", "0 Sprint 12", "1 Suchindex aufbauen", "1 API-Tests reparieren",
                   "0 Barrierefreiheit", "1 Kontraste prüfen", "1 Tastaturnavigation"]
    pruef(baum(p, web) == projekt, "im Projekt: ohne Projektzeile, lose oben, dann die Ordner \(baum(p, web))")
    pruef(baum(p, mobil) == ["0 Push-Benachrichtigungen", "0 Release 2.4", "1 Login per Face-ID"], "anderes Projekt \(baum(p, mobil))")
    let namen = p.aktivBaum().filter { $0.session != nil }.map(\.titel)
    pruef(namen.allSatisfy { !$0.contains(" - ") && !$0.contains("website-relaunch") && !$0.contains("mobile-app") },
          "Sessionzeile nur mit Namen, ohne Projekt und Ordner \(namen)")
    pruef(p.aktivBaum().compactMap(\.session).allSatisfy { $0.wartet || $0.arbeitet }, "nur wartende und arbeitende Sessions")
    pruef(Set(ids(p.aktivBaum().compactMap(\.session))) == Set(ids(p.aktive())), "oben dieselben Sessions wie bisher")
    pruef(Set(ids(p.aktivBaum(in: web).compactMap(\.session))) == Set(ids(p.aktive(in: web))), "im Projekt dieselben Sessions wie bisher")
    // Gleiche Gruppierung wie die Glühbirne: aufgeklappt sind beide Bäume gleich.
    pruef(Meldungen.zeilen(p, offen: false).map { "\($0.ebene) \($0.titel)" } == oben, "gleiche Gruppierung wie die Glühbirne")
    // Wartende zuerst: Ordner mit wartender Session vor den anderen, im Ordner die wartende vor der neueren arbeitenden.
    pruef(reiter(p, web, "Sprint 12").map { z in p.aktivBaum(in: web).firstIndex { $0.id == z.id }! } == 1, "Ordner mit wartender Session zuerst")
    // Zahlen an Projekt und Ordner.
    let z0 = ["website-relaunch", "Sprint 12", "Barrierefreiheit", "mobile-app", "Release 2.4"].map { zahlen(reiter(p, nil, $0)) }
    pruef(z0 == ["auf 2/3", "auf 1/1", "auf 0/2", "auf 1/1", "auf 1/0"], "Zahlen oben \(z0)")
    pruef(zahlen(reiter(p, web, "Sprint 12")) == "auf 1/1" && zahlen(reiter(p, web, "Barrierefreiheit")) == "auf 0/2", "Zahlen im Projekt")

    // MARK: Zuklappen, eigene Schlüssel je Ansicht
    let sprintOben = reiter(p, nil, "Sprint 12")!.id, sprintProjekt = reiter(p, web, "Sprint 12")!.id
    pruef(sprintOben != sprintProjekt, "oben und im Projekt eigene Schlüssel")
    pruef(sprintOben != Meldungen.schluessel(offen: false, web, ordner: "Sprint 12") && sprintProjekt != Meldungen.schluessel(offen: false, web, ordner: "Sprint 12"),
          "Schlüssel getrennt von den Popups")
    p.aktivKlappen(sprintProjekt)
    pruef(baum(p, web) == projekt.filter { !["1 Suchindex aufbauen", "1 API-Tests reparieren"].contains($0) }, "im Projekt: Ordner zu blendet seine Sessions aus \(baum(p, web))")
    pruef(zahlen(reiter(p, web, "Sprint 12")) == "zu 1/1", "zugeklappter Ordner zählt weiter \(zahlen(reiter(p, web, "Sprint 12")))")
    pruef(baum(p) == oben, "oben bleibt aufgeklappt")
    pruef(Meldungen.zeilen(p, offen: false).count == oben.count && p.popupZu.isEmpty, "Popup bleibt aufgeklappt")
    let webOben = reiter(p, nil, "website-relaunch")!.id
    p.aktivKlappen(webOben)
    pruef(baum(p) == ["0 website-relaunch"] + oben.drop { $0 != "0 mobile-app" }, "oben: Projekt zu blendet alles darunter aus \(baum(p))")
    pruef(zahlen(reiter(p, nil, "website-relaunch")) == "zu 2/3", "zugeklapptes Projekt zählt weiter")
    p.aktivKlappen(webOben)
    p.aktivKlappen(sprintOben)
    pruef(zahlen(reiter(p, nil, "Sprint 12")) == "zu 1/1" && !baum(p).contains("2 Suchindex aufbauen"), "oben: Ordner zu, Zahlen bleiben")
    Meldungen.klappen(p, Meldungen.schluessel(offen: false, web))
    pruef(reiter(p, nil, "website-relaunch")?.auf == true && baum(p).count == oben.count - 2, "Popup klappt den Reiter Aktiv nicht mit")
    p.popupZu = []
    // Neue Daten (Abfrage alle paar Sekunden): der Klappzustand bleibt, die Zahlen folgen.
    let vorher = p.sessions
    func zustand(_ id: String, _ state: String) -> [AgentSession] {
        vorher.map { $0.id == id ? AgentSession(id: $0.id, kurz: $0.kurz, name: $0.name, cwd: $0.cwd, kind: $0.kind, state: state, startedAt: $0.startedAt) : $0 }
    }
    p.setzen(zustand("a2", "blocked"))
    pruef(zahlen(reiter(p, nil, "Sprint 12")) == "zu 2/0" && reiter(p, web, "Sprint 12")?.auf == false, "Klappzustand bleibt bei neuen Daten \(zahlen(reiter(p, nil, "Sprint 12")))")
    p.setzen(vorher)

    // MARK: Tastatur und Mehrfachauswahl oben (Sprint 12 zu)
    var geoeffnet: [String] = []
    p.sessionOeffnen = { geoeffnet.append($0.id) }
    p.ansicht = .aktiv
    p.offen = nil
    pruef(ids(p.sichtbareFolge()) == ["a1", "a7", "a8", "b1", "b3", "s1"], "oben: Folge ohne Zugeklapptes \(ids(p.sichtbareFolge()))")
    p.markiert = nil
    var besucht: [String] = []
    for _ in 0..<8 { _ = p.taste(125); besucht.append(p.markiert ?? "-") }
    pruef(besucht == ["a1", "a7", "a8", "b1", "b3", "s1", "s1", "s1"], "Pfeil runter überspringt den zugeklappten Ordner \(besucht)")
    pruef(p.amEnde(runter: true), "am Ende")
    _ = p.taste(126); _ = p.taste(126); _ = p.taste(126); _ = p.taste(126)
    pruef(p.markiert == "a7", "Pfeil hoch \(p.markiert ?? "-")")
    _ = p.taste(126)
    pruef(p.markiert == "a1", "Pfeil hoch springt über den zugeklappten Ordner \(p.markiert ?? "-")")
    pruef(p.taste(36) && geoeffnet == ["a1"], "Enter öffnet die markierte Session \(geoeffnet)")
    p.markiert = "a2"   // steht im zugeklappten Ordner (z. B. Rückkehr aus der Session)
    pruef(!p.taste(36) && geoeffnet == ["a1"], "Enter öffnet keine verdeckte Session")
    _ = p.taste(125)
    pruef(p.markiert == "a1", "verdeckte Markierung: Pfeil runter beginnt oben \(p.markiert ?? "-")")
    p.auswaehlen("a1", bereich: false)
    p.auswaehlen("b1", bereich: true)
    pruef(p.auswahl == ["a1", "a7", "a8", "b1"], "Shift-Klick über die sichtbare Folge \(p.auswahl)")
    p.auswahl = []

    // MARK: Tastatur und Mehrfachauswahl im Projekt (Sprint 12 zu)
    p.offen = web
    p.imProjekt = .aktiv
    pruef(ids(p.sichtbareFolge()) == ["a1", "a7", "a8"], "im Projekt: Folge ohne Zugeklapptes \(ids(p.sichtbareFolge()))")
    p.markiert = "a1"
    _ = p.taste(125)
    pruef(p.markiert == "a7", "im Projekt: Pfeil runter überspringt den zugeklappten Ordner \(p.markiert ?? "-")")
    p.aktivKlappen(sprintProjekt)
    pruef(ids(p.sichtbareFolge()) == ["a1", "a6", "a2", "a7", "a8"], "im Projekt aufgeklappt: wartende zuerst \(ids(p.sichtbareFolge()))")
    _ = p.taste(126)
    pruef(p.markiert == "a2", "aufgeklappt: Pfeil hoch in den Ordner \(p.markiert ?? "-")")
    p.auswaehlen("a6", bereich: false)
    p.auswaehlen("a8", bereich: true)
    pruef(p.auswahl == ["a6", "a2", "a7", "a8"], "im Projekt: Shift-Klick über die Folge \(p.auswahl)")
    p.auswahl = []
    p.imProjekt = .alle

    // MARK: Leer, verdeckte Projekte
    let leer = Projekte(reihenfolge: [web])
    leer.setzen([sess("x1", "_ - Fertig", web, "done", 1)])
    leer.ansicht = .aktiv
    pruef(leer.aktivBaum().isEmpty && leer.aktivBaum(in: web).isEmpty && leer.sichtbareFolge().isEmpty, "ohne aktive Session leer")
    pruef(!leer.taste(125), "Pfeiltaste ohne Sessions tut nichts")
    let versteckt = daten(ohneKarte: true)
    versteckt.ausblenden("s1")
    pruef(!baum(versteckt).contains("0 skripte"), "Projekt ohne sichtbare Session fehlt oben \(baum(versteckt))")

    // MARK: Bilder
    // Oben: zwei Projekte, Ordner mit zwei Sessions, lose Sessions, die zuletzt offene ist markiert.
    let bild = daten()
    bild.ansicht = .aktiv
    bild.markiert = "a2"
    png(UebersichtAnsicht(bild), 1100, 640, "aktiv")
    // Im Projekt: lose Session, zwei Ordner, einer zugeklappt.
    bild.offen = web
    bild.imProjekt = .aktiv
    bild.markiert = "a6"
    bild.aktivKlappen(bild.aktivBaum(in: web).first { $0.titel == "Barrierefreiheit" }!.id)
    png(UebersichtAnsicht(bild), 1100, 320, "projekt-aktiv")
    print("Selbsttest Aktiv \(geprueft)/\(geprueft) grün")
}
