import SwiftUI

// Zeiten der Zeitblöcke unten rechts (Aktiv, Claude). Eigenes kleines Objekt: Aktiv ändert sich jede Sekunde
// und zeichnet so nur die FussLeiste neu, nicht Kopfleiste und Panel der Sitzung.
public final class SitzungsUhr: ObservableObject {
    // Sekunden, in denen das Fenster vorne war. Wächst über Sitzung.aktivTick (einmal je Sekunde vom Fenster).
    @Published public var aktivSek: Double = 0
    // Claude-Zeit. Ändert sich nur mit einer neuen Statuszeile, das Weiterzählen rechnet die FussLeiste selbst.
    @Published public var claude = ClaudeZaehler()

    public init() {}

    public func zuruecksetzen() {
        aktivSek = 0
        claude = ClaudeZaehler()
    }
}

// Claude-Zeit für die FussLeiste. Die Statuszeile liefert die Summe der abgeschlossenen Runden (claude_ms),
// ob gerade eine Runde läuft (in_turn) und seit wann (turn_start, fehlt bei älteren Brücken).
// Läuft eine Runde, zählt die Anzeige jede Sekunde weiter: Summe + Laufzeit der Runde. Sonst steht sie.
// Die Anzeige springt nie zurück: Ein neuer Wert unter der Anzeige hält sie an, bis er sie eingeholt hat.
// Liegt sie mehr als `toleranz` vorn (Runde ohne Ende im Transkript), zählt sie von ihrem Stand weiter, statt lange stillzustehen.
public struct ClaudeZaehler: Equatable {
    public static let toleranz: Double = 3

    public private(set) var summe: Double = 0          // Grundwert der Rechnung (Summe laut Statuszeile, bei Vorsprung angehoben)
    public private(set) var rundeSeit: Double? = nil   // Beginn der laufenden Runde (Sekunden seit 1970), nil = keine Runde
    public private(set) var halt: Double = 0           // Untergrenze: angezeigter Wert beim letzten Empfang
    private var statusSumme: Double = 0                // Summe aus der letzten Statuszeile, unverändert

    public init(summe: Double = 0) {
        self.summe = summe
        statusSumme = summe
    }

    public var laeuft: Bool { rundeSeit != nil }

    // Anzeigewert zum Zeitpunkt `jetzt`. Steigt mit der Zeit, solange eine Runde läuft.
    public func anzeige(jetzt: Double) -> Double {
        max(halt, summe + (rundeSeit.map { max(0, jetzt - $0) } ?? 0))
    }

    // Zeitpunkt, an dem die Anzeige auf eine volle Sekunde springt (kurz danach). nil = keine Runde, die Anzeige steht.
    public var anker: Double? {
        rundeSeit.map { $0 - summe + 0.05 }
    }

    // Neue Statuszeile. `empfangen` = Zeit, zu der sie geschrieben wurde (Änderungszeit der Lagedatei).
    public mutating func statuszeile(summe neu: Double, laeuft: Bool, rundeSeit beginnBruecke: Double?, empfangen: Double, jetzt: Double) {
        let gezeigt = anzeige(jetzt: jetzt)
        var beginn: Double? = nil
        if laeuft {
            // Ältere Brücke ohne turn_start: Beginn = erste Statuszeile dieser Runde. Ändert sich die Summe, ist es eine neue Runde.
            let gemerkt = rundeSeit != nil && neu == statusSumme ? rundeSeit : nil
            beginn = min(beginnBruecke ?? gemerkt ?? empfangen, jetzt)
        }
        statusSumme = neu
        summe = neu
        rundeSeit = beginn
        halt = gezeigt
        if let b = beginn, gezeigt - (neu + (jetzt - b)) > ClaudeZaehler.toleranz {
            summe = gezeigt - (jetzt - b)
        }
    }
}

// Takt der Claude-Zelle: Läuft eine Runde, gibt es einen Eintrag je Schritt, jeweils kurz nach dem Sprung der Anzeige.
// So zählt sie gleichmäßig, ohne doppelte oder übersprungene Sekunden. Ohne Runde ein einziger Eintrag: Die Zelle steht.
public struct ClaudeTakt: TimelineSchedule {
    public let anker: Double?
    public let schritt: Double

    public init(anker: Double?, schritt: Double) {
        self.anker = anker
        self.schritt = max(1, schritt)
    }

    public func entries(from beginn: Date, mode: TimelineScheduleMode) -> AnyIterator<Date> {
        guard let anker else {
            var einmal: Date? = beginn
            return AnyIterator {
                defer { einmal = nil }
                return einmal
            }
        }
        // Erster Eintrag: der letzte Sprung vor `beginn`, danach je Schritt.
        let n = ((beginn.timeIntervalSince1970 - anker) / schritt).rounded(.down)
        var t = anker + n * schritt
        return AnyIterator {
            defer { t += schritt }
            return Date(timeIntervalSince1970: t)
        }
    }
}
