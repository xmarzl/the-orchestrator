import AppKit
import SwiftUI
import Kern

// Zeile „Nach Updates suchen“: Ergebnis-Texte, Uhrzeit, Ablauf der Suche mit erfundener Abfrage (kein Netz), Zeilenzahl der Gruppe.
// UPDATE_BILD=<ordner> zeichnet das Einstellungsmenü in den Zuständen aktuell, verfügbar und Keine Verbindung als PNG dorthin.
@MainActor
func updateSelbsttest() {
    var geprueft = 0
    func pruef(_ ok: Bool, _ was: String) {
        if !ok { fputs("Update: \(was)\n", stderr) }   // im Release-Build zeigt precondition keinen Text
        precondition(ok, "Update: " + was)
        geprueft += 1
    }

    // MARK: Texte
    pruef(UpdatePruefung.text(.offen, installiert: "0.21.2") == nil, "vor der ersten Suche kein Ergebnis")
    pruef(UpdatePruefung.text(.sucht, installiert: "0.21.2") == "Suche …", "Suche läuft")
    pruef(UpdatePruefung.text(.aktuell, installiert: "0.21.2") == "0.21.2 ist aktuell", "aktuell")
    pruef(UpdatePruefung.text(.verfuegbar("0.22.0"), installiert: "0.21.2") == "0.22.0 verfügbar", "neuer")
    pruef(UpdatePruefung.text(.keineVerbindung, installiert: "0.21.2") == "Keine Verbindung", "Fehler")

    // MARK: Uhrzeit der letzten Suche
    var kal = Calendar(identifier: .gregorian)
    kal.timeZone = TimeZone(identifier: "Europe/Berlin")!
    let jetzt = kal.date(from: DateComponents(year: 2026, month: 12, day: 18, hour: 15, minute: 30))!
    let heute = kal.date(from: DateComponents(year: 2026, month: 12, day: 18, hour: 9, minute: 5))!
    let gestern = kal.date(from: DateComponents(year: 2026, month: 12, day: 17, hour: 23, minute: 59))!
    pruef(UpdatePruefung.uhrzeit(heute, jetzt: jetzt, kalender: kal) == "09:05", "heute nur Uhrzeit: \(UpdatePruefung.uhrzeit(heute, jetzt: jetzt, kalender: kal))")
    pruef(UpdatePruefung.uhrzeit(gestern, jetzt: jetzt, kalender: kal) == "17.12. 23:59", "anderer Tag mit Datum: \(UpdatePruefung.uhrzeit(gestern, jetzt: jetzt, kalender: kal))")

    // MARK: Ablauf mit erfundener Abfrage, ohne Netz
    final class Zaehler: @unchecked Sendable { var n = 0 }
    func warten(_ u: UpdatePruefung) {
        let ende = Date().addingTimeInterval(3)
        while u.stand == .sucht && Date() < ende { RunLoop.main.run(until: Date().addingTimeInterval(0.02)) }
    }
    func suche(_ u: UpdatePruefung, antwort: String?, zaehler: Zaehler = Zaehler()) {
        u.abfrage = { _ in
            zaehler.n += 1
            try? await Task.sleep(nanoseconds: 100_000_000)
            return antwort
        }
        u.pruefen()
    }

    let a = UpdatePruefung(installiert: "0.21.2")
    pruef(a.stand == .offen && a.zuletzt == nil, "Start: nicht gesucht, keine Zeit")
    let z = Zaehler()
    suche(a, antwort: "0.21.2", zaehler: z)
    pruef(a.stand == .sucht && UpdatePruefung.text(a.stand, installiert: a.installiert) == "Suche …", "Klick zeigt sofort Suche …")
    a.pruefen()   // zweiter Klick während der Suche: keine zweite Anfrage
    warten(a)
    pruef(a.stand == .aktuell && a.neu == nil && a.zuletzt != nil, "gleiche Version: aktuell, mit Zeit")
    pruef(UpdatePruefung.text(a.stand, installiert: a.installiert) == "0.21.2 ist aktuell", "Text aktuell")
    pruef(z.n == 1, "Doppelklick fragt nur einmal (\(z.n))")

    let alt = UpdatePruefung(installiert: "0.21.3")
    suche(alt, antwort: "0.21.2")
    warten(alt)
    pruef(alt.stand == .aktuell && UpdatePruefung.text(alt.stand, installiert: alt.installiert) == "0.21.3 ist aktuell", "online älter: installierte ist aktuell")

    let n = UpdatePruefung(installiert: "0.21.2")
    suche(n, antwort: "0.22.0")
    warten(n)
    pruef(n.stand == .verfuegbar("0.22.0") && n.neu == "0.22.0", "neuere Version gefunden, auch für den Knopf unten")
    pruef(UpdatePruefung.text(n.stand, installiert: n.installiert) == "0.22.0 verfügbar", "Text verfügbar")

    let f = UpdatePruefung(installiert: "0.21.2")
    suche(f, antwort: nil)
    warten(f)
    pruef(f.stand == .keineVerbindung && f.zuletzt != nil && f.neu == nil, "Fehler: Keine Verbindung, mit Zeit")
    pruef(UpdatePruefung.text(f.stand, installiert: f.installiert) == "Keine Verbindung", "Text Fehler")

    // Fehler nach einem Fund: Der Knopf unten bleibt, die Zeile meldet den Fehler. Danach geht die Suche wieder.
    suche(n, antwort: nil)
    warten(n)
    pruef(n.stand == .keineVerbindung && n.neu == "0.22.0", "Fehler lässt gefundene Version stehen")
    suche(n, antwort: "0.21.2")
    warten(n)
    pruef(n.stand == .aktuell && n.neu == nil, "neue Suche nach Fehler geht wieder")

    // MARK: Einbau aus der App: Frage, Nein, Ja, Fehler, Nochmal. Erfundener Einbau, installiert nichts.
    let suite = "update-selbsttest-\(UUID().uuidString)"
    let ud = UserDefaults(suiteName: suite)!
    defer { ud.removePersistentDomain(forName: suite) }
    let e = UpdatePruefung(installiert: "0.22.0", defaults: ud)
    e.fragen()
    pruef(!e.hinweis && e.einbau == .ruht, "ohne neue Version kein Hinweis und keine Frage")
    suche(e, antwort: "0.23.0")
    warten(e)
    pruef(e.hinweis && e.einbau.titel == "Neues Update verfügbar", "neue Version: Hinweis")
    e.fragen()
    pruef(e.einbau == .fragt && e.einbau.titel == "Neues Update installieren?" && e.hinweis, "Klick fragt")
    e.ablehnen()
    pruef(e.einbau == .ruht && !e.hinweis && e.neu == "0.23.0", "Nein: Hinweis weg, die Versionsnummer bleibt")
    let spaeter = UpdatePruefung(installiert: "0.22.0", defaults: ud)
    suche(spaeter, antwort: "0.23.0")
    warten(spaeter)
    pruef(!spaeter.hinweis, "Nein gilt auch nach einem Neustart")
    spaeter.fragen()
    pruef(spaeter.einbau == .fragt && spaeter.hinweis, "Klick auf die Versionsnummer fragt trotzdem wieder")
    spaeter.ablehnen()
    suche(spaeter, antwort: "0.23.1")
    warten(spaeter)
    pruef(spaeter.hinweis, "die nächste Version meldet sich wieder")

    let laeufe = Zaehler()
    func einbau(_ grund: String?) {
        e.einrichten = { alt, melden in
            laeufe.n += 1
            try? await Task.sleep(nanoseconds: 50_000_000)
            melden("Update wird installiert … (\(alt))")
            try? await Task.sleep(nanoseconds: 150_000_000)
            return grund
        }
    }
    func bis(_ ok: () -> Bool) { let ende = Date().addingTimeInterval(3); while !ok() && Date() < ende { RunLoop.main.run(until: Date().addingTimeInterval(0.01)) } }
    einbau("Download fehlgeschlagen")
    e.fragen()
    e.installieren()
    pruef(e.einbau == .laeuft("Update wird geladen …") && e.hinweis, "Ja: läuft sofort")
    e.installieren()
    bis { e.einbau == .laeuft("Update wird installiert … (0.22.0)") }
    pruef(e.einbau == .laeuft("Update wird installiert … (0.22.0)"), "Schritt wird gemeldet")
    bis { e.einbau == .fehler("Download fehlgeschlagen") }
    pruef(e.einbau == .fehler("Download fehlgeschlagen") && e.hinweis && laeufe.n == 1, "Fehler mit Grund, Doppelklick startet nur einmal (\(laeufe.n))")
    einbau(nil)
    e.installieren()
    bis { e.einbau == .fertig }
    pruef(e.einbau == .fertig && e.einbau.titel == "Update installiert" && laeufe.n == 2, "Nochmal gelingt")
    e.installieren()
    e.fragen()
    pruef(e.einbau == .fertig && laeufe.n == 2, "fertig bleibt bis zum Neustart")

    // Umgebung der Skripte und Neustart-Helfer.
    let umg = UpdateEinrichter.umgebung(["PATH": "/usr/bin:/bin", "LEITSTAND_FENSTER": "x", "CLAUDECODE": "1", "LANG": "de"], heim: "/h", claude: "/h/.local/bin/claude")
    pruef(umg == ["PATH": "/h/.local/bin:/usr/bin:/bin:/usr/sbin:/sbin", "LANG": "de", "HOME": "/h", "GIT_TERMINAL_PROMPT": "0"], "claude im PATH, keine Reste einer Session: \(umg)")
    let marke = NSTemporaryDirectory() + "orchestrator neustart \(getpid())"
    let alter = Process()
    alter.executableURL = URL(fileURLWithPath: "/bin/sleep")
    alter.arguments = ["0.6"]
    try? alter.run()
    let helfer = Neustart.helfer(pid: alter.processIdentifier, app: marke, oeffnen: "/usr/bin/touch")
    try? helfer.run()
    usleep(250_000)
    pruef(!FileManager.default.fileExists(atPath: marke), "Neustart wartet auf das Ende der alten App")
    alter.waitUntilExit()
    helfer.waitUntilExit()
    pruef(FileManager.default.fileExists(atPath: marke), "danach wird geöffnet, auch mit Leerzeichen im Pfad")
    try? FileManager.default.removeItem(atPath: marke)

    // MARK: Zeilenzahl der Gruppe „The Orchestrator“
    pruef(AppEinstellungen.anzahl == 8, "8 Zeilen in der Gruppe (\(AppEinstellungen.anzahl))")

    if let ordner = ProcessInfo.processInfo.environment["UPDATE_BILD"] {
        try? FileManager.default.createDirectory(atPath: ordner, withIntermediateDirectories: true)
        func bild<V: View>(_ v: V, _ breite: CGFloat, _ hoehe: CGFloat, _ name: String, _ erscheinung: NSAppearance.Name = .aqua) {
            let h = NSHostingView(rootView: v.frame(width: breite, height: hoehe))
            h.frame = NSRect(x: 0, y: 0, width: breite, height: hoehe)
            h.appearance = NSAppearance(named: erscheinung)
            h.layoutSubtreeIfNeeded()
            guard let rep = h.bitmapImageRepForCachingDisplay(in: h.bounds) else { return }
            h.cacheDisplay(in: h.bounds, to: rep)
            let pfad = "\(ordner)/\(name).png"
            try? rep.representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: pfad))
            print(pfad)
        }
        // Einstellungsmenü, Gruppe „The Orchestrator“, mit einer erfundenen leeren settings.json und einer Suche um 14:03 heute.
        let tmp = NSTemporaryDirectory() + "orchestrator-update-\(getpid())"
        try? FileManager.default.createDirectory(atPath: tmp, withIntermediateDirectories: true)
        try? "{}\n".write(toFile: tmp + "/settings.json", atomically: true, encoding: .utf8)
        let ein = Einstellungen(datei: tmp + "/settings.json", globalDatei: tmp + "/fehlt.json")
        ein.laden()
        ein.gruppe = AppEinstellungen.gruppe
        ein.pfadAnzeige = "~/.claude/settings.json"
        let u = UpdatePruefung.geteilt
        let vorher = (u.installiert, u.neu, u.stand, u.zuletzt)
        let um = Calendar.current.date(bySettingHour: 14, minute: 3, second: 0, of: Date())!
        let zustaende: [(String?, UpdateStand, String)] = [
            (nil, .aktuell, "einstellungen-aktuell"),
            ("0.22.0", .verfuegbar("0.22.0"), "einstellungen-verfuegbar"),
            (nil, .keineVerbindung, "einstellungen-keine-verbindung"),
            (nil, .sucht, "einstellungen-suche"),
        ]
        for (neu, stand, name) in zustaende {
            u.vorfuehren(installiert: "0.21.2", neu: neu, stand: stand, zuletzt: um)
            bild(EinstellungenAnsicht(ein).background(Color.white), 1200, 820, name)
        }
        u.vorfuehren(installiert: vorher.0, neu: vorher.1, stand: vorher.2, zuletzt: vorher.3)
        let staende: [UpdateEinbau] = [.ruht, .fragt, .laeuft("Update wird installiert …"), .fertig, .fehler("Update fehlgeschlagen")]
        bild(updateBild(staende), 872, 720, "update-hell")
        bild(updateBild(staende), 872, 720, "update-dunkel", .darkAqua)
        try? FileManager.default.removeItem(atPath: tmp)
    }
    print("Selbsttest Update \(geprueft)/\(geprueft) grün")
}

