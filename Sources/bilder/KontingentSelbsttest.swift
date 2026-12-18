import Foundation
import Kern

// Selbsttest Kontingent-Prognose („reicht bis …“ hinter 5h, 7 Tage, Fable). Nur erfundene Zeiten, feste „jetzt“-Werte.
@MainActor
func kontingentSelbsttest() {
    var geprueft = 0
    func pruef(_ ok: Bool, _ was: String) { precondition(ok, "Kontingent: " + was); geprueft += 1 }

    let j: Double = 1_800_000_000
    let h = 3600.0, tag = 86400.0
    func p5(_ prozent: Double, vergangen: Double) -> String? {
        Kontingent.prognose(prozent: prozent, reset: j + 5 * h - vergangen, fenster: Kontingent.fuenfStunden, jetzt: j, wochentag: false)
    }
    func pw(_ prozent: Double, vergangen: Double) -> String? {
        Kontingent.prognose(prozent: prozent, reset: j + 7 * tag - vergangen, fenster: Kontingent.woche, jetzt: j, wochentag: true)
    }

    // 5h: 50 % nach 1 h = in 1 h leer, vor dem Reset (4 h).
    pruef(p5(50, vergangen: h) == "(reicht bis \(Zeit.uhrzeit(j + h)))", "5h reicht bis Uhrzeit: \(p5(50, vergangen: h) ?? "nil")")
    pruef(p5(50, vergangen: h)!.hasPrefix("(reicht bis ") && p5(50, vergangen: h)!.count == "(reicht bis 00:00)".count, "5h Format HH:mm")
    // 20 % nach 2 h = erst in 8 h leer, Reset in 3 h.
    pruef(p5(20, vergangen: 2 * h) == "(reicht bis Reset)", "5h reicht bis Reset")
    // Leer genau zum Reset zählt als reicht.
    pruef(p5(50, vergangen: 2.5 * h) == "(reicht bis Reset)", "5h leer genau zum Reset")
    // Knapp davor: 50 % nach 2,5 h, 51 % nach 2,5 h = früher als Reset.
    pruef(p5(51, vergangen: 2.5 * h) != "(reicht bis Reset)" && p5(49, vergangen: 2.5 * h) == "(reicht bis Reset)", "5h knapp vor dem Reset")
    // 100 % und mehr.
    pruef(p5(100, vergangen: h) == "(leer)" && p5(120, vergangen: h) == "(leer)" && p5(100, vergangen: 60) == "(leer)", "100 % = leer")
    // Zu wenig Daten.
    pruef(p5(0, vergangen: h) == nil, "0 % keine Klammer")
    pruef(p5(10, vergangen: 9 * 60) == nil, "unter 10 min keine Klammer")
    pruef(p5(10, vergangen: 10 * 60) != nil, "ab 10 min Klammer")
    pruef(p5(-1, vergangen: h) == nil && p5(.nan, vergangen: h) == nil, "unbekannt keine Klammer")
    // Reset schon vorbei (veraltete Daten) oder Fensterlänge unbekannt.
    pruef(Kontingent.prognose(prozent: 50, reset: j - 10, fenster: Kontingent.woche, jetzt: j, wochentag: true) == nil, "Reset vorbei keine Klammer")
    pruef(Kontingent.prognose(prozent: 50, reset: j + h, fenster: 0, jetzt: j, wochentag: false) == nil, "Fenster 0 keine Klammer")

    // Wochenlimits: 40 % nach 4 Tagen = 10 %/Tag, 6 Tage nötig, Reset in 3 Tagen.
    pruef(pw(40, vergangen: 4 * tag) == "(reicht bis Reset)", "7 Tage reicht bis Reset")
    // 80 % nach 4 Tagen = in 1 Tag leer.
    pruef(pw(80, vergangen: 4 * tag) == "(reicht bis \(Zeit.wochentag(j + tag)))", "7 Tage reicht bis Wochentag: \(pw(80, vergangen: 4 * tag) ?? "nil")")
    pruef(pw(80, vergangen: 4 * tag)!.contains(":") && pw(80, vergangen: 4 * tag)!.contains("."), "Wochentag im Format „Mi. 14:00“")
    pruef(pw(100, vergangen: tag) == "(leer)" && pw(0, vergangen: tag) == nil, "Woche: leer und 0 %")

    // Balkentext: Prozent, Reset, Prognose. Ohne Reset nur Prozent.
    let b5 = Balken.limit(name: "5h", prozent: 50, reset: j + 4 * h, fenster: Kontingent.fuenfStunden, wochentag: false, jetzt: j)
    pruef(b5.text == "50 % · 240 min (reicht bis \(Zeit.uhrzeit(j + h)))", "Text 5h: \(b5.text)")
    let bw = Balken.limit(name: "Fable", prozent: 80, reset: j + 3 * tag, fenster: Kontingent.woche, wochentag: true, jetzt: j)
    pruef(bw.text == "80 % · \(Zeit.wochentag(j + 3 * tag)) (reicht bis \(Zeit.wochentag(j + tag)))", "Text Fable: \(bw.text)")
    pruef(Balken.limit(name: "7 Tage", prozent: 43, reset: nil, fenster: Kontingent.woche, wochentag: true, jetzt: j).text == "43 %", "ohne Reset")
    pruef(Balken.limit(name: "5h", prozent: 5, reset: j + 4.95 * h, fenster: Kontingent.fuenfStunden, wochentag: false, jetzt: j).text == "5 % · 297 min", "zu wenig Daten im Text")

    // Neu rechnen mit dem Takt: eine Stunde später (bei gleichen 50 %) sinkt die Rate auf 25 %/h, leer in 2 h statt 1 h.
    let spaeter = b5.aktualisiert(jetzt: j + h)
    pruef(spaeter.text == "50 % · 180 min (reicht bis \(Zeit.uhrzeit(j + 3 * h)))", "nach 1 h: \(spaeter.text)")
    let kontext = Balken(name: "Kontext", prozent: 21, text: "21 %")
    pruef(kontext.aktualisiert(jetzt: j) == kontext && Balken(name: "5h").aktualisiert(jetzt: j) == Balken(name: "5h"), "Balken ohne Reset bleiben")

    // Sitzung: der Sekundentakt rechnet den Text neu, gezeichnet wird nur bei Änderung.
    let s = Sitzung(fenster: "kontingent", ordner: "/tmp", sessionID: "")
    let jetzt = Date().timeIntervalSince1970
    s.balken[1] = .limit(name: "5h", prozent: 50, reset: jetzt + 4 * h, fenster: Kontingent.fuenfStunden, wochentag: false, jetzt: jetzt)
    pruef(s.balken[1].text.contains("(reicht bis "), "Sitzung: Prognose im Balken: \(s.balken[1].text)")
    s.balken[1].text = "alt"
    s.aktivTick(1)
    // Die Sekunden dazwischen können die Minutenzahl um 1 ändern, darum nur Form prüfen.
    pruef(s.balken[1].text.hasPrefix("50 % · 2") && s.balken[1].text.contains("min (reicht bis "), "Sitzung: Takt rechnet den Text neu: \(s.balken[1].text)")

    print("Selbsttest Kontingent \(geprueft)/\(geprueft) grün")
}
