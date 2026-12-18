import Foundation

// Prognose für die Limit-Balken (5h, 7 Tage, Fable): bis wann reicht das Kontingent, wenn es so weitergeht wie bisher?
public enum Kontingent {
    public static let fuenfStunden: Double = 5 * 3600
    public static let woche: Double = 7 * 86400
    // Unter dieser Zeit seit Fensterbeginn sagt die Rate nichts aus.
    static let mindestVergangen: Double = 10 * 60

    // Klammertext hinter dem Balkentext, nil = keine Prognose (zu wenig Daten oder Wert unbekannt).
    // Fensterbeginn = Reset − Fensterlänge, Rate = Prozent / Vergangenes, Zeitpunkt 100 % = jetzt + Rest / Rate.
    // wochentag: Zeitpunkt als „Mi. 14:00“ (Wochenlimits), sonst als „13:10“ (5h).
    public static func prognose(prozent: Double, reset: Double, fenster: Double, jetzt: Double, wochentag: Bool) -> String? {
        guard prozent.isFinite, reset.isFinite, fenster > 0 else { return nil }
        if prozent >= 100 { return "(leer)" }
        guard prozent > 0, reset > jetzt else { return nil }
        let vergangen = jetzt - (reset - fenster)
        guard vergangen >= mindestVergangen else { return nil }
        let leerBei = jetzt + (100 - prozent) / (prozent / vergangen)
        if leerBei >= reset { return "(reicht bis Reset)" }
        return "(reicht bis \(wochentag ? Zeit.wochentag(leerBei) : Zeit.uhrzeit(leerBei)))"
    }
}

extension Balken {
    // Limit-Balken: Prozent, Reset (5h als Restminuten, Wochenlimits als Wochentag + Uhrzeit) und die Prognose dahinter.
    public static func limit(name: String, prozent: Double, reset: Double?, fenster: Double, wochentag: Bool, jetzt: Double = Date().timeIntervalSince1970) -> Balken {
        var b = Balken(name: name, prozent: prozent)
        b.reset = reset
        b.fenster = fenster
        b.wochentag = wochentag
        b.text = b.limitText(jetzt: jetzt)
        return b
    }

    func limitText(jetzt: Double) -> String {
        var t = "\(Int(prozent.rounded())) %"
        guard let reset else { return t }
        t += " · " + (wochentag ? Zeit.wochentag(reset) : Zeit.restMinuten(reset, jetzt: jetzt))
        if let p = Kontingent.prognose(prozent: prozent, reset: reset, fenster: fenster, jetzt: jetzt, wochentag: wochentag) { t += " " + p }
        return t
    }

    // Text für den Sekundentakt neu rechnen. Balken ohne Reset (Kontext, Chat-Ansicht) bleiben, wie sie sind.
    public func aktualisiert(jetzt: Double) -> Balken {
        guard reset != nil, prozent >= 0 else { return self }
        var b = self
        b.text = limitText(jetzt: jetzt)
        return b
    }
}
