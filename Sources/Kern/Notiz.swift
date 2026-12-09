import Foundation

// Notizdatei einer Claude-Session (~/.claude/notizen/<session-id>.md) -> 6 Blöcke.
// Claude schreibt die Datei, der Leitstand liest sie nur.

public struct Punkt: Identifiable, Equatable {
    public let k: String      // stabiler Schlüssel: Blockcode + Text
    public let t: String      // Titelzeile
    public let d: [String]    // Detailzeilen
    public var id: String { k }
}

public struct Block: Identifiable, Equatable {
    public let c: String      // Farbcode des Blocks in der Datei
    public let titel: String
    public var punkte: [Punkt]
    public var id: String { c }
}

public enum Bloecke {
    // Reihenfolge und Namen der 6 Blöcke.
    public static let alle: [(c: String, titel: String, muster: String)] = [
        ("4", "Selbst entschieden", "^selbst entschieden"),
        ("1", "Entscheidung zu treffen", "^(\\S+ muss entscheiden|entscheidung für \\S+|entscheidung zu treffen)"),
        ("6", "Unklarheiten / Ungeprüft", "^(ungeprüft|unklarheiten)"),
        ("2", "Ausstehende Fragen", "^ausstehende fragen"),
        ("5", "ToDo", "^(todo (?!claude|ai)\\S+\\s*:|todo\\s*:)"),
        ("3", "ToDo AI", "^(todo claude|todo ai)"),
    ]

    // Diese Blöcke klappen von selbst auf, sobald sie Punkte haben: sie warten auf eine Antwort.
    public static let wartenAufAntwort: Set<String> = ["1", "2"]

    static func trifft(_ muster: String, _ text: String) -> Bool {
        text.range(of: muster, options: [.regularExpression, .caseInsensitive]) != nil
    }

    static func ohneCodes(_ z: String) -> String {
        z.replacingOccurrences(of: "&[0-9a-fulomrA-FULOMR]", with: "", options: .regularExpression)
    }

    public static func lesen(_ text: String) -> [Block] {
        var bloecke = alle.map { Block(c: $0.c, titel: $0.titel, punkte: []) }
        var gesehen: [String: Int] = [:]
        var akt: Int? = nil
        var offen: (k: String, t: String, d: [String])? = nil

        func abschliessen() {
            if let o = offen, let i = akt { bloecke[i].punkte.append(Punkt(k: o.k, t: o.t, d: o.d)) }
            offen = nil
        }

        for roh in text.components(separatedBy: "\n") {
            var z = ohneCodes(roh)
            while let l = z.last, l == " " || l == "\t" || l == "\r" { z.removeLast() }
            let t = z.trimmingCharacters(in: .whitespaces)
            if t.contains(":"), !t.hasPrefix("- "), let i = alle.firstIndex(where: { trifft($0.muster, t) }) {
                abschliessen()
                akt = i
                continue
            }
            if t.isEmpty { continue }
            if let i = akt, z.hasPrefix("- ") {
                abschliessen()
                let inhalt = String(t.dropFirst(2)).trimmingCharacters(in: .whitespaces)
                if trifft("^keine\\.?$", inhalt) { continue }
                let basis = "\(alle[i].c):\(inhalt.lowercased())"
                let n = (gesehen[basis] ?? 0) + 1
                gesehen[basis] = n
                offen = (n > 1 ? "\(basis)#\(n)" : basis, inhalt, [])
                continue
            }
            if akt != nil, offen != nil, let erstes = z.first, erstes == " " || erstes == "\t" {
                offen?.d.append(t.hasPrefix("- ") ? String(t.dropFirst(2)) : t)
                continue
            }
            abschliessen()
            akt = nil
        }
        abschliessen()
        return bloecke
    }
}

// Was im Panel abgehakt und beantwortet wird. Die Brücke in Claude Code liest die Datei beim nächsten Prompt.
public struct Rueckmeldung: Codable, Equatable {
    public var haken: [String: String] = [:]      // "an" = abgehakt, "gesendet" = ging an Claude
    public var antworten: [String: String] = [:]
    public init() {}

    public static func lesen(_ pfad: String) -> Rueckmeldung {
        guard let d = FileManager.default.contents(atPath: pfad),
              let r = try? JSONDecoder().decode(Rueckmeldung.self, from: d) else { return Rueckmeldung() }
        return r
    }

    public func schreiben(_ pfad: String) {
        let e = JSONEncoder()
        e.outputFormatting = [.sortedKeys]
        guard let d = try? e.encode(self) else { return }
        try? d.write(to: URL(fileURLWithPath: pfad), options: .atomic)
    }

    // Einträge zu Punkten, die nicht mehr in der Notizdatei stehen, fallen weg.
    public func gestutzt(auf bloecke: [Block]) -> Rueckmeldung {
        let da = Set(bloecke.flatMap { $0.punkte.map(\.k) })
        var r = self
        r.haken = haken.filter { da.contains($0.key) }
        r.antworten = antworten.filter { da.contains($0.key) }
        return r
    }
}

public enum Zeit {
    // Dauer als dd:hh:mm.
    public static func dauer(sekunden: Double) -> String {
        let min = max(0, Int(sekunden / 60))
        return String(format: "%02d:%02d:%02d", min / 1440, (min / 60) % 24, min % 60)
    }

    // Rest bis zum Reset in Minuten, für das 5-Stunden-Limit.
    public static func restMinuten(_ epoche: Double) -> String {
        "\(max(0, Int((epoche - Date().timeIntervalSince1970) / 60))) min"
    }

    // Reset-Zeitpunkt als Wochentag + Uhrzeit, für die Wochenlimits.
    public static func wochentag(_ epoche: Double) -> String {
        let f = DateFormatter()
        f.locale = Locale(identifier: "de_DE")
        f.dateFormat = "EEE HH:mm"
        return f.string(from: Date(timeIntervalSince1970: epoche))
    }

    // Zeitstempel aus dem Payload: Sekunden seit 1970 oder ISO-Text.
    public static func epoche(_ w: Any?) -> Double? {
        if let n = w as? NSNumber { return n.doubleValue }
        guard let t = w as? String else { return nil }
        let f = ISO8601DateFormatter()
        f.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        if let d = f.date(from: t) { return d.timeIntervalSince1970 }
        f.formatOptions = [.withInternetDateTime]
        return f.date(from: t)?.timeIntervalSince1970
    }

    // Zeitpunkt als TT.MM. HH:MM in Ortszeit.
    public static func wann(_ epoche: Double) -> String {
        let f = DateFormatter()
        f.dateFormat = "dd.MM. HH:mm"
        return f.string(from: Date(timeIntervalSince1970: epoche))
    }
}
