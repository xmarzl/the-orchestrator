import AppKit
import Combine
import SwiftUI
import Kern

// Zeitblöcke unten rechts mit Sekunden: Format, Einstellung (Standard an), Claude-Zeit zwischen zwei Statuszeilen,
// Takt der Claude-Zelle und dass der Sekundentakt nur die FussLeiste neu zeichnet. Nur erfundene Zeiten.
// SEKUNDEN_BILD=<ordner> zeichnet FussLeiste und Einstellungsgruppe als PNG dorthin.
@MainActor
func sekundenSelbsttest() {
    var geprueft = 0
    func pruef(_ ok: Bool, _ was: String) {
        if !ok { fputs("Sekunden: \(was)\n", stderr) }   // im Release-Build zeigt precondition keinen Text
        precondition(ok, "Sekunden: " + was)
        geprueft += 1
    }

    // MARK: Format
    let faelle: [(Double, String, String)] = [
        (0, "00:00:00", "00:00:00:00"), (59, "00:00:00", "00:00:00:59"), (3661, "00:01:01", "00:01:01:01"),
        (90061, "01:01:01", "01:01:01:01"), (59.9, "00:00:00", "00:00:00:59"), (-5, "00:00:00", "00:00:00:00"),
        (.nan, "00:00:00", "00:00:00:00"),
    ]
    for (s, ohne, mit) in faelle {
        pruef(Zeit.dauer(sekunden: s) == ohne && Zeit.dauer(sekunden: s, mitSekunden: false) == ohne, "\(s) s ohne Sekunden: \(Zeit.dauer(sekunden: s))")
        pruef(Zeit.dauer(sekunden: s, mitSekunden: true) == mit, "\(s) s mit Sekunden: \(Zeit.dauer(sekunden: s, mitSekunden: true))")
    }

    // MARK: Einstellung: Standard an, Änderung bleibt gespeichert
    let suite = "orchestrator-sekundentest"
    let d = UserDefaults(suiteName: suite)!
    d.removePersistentDomain(forName: suite)
    let e = AppEinstellungen(defaults: d, umgebung: [:])
    pruef(e.sekundenAnzeigen, "Standard an")
    e.sekundenAnzeigen = false
    pruef(!AppEinstellungen(defaults: d, umgebung: [:]).sekundenAnzeigen, "aus bleibt gespeichert")
    e.sekundenAnzeigen = true
    pruef(AppEinstellungen(defaults: d, umgebung: [:]).sekundenAnzeigen && AppEinstellungen.anzahl == 8, "an gespeichert, 8 Zeilen in der Gruppe")

    // MARK: Claude-Zeit
    func folge(_ c: ClaudeZaehler, von: Double, bis: Double, schritt: Double = 0.25) -> [Double] {
        stride(from: von, through: bis, by: schritt).map { c.anzeige(jetzt: $0) }
    }
    func steigt(_ w: [Double]) -> Bool { zip(w, w.dropFirst()).allSatisfy { $0 <= $1 } }

    // Keine Runde: der Wert steht.
    var c = ClaudeZaehler()
    c.statuszeile(summe: 100, laeuft: false, rundeSeit: nil, empfangen: 1000, jetzt: 1000.4)
    pruef(c.anzeige(jetzt: 1000.4) == 100 && c.anzeige(jetzt: 1090) == 100 && c.anker == nil, "Stillstand ohne Runde")

    // Runde läuft seit 1000 (turn_start), Summe der fertigen Runden 100: zählt jede Sekunde weiter.
    c.statuszeile(summe: 100, laeuft: true, rundeSeit: 1000, empfangen: 1005, jetzt: 1005.3)
    pruef(abs(c.anzeige(jetzt: 1005.3) - 105.3) < 1e-9 && abs(c.anzeige(jetzt: 1010.3) - 110.3) < 1e-9, "zählt mit der Runde")
    var werte = folge(c, von: 1005.3, bis: 1012)
    // Zweite Statuszeile in derselben Runde (claude_ms unverändert): kein Rücksprung, kein Stillstand.
    c.statuszeile(summe: 100, laeuft: true, rundeSeit: 1000, empfangen: 1012, jetzt: 1012.2)
    werte += folge(c, von: 1012.2, bis: 1020)
    pruef(steigt(werte) && werte.last! > 119.9, "zwischen zwei Statuszeilen ohne Rücksprung: \(werte.last!)")
    // Anzeige je Sekunde: genau +1, nie doppelt oder übersprungen.
    let sek = stride(from: 1013.0, through: 1020, by: 1).map { Int(c.anzeige(jetzt: $0 + 0.06)) }
    pruef(zip(sek, sek.dropFirst()).allSatisfy { $1 - $0 == 1 }, "je Sekunde genau +1: \(sek)")

    // Runde endet: Die Statuszeile meldet 20,2 s, angezeigt waren schon 20,6 s. Die Anzeige bleibt stehen, nicht zurück.
    let vorher = c.anzeige(jetzt: 1020.6)
    c.statuszeile(summe: 120.2, laeuft: false, rundeSeit: nil, empfangen: 1020.5, jetzt: 1020.6)
    pruef(c.anzeige(jetzt: 1020.6) == vorher && c.anzeige(jetzt: 1035) == vorher && !c.laeuft, "Rundenende ohne Rücksprung, danach Stillstand")
    // Nächste Runde: holt den kleinen Vorsprung ein und zählt weiter.
    c.statuszeile(summe: 120.2, laeuft: true, rundeSeit: 1040, empfangen: 1040.3, jetzt: 1040.4)
    let weiter = folge(c, von: 1040.4, bis: 1046)
    pruef(weiter.first! >= vorher && steigt(weiter) && abs(c.anzeige(jetzt: 1046) - 126.2) < 1e-9, "nächste Runde zählt weiter: \(c.anzeige(jetzt: 1046))")

    // Höherer Wert aus der Statuszeile gilt sofort.
    c.statuszeile(summe: 500, laeuft: false, rundeSeit: nil, empfangen: 1050, jetzt: 1050)
    pruef(c.anzeige(jetzt: 1050) == 500, "neuer höherer Wert gilt")

    // Ältere Brücke ohne turn_start: zählt ab der ersten Statuszeile der Runde, eine weitere Statuszeile setzt nicht neu an.
    var alt = ClaudeZaehler(summe: 60)
    alt.statuszeile(summe: 60, laeuft: true, rundeSeit: nil, empfangen: 2000, jetzt: 2000.5)
    alt.statuszeile(summe: 60, laeuft: true, rundeSeit: nil, empfangen: 2010, jetzt: 2010.5)
    pruef(abs(alt.anzeige(jetzt: 2015) - 75) < 1e-9, "ohne turn_start: Beginn bleibt bei der ersten Statuszeile")

    // Runde ohne Ende im Transkript (zu viel gezählt): Die nächste Runde zählt vom angezeigten Stand weiter, statt lange zu stehen.
    var weit = ClaudeZaehler(summe: 10)
    weit.statuszeile(summe: 10, laeuft: true, rundeSeit: 3000, empfangen: 3000, jetzt: 3000)
    let hoch = weit.anzeige(jetzt: 3600)   // 610
    weit.statuszeile(summe: 40, laeuft: false, rundeSeit: nil, empfangen: 3600, jetzt: 3600)
    weit.statuszeile(summe: 40, laeuft: true, rundeSeit: 3700, empfangen: 3700, jetzt: 3700)
    pruef(weit.anzeige(jetzt: 3700) == hoch && abs(weit.anzeige(jetzt: 3705) - (hoch + 5)) < 1e-9, "großer Vorsprung: zählt weiter statt zu stehen")

    // MARK: Takt der Claude-Zelle
    c = ClaudeZaehler()
    c.statuszeile(summe: 100.7, laeuft: true, rundeSeit: 1000, empfangen: 1000, jetzt: 1001)
    let it = ClaudeTakt(anker: c.anker, schritt: 1).entries(from: Date(timeIntervalSince1970: 1003.5), mode: .normal)
    let eintraege = (0..<6).compactMap { _ in it.next()?.timeIntervalSince1970 }
    let gezeigt = eintraege.map { Int(c.anzeige(jetzt: $0)) }
    pruef(eintraege[0] <= 1003.5 && eintraege[1] > 1003.5 && zip(gezeigt, gezeigt.dropFirst()).allSatisfy { $1 - $0 == 1 }, "Takt je Sekunde: \(gezeigt)")
    let minuten = ClaudeTakt(anker: c.anker, schritt: 60).entries(from: Date(timeIntervalSince1970: 1003.5), mode: .normal)
    let m = (0..<3).compactMap { _ in minuten.next().map { Int(c.anzeige(jetzt: $0.timeIntervalSince1970)) / 60 } }
    pruef(m == [m[0], m[0] + 1, m[0] + 2], "Takt je Minute ohne Sekunden: \(m)")
    let steht = ClaudeTakt(anker: nil, schritt: 1).entries(from: Date(timeIntervalSince1970: 5), mode: .normal)
    pruef(steht.next() != nil && steht.next() == nil, "ohne Runde ein einziger Eintrag")

    // MARK: Der Sekundentakt zeichnet nur die FussLeiste neu
    let s = Sitzung(fenster: "sekunden", ordner: "/tmp", sessionID: "")
    var sitzungMeldet = 0, uhrMeldet = 0
    let a1 = s.objectWillChange.sink { _ in sitzungMeldet += 1 }
    let a2 = s.uhr.objectWillChange.sink { _ in uhrMeldet += 1 }
    for _ in 0..<5 { s.aktivSek += 1 }
    pruef(sitzungMeldet == 0 && uhrMeldet == 5 && s.aktivSek == 5, "Aktiv meldet nur die Uhr (Sitzung \(sitzungMeldet), Uhr \(uhrMeldet))")
    a1.cancel(); a2.cancel()

    // Die Werte passen in die Zellen: schmalste rechte Spalte 340 pt, vier Zellen, je 3 pt Rand, Schrift darf auf 80 % schrumpfen.
    let schrift = NSFont.monospacedSystemFont(ofSize: 13, weight: .semibold)
    for t in ["00:01:13:00", "99:23:59:59", "100:00:00:00", "08.12. 14:13"] {
        let b = (t as NSString).size(withAttributes: [.font: schrift]).width
        pruef(b * 0.8 <= 340 / 4 - 6, "\(t) passt in 79 pt (\(Int(b)) pt)")
    }

    // Lebend im unsichtbaren Fenster: SwiftUI zeichnet die Zelle im Takt neu, jeweils kurz nach dem Sprung der Anzeige.
    final class Merker { var daten: [Double] = [] }
    let merker = Merker()
    let jetzt = Date().timeIntervalSince1970
    var lauf = ClaudeZaehler(summe: 40.3)
    lauf.statuszeile(summe: 40.3, laeuft: true, rundeSeit: jetzt - 2, empfangen: jetzt - 2, jetzt: jetzt)
    let fenster = NSWindow(contentRect: NSRect(x: -20000, y: -20000, width: 200, height: 48), styleMask: [.borderless], backing: .buffered, defer: false)
    fenster.isReleasedWhenClosed = false
    let host = NSHostingView(rootView: TimelineView(ClaudeTakt(anker: lauf.anker, schritt: 1)) { t -> Text in
        merker.daten.append(t.date.timeIntervalSince1970)
        return Text(Zeit.dauer(sekunden: lauf.anzeige(jetzt: t.date.timeIntervalSince1970), mitSekunden: true))
    })
    host.frame = NSRect(x: 0, y: 0, width: 200, height: 48)
    fenster.contentView = host
    let ende = Date().addingTimeInterval(3.3)
    while Date() < ende { RunLoop.main.run(until: Date().addingTimeInterval(0.05)) }
    let sekunden = Set(merker.daten.map { Int(lauf.anzeige(jetzt: $0)) }).sorted()
    pruef(sekunden.count >= 3 && zip(sekunden, sekunden.dropFirst()).allSatisfy { $1 - $0 == 1 }, "lebend: Zelle zählt im Takt \(sekunden)")
    fenster.contentView = nil

    if let ordner = ProcessInfo.processInfo.environment["SEKUNDEN_BILD"] {
        try? FileManager.default.createDirectory(atPath: ordner, withIntermediateDirectories: true)
        func bild<V: View>(_ v: V, _ breite: CGFloat, _ hoehe: CGFloat, _ name: String) {
            let h = NSHostingView(rootView: v.frame(width: breite, height: hoehe))
            h.frame = NSRect(x: 0, y: 0, width: breite, height: hoehe)
            h.appearance = Design.erscheinung ?? NSAppearance(named: .aqua)
            h.layoutSubtreeIfNeeded()
            guard let rep = h.bitmapImageRepForCachingDisplay(in: h.bounds) else { return }
            h.cacheDisplay(in: h.bounds, to: rep)
            let pfad = "\(ordner)/\(name).png"
            try? rep.representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: pfad))
            print(pfad)
        }
        let f = Sitzung(fenster: "bild", ordner: "/tmp", sessionID: "")
        f.start = 1796727412
        f.laeuft = true
        f.aktivSek = 4380 + 37
        let t0 = Date().timeIntervalSince1970
        var z = ClaudeZaehler(summe: 1511.4)
        z.statuszeile(summe: 1511.4, laeuft: true, rundeSeit: t0 - 42, empfangen: t0 - 1, jetzt: t0)
        f.uhr.claude = z
        let an = AppEinstellungen(defaults: d, umgebung: [:])
        let aus = AppEinstellungen(defaults: UserDefaults(suiteName: suite + "-aus")!, umgebung: [:])
        aus.sekundenAnzeigen = false
        bild(VStack(spacing: 8) {
            FussLeiste(f, einstellungen: an).frame(width: 340)
            FussLeiste(f, einstellungen: an).frame(width: 450)
            FussLeiste(f, einstellungen: aus).frame(width: 340)
        }.padding(8).background(Farbe.flaeche), 466, 180, "fuss-sekunden")
        let gross = Sitzung(fenster: "bild", ordner: "/tmp", sessionID: "")
        gross.start = 1796727412
        gross.ende = 1796735584
        gross.aktivSek = 100 * 86400 + 59
        gross.claudeSek = 99 * 86400 + 23 * 3600 + 59 * 60 + 59
        bild(FussLeiste(gross, einstellungen: an).frame(width: 340).padding(8).background(Farbe.flaeche), 356, 64, "fuss-gross")
        UserDefaults(suiteName: suite + "-aus")!.removePersistentDomain(forName: suite + "-aus")

        // Einstellungsmenü, Gruppe „The Orchestrator“, mit einer erfundenen leeren settings.json.
        let tmp = NSTemporaryDirectory() + "orchestrator-sekunden-\(getpid())"
        try? FileManager.default.createDirectory(atPath: tmp, withIntermediateDirectories: true)
        try? "{}\n".write(toFile: tmp + "/settings.json", atomically: true, encoding: .utf8)
        let ein = Einstellungen(datei: tmp + "/settings.json", globalDatei: tmp + "/fehlt.json")
        ein.laden()
        ein.gruppe = AppEinstellungen.gruppe
        ein.pfadAnzeige = "~/.claude/settings.json"
        bild(EinstellungenAnsicht(ein).background(Farbe.flaeche), 1200, 820, "einstellungen-app")
        try? FileManager.default.removeItem(atPath: tmp)
    }
    d.removePersistentDomain(forName: suite)
    print("Selbsttest Sekunden \(geprueft)/\(geprueft) grün")
}
