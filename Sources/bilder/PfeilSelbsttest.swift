import AppKit
import SwiftUI
import Kern

// Pfeiltasten wie Wischen und Scrollen (Pfeiltasten.swift): welche Taste in welcher Lage was auslöst, die Wege durch Projektliste
// (Kartenraster in alle Richtungen, Enter öffnet), Projekt, Reiter Aktiv (mit zugeklapptem Ordner) und Resume, die Grenzen beim Schreiben, das Eingabefeld der Session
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
    let raster = P.Lage(projektRaster: true)
    pruef(P.weg(P.links, raster) == .raster(.links) && P.weg(P.rechts, raster) == .raster(.rechts)
          && P.weg(P.hoch, raster) == .raster(.hoch) && P.weg(P.runter, raster) == .raster(.runter), "Projektliste: Pfeiltasten wandern im Raster")
    pruef([36, 76, 53, 0].allSatisfy { P.weg($0, raster) == .weiter }, "Projektliste: Enter, Esc und Buchstaben gehen weiter")
    for lage in [P.Lage(schreibt: true, projektRaster: true), P.Lage(menueOffen: true, projektRaster: true), P.Lage(zusatz: true, projektRaster: true)] {
        pruef(pfeile.allSatisfy { P.weg($0, lage) == .weiter }, "Projektliste beim Schreiben, mit Menü oder Zusatztaste: Pfeiltasten gehen weiter")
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
    // Wie der Tastenwächter im Fenster: Weg bestimmen (in der Projektliste ganz oben das Kartenraster), dann dieselben Funktionen
    // wie Wischen, Scrollen und Raster. Enter wie im Fenster über Projekte.taste.
    @discardableResult
    func druecke(_ code: UInt16, _ lage: P.Lage = P.Lage()) -> Bool {
        var l = lage
        l.projektRaster = p.offen == nil && p.ansicht == .projekte
        switch P.weg(code, l) {
        case .wisch(let r): return p.seitwaerts(rechts: r, vorgabe: nil, wieder: wieder)
        case .scroll(let r): return p.scrollSchritt(runter: r)
        case .raster(let r): return p.rasterSchritt(r)
        case .weiter: return false
        }
    }
    func enter() -> Bool { p.taste(36) }
    func ids(_ l: [AgentSession]) -> [String] { l.map(\.id) }

    // MARK: Projektliste (eine Spalte, vier Spalten im Abschnitt Kartenraster)
    p.ansicht = .projekte
    p.offen = nil
    p.kartenSpalten = 1
    pruef(!enter() && p.offen == nil, "Projektliste ohne Markierung: Enter öffnet nichts")
    druecke(P.runter)
    pruef(p.markiertProjekt == web, "Projektliste: Pfeil runter markiert die erste Karte \(p.markiertProjekt ?? "-")")
    druecke(P.runter); druecke(P.runter); druecke(P.runter)
    pruef(p.markiertProjekt == daten, "Projektliste: Pfeil runter bleibt auf der letzten Karte")
    druecke(P.hoch)
    pruef(p.markiertProjekt == mobil, "Projektliste: Pfeil hoch")
    pruef(druecke(P.links) && p.markiertProjekt == web && p.offen == nil, "Projektliste: Pfeil links markiert die Karte davor")
    pruef(druecke(P.rechts) && p.markiertProjekt == mobil && p.offen == nil, "Projektliste: Pfeil rechts markiert die nächste Karte, öffnet nicht")
    pruef(p.markiert == nil, "Projektliste: keine Session markiert")
    pruef(enter() && p.offen == mobil && p.imProjekt == .alle, "Projektliste: Enter öffnet die markierte Karte")

    // MARK: Projekt
    pruef(!druecke(P.rechts) && geoeffnet.isEmpty, "Projekt ohne Markierung: Pfeil rechts tut nichts")
    pruef(druecke(P.links) && p.offen == nil && p.markiertProjekt == mobil, "Projekt: Pfeil links zurück zur Projektliste, Karte bleibt markiert")
    druecke(P.hoch)
    pruef(enter() && p.offen == web, "Projektliste: Pfeil hoch und Enter in das Projekt darüber")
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
    pruef(enter() && p.offen == web, "Projektliste: Enter wieder in dasselbe Projekt")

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

    // MARK: Kartenraster: 6 Karten in 4 Spalten
    //   0 1 2 3
    //   4 5
    let k = (1...6).map { "\(basis)/projekt-\($0)" }
    let r = Projekte(reihenfolge: k)
    r.ansicht = .projekte
    r.kartenSpalten = 4
    @discardableResult
    func rd(_ code: UInt16) -> Bool {
        switch P.weg(code, P.Lage(projektRaster: r.offen == nil && r.ansicht == .projekte)) {
        case .raster(let x): return r.rasterSchritt(x)
        case .wisch(let x): return r.seitwaerts(rechts: x, vorgabe: nil) { false }
        case .scroll(let x): return r.scrollSchritt(runter: x)
        case .weiter: return false
        }
    }
    func karte() -> Int? { r.markiertProjekt.flatMap { k.firstIndex(of: $0) } }
    pruef(rd(P.runter) && karte() == 0, "Raster ohne Markierung: Pfeil runter markiert die erste Karte")
    r.markiertProjekt = nil
    pruef(rd(P.rechts) && karte() == 0, "Raster ohne Markierung: Pfeil rechts markiert die erste Karte")
    r.markiertProjekt = nil
    pruef(rd(P.links) && karte() == 5, "Raster ohne Markierung: Pfeil links markiert die letzte Karte")
    let wege: [(von: Int, taste: UInt16, nach: Int, was: String)] = [
        (0, P.rechts, 1, "Pfeil rechts zur Nachbarkarte"),
        (3, P.rechts, 4, "Pfeil rechts am Zeilenende in die nächste Zeile"),
        (5, P.rechts, 5, "Pfeil rechts auf der letzten Karte: nichts"),
        (2, P.links, 1, "Pfeil links zur Nachbarkarte"),
        (4, P.links, 3, "Pfeil links am Zeilenanfang in die Zeile davor"),
        (0, P.links, 0, "Pfeil links auf der ersten Karte: nichts"),
        (0, P.runter, 4, "Pfeil runter in derselben Spalte"),
        (1, P.runter, 5, "Pfeil runter in derselben Spalte, zweite Spalte"),
        (2, P.runter, 5, "Pfeil runter ohne Karte darunter: letzte Karte der unvollständigen Zeile"),
        (3, P.runter, 5, "Pfeil runter aus der letzten Spalte: letzte Karte"),
        (4, P.runter, 4, "Pfeil runter in der letzten Zeile: nichts"),
        (5, P.hoch, 1, "Pfeil hoch in derselben Spalte"),
        (4, P.hoch, 0, "Pfeil hoch in derselben Spalte, erste Spalte"),
        (2, P.hoch, 2, "Pfeil hoch in der ersten Zeile: nichts"),
    ]
    for w in wege {
        r.markiertProjekt = k[w.von]
        pruef(rd(w.taste) && karte() == w.nach && r.offen == nil, "Raster 4 Spalten: \(w.was) (\(w.von) -> \(karte() ?? -1))")
    }
    r.markiertProjekt = k[2]
    pruef(rd(P.rechts) && karte() == 3 && r.offen == nil, "Raster: Pfeil rechts öffnet nicht mehr")
    pruef(r.taste(36) && r.offen == k[3], "Raster: Enter öffnet die markierte Karte")
    pruef(rd(P.links) && r.offen == nil && karte() == 3, "Im Projekt: Pfeil links zurück zur Projektliste, Karte bleibt markiert")
    pruef(r.taste(76) && r.offen == k[3], "Raster: Enter auf dem Ziffernblock öffnet ebenso")
    r.offen = nil
    r.markiertProjekt = k[1]
    pruef(r.seitwaerts(rechts: true, vorgabe: nil) { false } && r.offen == k[1], "Raster: Wischen rechts öffnet weiter die markierte Karte")
    r.offen = nil
    r.markiertProjekt = k[3]
    pruef(r.scrollSchritt(runter: true) && karte() == 4, "Raster: Scrollen wandert weiter Karte für Karte")
    r.markiertProjekt = nil
    pruef(!r.taste(36) && r.offen == nil, "Raster ohne Markierung: Enter öffnet nichts")
    pruef(P.rasterZiel(5, anzahl: 8, spalten: 4, .runter) == nil && P.rasterZiel(1, anzahl: 8, spalten: 4, .runter) == 5,
          "Volles Raster: Pfeil runter in der letzten Zeile nichts, sonst in derselben Spalte")
    pruef(P.rasterZiel(0, anzahl: 3, spalten: 0, .runter) == 1 && P.rasterZiel(nil, anzahl: 0, spalten: 4, .runter) == nil,
          "Raster: mindestens eine Spalte, leere Liste ohne Ziel")

    // MARK: Spalten wie das LazyVGrid der Karten
    // Ein Raster mit denselben GridItems bei verschiedenen Breiten: so viele Spalten, wie es verschiedene Kartenanfänge gibt.
    final class Anfaenge { var x: Set<Int> = [] }
    let probeFenster = NSWindow(contentRect: NSRect(x: -20000, y: -20000, width: 1500, height: 400), styleMask: [.borderless], backing: .buffered, defer: false)
    probeFenster.isReleasedWhenClosed = false
    for breite in [300, 495, 497, 751, 753, 1052, 1100, 1400] as [CGFloat] {
        let a = Anfaenge()
        let raster = LazyVGrid(columns: [GridItem(.adaptive(minimum: Projekte.kartenMin, maximum: Projekte.kartenMax), spacing: Projekte.kartenAbstand)],
                               alignment: .leading, spacing: 16) {
            ForEach(0..<12, id: \.self) { _ in
                Color.clear.frame(height: 8).background(GeometryReader { g in
                    Color.clear.onAppear { a.x.insert(Int(g.frame(in: .named("probe")).minX.rounded())) }
                })
            }
        }
        .frame(width: breite).coordinateSpace(name: "probe").frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        let h = NSHostingView(rootView: raster)
        h.frame = NSRect(x: 0, y: 0, width: 1500, height: 400)
        probeFenster.contentView = h
        h.layoutSubtreeIfNeeded()
        RunLoop.main.run(until: Date().addingTimeInterval(0.1))
        pruef(a.x.count == Projekte.spalten(breite: breite), "LazyVGrid bei \(Int(breite)) Punkt: \(a.x.count) Spalten, gerechnet \(Projekte.spalten(breite: breite))")
    }
    // Die Projektliste misst ihre Rasterbreite selbst (Fenster 1100 breit, je 24 Punkt Rand: 4 Spalten; 600 breit: 2 Spalten).
    for (breite, spalten) in [(1100, 4), (600, 2)] as [(CGFloat, Int)] {
        r.kartenSpalten = 1
        let h = NSHostingView(rootView: UebersichtAnsicht(r).frame(width: breite, height: 400))
        h.frame = NSRect(x: 0, y: 0, width: breite, height: 400)
        probeFenster.contentView = h
        h.layoutSubtreeIfNeeded()
        RunLoop.main.run(until: Date().addingTimeInterval(0.15))
        pruef(r.kartenSpalten == spalten, "Projektliste \(Int(breite)) Punkt breit: \(r.kartenSpalten) Spalten gemessen, erwartet \(spalten)")
    }
    probeFenster.contentView = nil
    probeFenster.close()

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
