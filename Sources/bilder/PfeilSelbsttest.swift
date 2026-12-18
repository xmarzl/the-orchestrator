import AppKit
import SwiftUI
import Kern

// Pfeiltasten wie Wischen und Scrollen (Pfeiltasten.swift): welche Taste in welcher Lage was auslöst, die Wege durch Projektliste,
// Projekt, Reiter Aktiv (mit zugeklapptem Ordner) und Resume, die Grenzen beim Schreiben, das Eingabefeld der Session
// (Pfeil links im leeren Feld zurück, Pfeil hoch frühere Eingaben, sonst bewegt die Taste den Cursor) und Wischen über Listen und Feld
// (kein Scrollen im Hintergrund). Nur erfundene Projekte und Sessions, kein Fenster sichtbar.
@MainActor
func pfeilSelbsttest() {
    var geprueft = 0
    func pruef(_ ok: Bool, _ was: String) {
        if !ok { fputs("Pfeiltasten: \(was)\n", stderr) }   // im Release-Build zeigt precondition keinen Text
        precondition(ok, "Pfeiltasten: " + was)
        geprueft += 1
    }
    typealias P = Pfeiltasten
    let pfeile = [P.links, P.rechts, P.runter, P.hoch]

    // MARK: Taste × Lage
    let frei = P.Lage()
    pruef(P.weg(P.links, frei) == .wisch(rechts: false) && P.weg(P.rechts, frei) == .wisch(rechts: true), "links und rechts wie Wischen")
    pruef(P.weg(P.runter, frei) == .scroll(runter: true) && P.weg(P.hoch, frei) == .scroll(runter: false), "hoch und runter wie Scrollen")
    pruef([36, 76, 53, 0, 49].allSatisfy { P.weg($0, frei) == .weiter }, "Enter, Esc, Buchstaben und Leertaste bleiben beim alten Weg")
    for (lage, was) in [(P.Lage(inSession: true), "Session: Eingabefeld und Claude"), (P.Lage(schreibt: true), "Textfeld, Suche, Benennen"),
                        (P.Lage(menueOffen: true), "offenes Menü"), (P.Lage(zusatz: true), "mit Cmd, Option, Ctrl oder Shift"),
                        (P.Lage(inSession: true, schreibt: true), "Session beim Schreiben")] {
        pruef(pfeile.allSatisfy { P.weg($0, lage) == .weiter }, "\(was): Pfeiltasten gehen weiter")
    }
    let pfeilFlags: NSEvent.ModifierFlags = [.numericPad, .function]
    pruef(!P.zusatz(pfeilFlags) && !P.zusatz([.capsLock]), "Pfeil ohne Zusatztaste")
    pruef([NSEvent.ModifierFlags.command, .option, .control, .shift].allSatisfy { P.zusatz(pfeilFlags.union($0)) }, "Cmd, Option, Ctrl und Shift zählen als Zusatz")

    // MARK: Erfundene Projekte
    let basis = "/Users/demo/Projekte"
    let web = "\(basis)/website-relaunch", mobil = "\(basis)/mobile-app", daten = "\(basis)/data-pipeline"
    func sess(_ id: String, _ name: String, _ pfad: String, _ state: String, _ zeit: Double, kind: String = "background") -> AgentSession {
        AgentSession(id: id, kurz: id + "000000", name: Projekte.name(pfad) + " - " + name, cwd: pfad, kind: kind, state: state, startedAt: zeit)
    }
    let p = Projekte(reihenfolge: [web, mobil, daten])
    for (pfad, name) in [(web, "Sprint 12"), (mobil, "Release 2.4")] {
        p.gruppeAnlegen(pfad)
        p.gruppeAendern(p.gruppen[pfad]![0].id, pfad: pfad) { $0.name = name }
    }
    p.benennt = nil
    p.setzen([
        sess("a1", "_ - Login-Seite überarbeiten", web, "blocked", 1796727412),
        sess("a2", "Sprint 12 - API-Tests reparieren", web, "working", 1796735584),
        sess("a6", "Sprint 12 - Suchindex aufbauen", web, "blocked", 1796720000),
        sess("a3", "_ - Release-Notes schreiben", web, "done", 1796700000),
        sess("b1", "_ - Push-Benachrichtigungen", mobil, "working", 1796730000),
        sess("b3", "Release 2.4 - Login per Face-ID", mobil, "blocked", 1796736000),
    ])
    p.verlaufAlle[web] = [sess("r1", "_ - Cookie-Banner prüfen", web, "", 1796400000, kind: "beendet"),
                          sess("r2", "_ - Sitemap erzeugen", web, "", 1796100000, kind: "beendet")]
    var geoeffnet: [String] = []
    p.sessionOeffnen = { geoeffnet.append($0.id) }
    // Stellvertreter für Fenster.sessionWieder (ohne offene Terminals): im Projekt nur eine Markierung aus der sichtbaren Folge,
    // oben im Reiter Aktiv die markierte Session.
    func wieder() -> Bool {
        guard let m = p.markiert else { return false }
        let ziel = p.offen != nil ? p.sichtbareFolge().first { $0.id == m } : p.sessions.first { $0.id == m }
        guard let s = ziel else { return false }
        p.sessionOeffnen?(s)
        return true
    }
    // Wie der Tastenwächter im Fenster: Weg bestimmen, dann dieselben Funktionen wie Wischen und Scrollen.
    @discardableResult
    func druecke(_ code: UInt16, _ lage: P.Lage = P.Lage()) -> Bool {
        switch P.weg(code, lage) {
        case .wisch(let r): return p.seitwaerts(rechts: r, vorgabe: nil, wieder: wieder)
        case .scroll(let r): return p.scrollSchritt(runter: r)
        case .weiter: return false
        }
    }
    func ids(_ l: [AgentSession]) -> [String] { l.map(\.id) }

    // MARK: Projektliste
    p.ansicht = .projekte
    p.offen = nil
    pruef(!druecke(P.links) && p.offen == nil, "Projektliste: Pfeil links tut nichts")
    druecke(P.runter)
    pruef(p.markiertProjekt == web, "Projektliste: Pfeil runter markiert die erste Karte \(p.markiertProjekt ?? "-")")
    druecke(P.runter); druecke(P.runter); druecke(P.runter)
    pruef(p.markiertProjekt == daten, "Projektliste: Pfeil runter bleibt auf der letzten Karte")
    druecke(P.hoch)
    pruef(p.markiertProjekt == mobil, "Projektliste: Pfeil hoch")
    pruef(p.markiert == nil, "Projektliste: keine Session markiert")
    pruef(druecke(P.rechts) && p.offen == mobil && p.imProjekt == .alle, "Projektliste: Pfeil rechts öffnet die markierte Karte")

    // MARK: Projekt
    pruef(!druecke(P.rechts) && geoeffnet.isEmpty, "Projekt ohne Markierung: Pfeil rechts tut nichts")
    pruef(druecke(P.links) && p.offen == nil && p.markiertProjekt == mobil, "Projekt: Pfeil links zurück zur Projektliste, Karte bleibt markiert")
    druecke(P.hoch)
    pruef(druecke(P.rechts) && p.offen == web, "Projektliste: Pfeil hoch und rechts in das Projekt darüber")
    let folge = ids(p.sichtbareFolge())
    pruef(folge.count >= 3, "Projekt: Sessions sichtbar \(folge)")
    druecke(P.runter)
    pruef(p.markiert == folge[0], "Projekt: Pfeil runter markiert die erste Session")
    druecke(P.runter)
    pruef(p.markiert == folge[1], "Projekt: Pfeil runter")
    druecke(P.hoch)
    pruef(p.markiert == folge[0], "Projekt: Pfeil hoch")
    pruef(druecke(P.rechts) && geoeffnet == [folge[0]] && p.offen == web, "Projekt: Pfeil rechts öffnet die markierte Session")
    geoeffnet = []
    // Rückkehr aus der Session: zurProjekt markiert sie im Projekt. Pfeil rechts geht wieder hinein, Pfeil links zur Projektliste.
    p.markiert = folge[1]
    pruef(druecke(P.rechts) && geoeffnet == [folge[1]], "Rückkehr: Pfeil rechts zurück in die Session")
    geoeffnet = []
    pruef(druecke(P.links) && p.offen == nil && p.markiertProjekt == web, "Rückkehr: Pfeil links zur Projektliste")
    pruef(druecke(P.rechts) && p.offen == web, "Projektliste: Pfeil rechts wieder in dasselbe Projekt")

    // MARK: Beim Schreiben ändert keine Pfeiltaste etwas
    let stand = (p.offen, p.markiert, p.markiertProjekt)
    for code in pfeile {
        for lage in [P.Lage(schreibt: true), P.Lage(menueOffen: true), P.Lage(zusatz: true), P.Lage(inSession: true)] { druecke(code, lage) }
    }
    pruef(p.offen == stand.0 && p.markiert == stand.1 && p.markiertProjekt == stand.2 && geoeffnet.isEmpty, "Schreiben, Menü, Zusatztaste, Session: nichts bewegt sich")

    // MARK: Reiter Aktiv im Projekt, Ordner zugeklappt
    p.imProjekt = .aktiv
    let sprint = p.aktivBaum(in: web).first { $0.session == nil && $0.titel == "Sprint 12" }!.id
    p.aktivKlappen(sprint)
    pruef(ids(p.sichtbareFolge()) == ["a1"], "Projekt Aktiv: zugeklappter Ordner verdeckt seine Sessions \(ids(p.sichtbareFolge()))")
    p.markiert = nil
    druecke(P.runter); druecke(P.runter)
    pruef(p.markiert == "a1", "Projekt Aktiv: Pfeil runter überspringt den zugeklappten Ordner")
    p.aktivKlappen(sprint)
    druecke(P.runter)
    pruef(p.markiert == ids(p.sichtbareFolge())[1], "Projekt Aktiv: aufgeklappt geht Pfeil runter in den Ordner")
    pruef(druecke(P.rechts) && geoeffnet == [p.markiert!], "Projekt Aktiv: Pfeil rechts öffnet")
    geoeffnet = []
    pruef(druecke(P.links) && p.offen == nil && p.markiertProjekt == web, "Projekt Aktiv: Pfeil links zur Projektliste")

    // MARK: Reiter Aktiv oben, Ordner zugeklappt
    p.ansicht = .aktiv
    p.offen = nil
    let sprintOben = p.aktivBaum().first { $0.session == nil && $0.titel == "Sprint 12" }!.id
    p.aktivKlappen(sprintOben)
    pruef(ids(p.sichtbareFolge()) == ["a1", "b1", "b3"], "Aktiv oben: Folge ohne Zugeklapptes \(ids(p.sichtbareFolge()))")
    p.markiert = nil
    var besucht: [String] = []
    for _ in 0..<4 { druecke(P.runter); besucht.append(p.markiert ?? "-") }
    pruef(besucht == ["a1", "b1", "b3", "b3"], "Aktiv oben: Pfeil runter überspringt den Ordner \(besucht)")
    druecke(P.hoch); druecke(P.hoch)
    pruef(p.markiert == "a1", "Aktiv oben: Pfeil hoch")
    pruef(!druecke(P.links) && p.ansicht == .aktiv && p.offen == nil, "Aktiv oben: Pfeil links tut nichts")
    pruef(druecke(P.rechts) && geoeffnet == ["a1"], "Aktiv oben: Pfeil rechts öffnet die markierte Session")
    geoeffnet = []
    p.aktivKlappen(sprintOben)

    // MARK: Resume
    p.ansicht = .projekte
    p.offen = web
    p.imProjekt = .resume
    pruef(ids(p.sichtbareFolge()) == ["r1", "r2"], "Resume: Einträge \(ids(p.sichtbareFolge()))")
    p.markiert = nil
    druecke(P.runter); druecke(P.runter); druecke(P.runter)
    pruef(p.markiert == "r2", "Resume: Pfeil runter bis zum letzten Eintrag")
    druecke(P.hoch)
    pruef(p.markiert == "r1", "Resume: Pfeil hoch")
    pruef(druecke(P.rechts) && geoeffnet == ["r1"], "Resume: Pfeil rechts setzt den markierten Eintrag fort")
    geoeffnet = []
    pruef(druecke(P.links) && p.offen == nil && p.markiertProjekt == web, "Resume: Pfeil links zur Projektliste")
    p.imProjekt = .alle

    // MARK: Eingabefeld der Session
    // Eigene Verlaufsdatei: Pfeil hoch holt sonst echte Prompts.
    let verlauf = NSTemporaryDirectory() + "orchestrator-pfeiltest-verlauf-\(getpid()).json"
    try? JSONEncoder().encode(["erste frühere Eingabe", "zweite frühere Eingabe"]).write(to: URL(fileURLWithPath: verlauf))
    EingabeZustand.verlaufDatei = verlauf
    defer {
        EingabeZustand.verlaufDatei = nil
        try? FileManager.default.removeItem(atPath: verlauf)
    }
    let z = EingabeZustand()
    var zurueck = 0
    z.zurueck = { zurueck += 1 }
    let fenster = NSWindow(contentRect: NSRect(x: -20000, y: -20000, width: 700, height: 200), styleMask: [.borderless], backing: .buffered, defer: false)
    fenster.isReleasedWhenClosed = false
    let host = NSHostingView(rootView: EingabeAnsicht(z).frame(width: 700, height: 120))
    host.frame = NSRect(x: 0, y: 0, width: 700, height: 200)
    fenster.contentView = host
    host.layoutSubtreeIfNeeded()
    RunLoop.main.run(until: Date().addingTimeInterval(0.1))
    func suchen(_ v: NSView) -> EingabeText? { (v as? EingabeText) ?? v.subviews.lazy.compactMap(suchen).first }
    guard let feld = suchen(host) else { return pruef(false, "Eingabefeld nicht gefunden") }
    func cursor() -> Int { feld.selectedRange().location }

    z.setzen("")
    feld.doCommand(by: #selector(NSResponder.moveLeft(_:)))
    pruef(zurueck == 1, "Session, leeres Feld: Pfeil links führt zurück")
    z.setzen("\u{200B}")
    feld.doCommand(by: #selector(NSResponder.moveLeft(_:)))
    pruef(zurueck == 2 && z.text.isEmpty, "Session, nur unsichtbare Zeichen: Pfeil links führt zurück")
    z.setzen("Entwurf")
    feld.doCommand(by: #selector(NSResponder.moveLeft(_:)))
    pruef(zurueck == 2 && cursor() == 6 && z.text == "Entwurf", "Session, Feld mit Text: Pfeil links bewegt den Cursor \(cursor())")
    feld.doCommand(by: #selector(NSResponder.moveRight(_:)))
    pruef(zurueck == 2 && cursor() == 7, "Session, Feld mit Text: Pfeil rechts bewegt den Cursor")
    z.setzen("erste Zeile\nzweite Zeile")
    feld.doCommand(by: #selector(NSResponder.moveUp(_:)))
    pruef(z.text == "erste Zeile\nzweite Zeile" && cursor() < 12, "Session, zweite Zeile: Pfeil hoch bewegt den Cursor \(cursor())")
    z.setzen("")
    feld.doCommand(by: #selector(NSResponder.moveUp(_:)))
    pruef(z.text == "zweite frühere Eingabe", "Session, leeres Feld: Pfeil hoch holt die letzte Eingabe [\(z.text)]")
    feld.doCommand(by: #selector(NSResponder.moveUp(_:)))
    pruef(z.text == "erste frühere Eingabe", "Session: Pfeil hoch holt die Eingabe davor [\(z.text)]")
    feld.doCommand(by: #selector(NSResponder.moveDown(_:)))
    feld.doCommand(by: #selector(NSResponder.moveDown(_:)))
    pruef(z.text.isEmpty && zurueck == 2, "Session: Pfeil runter zurück zum leeren Feld, kein Zurück")

    // MARK: Wischen über Chat, Log, Befehle und Eingabefeld
    // Responsive Scrolling verfolgt die Geste in einer eigenen Schleife, der Wisch-Wächter des Fensters sähe nur den Anfang.
    pruef(!ListenText.isCompatibleWithResponsiveScrolling && !EingabeText.isCompatibleWithResponsiveScrolling, "Liste und Eingabefeld ohne Responsive Scrolling")
    let schluessel = "_isConcurrentScrollingCompatible"
    // Die Abfrage gilt für ein NSScrollView in einem Fenster.
    func imFenster(_ v: NSScrollView) -> NSScrollView {
        let w = NSWindow(contentRect: NSRect(x: -20000, y: -20000, width: 400, height: 300), styleMask: [.borderless], backing: .buffered, defer: true)
        w.isReleasedWhenClosed = false
        w.contentView = v
        return v
    }
    let gegen = NSScrollView()
    gegen.documentView = NSTextView(frame: NSRect(x: 0, y: 0, width: 400, height: 300))
    if imFenster(gegen).responds(to: Selector((schluessel))) {
        let liste = imFenster(ListenFlaeche(hintergrund: .white))
        pruef(gegen.value(forKey: schluessel) as? Bool == true, "Gegenprobe: NSScrollView mit NSTextView scrollt im Hintergrund")
        pruef(liste.value(forKey: schluessel) as? Bool == false, "Chat, Log, Befehle: kein Scrollen im Hintergrund")
        pruef(feld.enclosingScrollView?.value(forKey: schluessel) as? Bool == false, "Eingabefeld: kein Scrollen im Hintergrund")
    }

    fenster.close()
    print("Selbsttest Pfeiltasten \(geprueft)/\(geprueft) grün")
}