// bilder --update-einrichten: lädt main von GitHub, baut und richtet in `heim` ein, wie nach einem Ja in der App.
// Alles landet unter `heim` (App, Mod, settings.json), das echte Benutzerverzeichnis bleibt unberührt.
func updateEinrichten(heim: String, installiert: String) -> Never {
    let t0 = Date()
    Task.detached {
        let grund = await UpdateEinrichter.ausfuehren(installiert: installiert, heim: heim) { print("\(Int(Date().timeIntervalSince(t0))) s: \($0)") }
        print("\(Int(Date().timeIntervalSince(t0))) s: \(grund ?? "installiert")")
        exit(grund == nil ? 0 : 1)
    }
    dispatchMain()
}

// Glühbirne und Liste mit dem rosa Streifen, je Stand eine Spalte. Erfundene Sessions.
@MainActor
func updateBild(_ staende: [UpdateEinbau]) -> some View {
    let pr = Projekte(reihenfolge: ["/Users/demo/Projekte/website-relaunch"])
    pr.setzen([
        AgentSession(id: "a1", kurz: "a1", name: "Login-Seite überarbeiten", cwd: pr.reihenfolge[0], kind: "background", state: "working", startedAt: 1796727412),
        AgentSession(id: "a2", kurz: "a2", name: "API-Tests reparieren", cwd: pr.reihenfolge[0], kind: "background", state: "working", startedAt: 1796735584),
    ])
    func spalte(_ stand: UpdateEinbau) -> some View {
        let s = UpdatePruefung(installiert: "0.22.1")
        s.vorfuehren(installiert: "0.22.1", neu: "0.23.0", einbau: stand)
        return VStack(alignment: .trailing, spacing: 10) {
            Gluehbirne(pr, update: s)
            Meldungen.vorschau(pr, offen: false, update: s).frame(width: Meldungen.breite, height: Meldungen.hoehe(pr, offen: false) + Meldungen.streifenHoehe)
        }
    }
    return LazyVGrid(columns: [GridItem(.fixed(400), spacing: 24), GridItem(.fixed(400))], spacing: 24) {
        ForEach(Array(staende.enumerated()), id: \.offset) { spalte($0.element) }
    }
    .padding(24).frame(maxHeight: .infinity, alignment: .top).background(Farbe.flaeche)
}
