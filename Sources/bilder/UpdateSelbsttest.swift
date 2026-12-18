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

    // MARK: Zeilenzahl der Gruppe „The Orchestrator“
    pruef(AppEinstellungen.anzahl == 7, "7 Zeilen in der Gruppe (\(AppEinstellungen.anzahl))")

    if let ordner = ProcessInfo.processInfo.environment["UPDATE_BILD"] {
        try? FileManager.default.createDirectory(atPath: ordner, withIntermediateDirectories: true)
        func bild<V: View>(_ v: V, _ breite: CGFloat, _ hoehe: CGFloat, _ name: String) {
            let h = NSHostingView(rootView: v.frame(width: breite, height: hoehe))
            h.frame = NSRect(x: 0, y: 0, width: breite, height: hoehe)
            h.appearance = NSAppearance(named: .aqua)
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
        try? FileManager.default.removeItem(atPath: tmp)
    }
    print("Selbsttest Update \(geprueft)/\(geprueft) grün")
}
