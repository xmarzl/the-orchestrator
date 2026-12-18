import Foundation

// Notizdatei einer Claude-Session (~/.claude/notizen/<session-id>.md) -> 6 Blöcke.
// Claude schreibt die Datei, der Leitstand liest sie nur.

public struct Punkt: Identifiable, Equatable {
    public let k: String      // stabiler Schlüssel: Blockcode + Text
    public let t: String      // Titelzeile
    public let d: [String]    // Detailzeilen
    public let optionen: [Option]      // Detailzeilen der Form „a) …“ oder „a: …“
    public let ohneOptionen: [String]  // Detailzeilen ohne die Optionen
    public let verwaist: Bool          // Antwort zu einem Punkt, den es in der Notiz nicht mehr gibt („Punkt geändert: …“)
    public var id: String { k }

    public init(k: String, t: String, d: [String], verwaist: Bool = false) {
        self.k = k
        self.t = t
        self.d = d
        self.verwaist = verwaist
        var o: [Option] = []
        var rest: [String] = []
        for z in d {
            if let x = Option(zeile: z) { o.append(x) } else { rest.append(z) }
        }
        optionen = o
        ohneOptionen = rest
    }
}

public struct Option: Equatable {
    public let marke: String   // a, b, c …
    public let text: String
    public var antwort: String { "\(marke)) \(text)" }

    init?(zeile: String) {
        guard let r = zeile.range(of: "^\\(?([A-Za-z])\\s*[):]\\s*(\\S.*)$", options: .regularExpression) else { return nil }
        let z = String(zeile[r])
        let marke = z.drop(while: { $0 == "(" }).prefix(1)
        guard let trenner = z.firstIndex(where: { $0 == ")" || $0 == ":" }) else { return nil }
        self.marke = String(marke)
        text = z[z.index(after: trenner)...].trimmingCharacters(in: .whitespaces)
    }
}

// Schnell-Knopf unter einem Punkt: eine fertige Antwort mit einem Klick.
public struct Knopf: Equatable, Identifiable {
    public let titel: String
    public let antwort: String   // Antwort oder ihr Anfang, eigener Text folgt dahinter
    public let feld: Bool        // öffnet dazu das Antwortfeld
    public var id: String { titel }
    public init(_ titel: String, _ antwort: String, feld: Bool = false) {
        self.titel = titel
        self.antwort = antwort
        self.feld = feld
    }

    // Die Antwort beginnt mit dem Knopftext, danach höchstens Leerraum und eigener Text.
    public static func beginnt(_ a: String, _ anfang: String) -> Bool {
        guard a.hasPrefix(anfang) else { return false }
        guard let n = a.dropFirst(anfang.count).first else { return true }
        return n.isWhitespace
    }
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

    // Schnell-Knöpfe je Block. Entscheidungen bekommen ihre Optionen, Fragen mit „?“ Ja und Nein.
    public static func knoepfe(_ c: String, _ p: Punkt) -> [Knopf] {
        switch c {
        case "1": return p.optionen.map { Knopf($0.antwort, $0.antwort) }
        case "4": return [Knopf("Passt", "Bestätigt."), Knopf("Einspruch", "Einspruch:", feld: true)]
        case "6": return [Knopf("Jetzt prüfen", "Bitte jetzt prüfen und klären.")]
        case "2":
            // Optionen a)/b) haben Vorrang. Ja/Nein nur bei Ja-Nein-Fragen, nicht bei W-Fragen („Welche …?“).
            if !p.optionen.isEmpty { return p.optionen.map { Knopf($0.antwort, $0.antwort) } }
            return p.t.hasSuffix("?") && !istWFrage(p.t) ? [Knopf("Ja", "Ja."), Knopf("Nein", "Nein.")] : []
        case "5": return [Knopf("Erledigt", "Erledigt.")]
        case "3": return [Knopf("Jetzt erledigen", "Bitte jetzt erledigen.")]
        default: return []
        }
    }

    static let wWoerter: Set<String> = ["wer", "wen", "wem", "wessen", "was", "welche", "welcher", "welches", "welchen", "welchem",
                                        "wie", "wann", "wo", "woher", "wohin", "warum", "wieso", "weshalb", "womit", "wofür", "worüber", "wozu"]

    public static func istWFrage(_ t: String) -> Bool {
        let erstes = t.lowercased().split(whereSeparator: { !$0.isLetter }).first.map(String.init) ?? ""
        return wWoerter.contains(erstes)
    }

    static func trifft(_ muster: String, _ text: String) -> Bool {
        text.range(of: muster, options: [.regularExpression, .caseInsensitive]) != nil
    }

    // Farbcodes (&4, &l …) stehen nur am Zeilenanfang. Ein „&“ im Text („R&D“, „Q&A“) bleibt unberührt.
    static func ohneCodes(_ z: String) -> String {
        z.replacingOccurrences(of: "^(\\s*)(?:&[0-9a-fulomrA-FULOMR])+", with: "$1", options: .regularExpression)
    }

    // Punkte unter einer unbekannten Überschrift („Entschieden von Marcell 20.11.:“) sammeln sich hier, statt zu verschwinden.
    // Der Block steht nur in der Liste, wenn er Punkte hat.
    public static let sonstigesCode = "7"

    public static func lesen(_ text: String) -> [Block] {
        var bloecke = alle.map { Block(c: $0.c, titel: $0.titel, punkte: []) }
        bloecke.append(Block(c: sonstigesCode, titel: "Sonstiges", punkte: []))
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
            // Unbekannte Überschrift: eine Zeile ohne Einzug, die auf „:“ endet. Ihre Punkte landen in „Sonstiges“.
            if t.hasSuffix(":"), !t.hasPrefix("- "), let erstes = z.first, erstes != " ", erstes != "\t" {
                abschliessen()
                akt = alle.count
                continue
            }
            if t.isEmpty { continue }
            if let i = akt, z.hasPrefix("- ") {
                abschliessen()
                let inhalt = String(t.dropFirst(2)).trimmingCharacters(in: .whitespaces)
                if trifft("^keine\\.?$", inhalt) { continue }
                let basis = "\(bloecke[i].c):\(inhalt.lowercased())"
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
        if bloecke[alle.count].punkte.isEmpty { bloecke.removeLast() }
        return bloecke
    }
}

// Was im Panel abgehakt und beantwortet wird. Die Brücke in Claude Code liest die Datei beim nächsten Prompt.
public struct Rueckmeldung: Codable, Equatable {
    public var haken: [String: String] = [:]      // "an" = abgehakt, "gesendet" = ging an Claude
    public var antworten: [String: String] = [:]
    public var gesendet: [String: String] = [:]   // schon gesendete Antwort eines wieder geöffneten Punkts
    public var titel: [String: String] = [:]      // alter Text verwaister Punkte (Claude hat den Punkt umformuliert)
    public init() {}

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        haken = try c.decodeIfPresent([String: String].self, forKey: .haken) ?? [:]
        antworten = try c.decodeIfPresent([String: String].self, forKey: .antworten) ?? [:]
        gesendet = try c.decodeIfPresent([String: String].self, forKey: .gesendet) ?? [:]
        titel = try c.decodeIfPresent([String: String].self, forKey: .titel) ?? [:]
    }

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

    // Einträge zu Punkten, die nicht mehr in der Notizdatei stehen, fallen weg, wenn sie schon gesendet sind.
    // Ungesendete (abgehakt oder mit Antwort) bleiben als verwaiste Antwort erhalten: Claude hat den Punkt nur umformuliert.
    public func gestutzt(auf bloecke: [Block]) -> Rueckmeldung {
        let da = Set(bloecke.flatMap { $0.punkte.map(\.k) })
        var r = self
        // Antwort ohne Haken gilt als ungesendet und abgehakt (die Brücke in Claude Code schreibt die Datei ohne Zusatzfelder neu).
        for (k, a) in antworten where !da.contains(k) && haken[k] == nil && !a.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            r.haken[k] = "an"
        }
        r.haken = r.haken.filter { da.contains($0.key) || $0.value == "an" }
        r.antworten = antworten.filter { da.contains($0.key) || r.haken[$0.key] == "an" }
        r.gesendet = gesendet.filter { da.contains($0.key) || r.haken[$0.key] == "an" }
        r.titel = titel.filter { !da.contains($0.key) && r.haken[$0.key] == "an" }
        return r
    }

    // Text eines verwaisten Punkts: der gemerkte Titel, sonst der Rest des Schlüssels („4:text#2“ -> „text“, nur in Kleinbuchstaben).
    public func alterText(_ k: String) -> String {
        if let t = titel[k], !t.isEmpty { return t }
        var t = String(k.drop(while: { $0 != ":" }).dropFirst())
        if let r = t.range(of: "#\\d+$", options: .regularExpression) { t.removeSubrange(r) }
        return t
    }
}

public enum Zeit {
    // Dauer als dd:hh:mm, mit Sekunden als dd:hh:mm:ss.
    public static func dauer(sekunden: Double, mitSekunden: Bool = false) -> String {
        let s = sekunden.isFinite ? max(0, Int(min(sekunden, 1e12))) : 0
        let m = s / 60
        let t = String(format: "%02d:%02d:%02d", m / 1440, (m / 60) % 24, m % 60)
        return mitSekunden ? t + String(format: ":%02d", s % 60) : t
    }

    // Dauer für Listen: „<1 min“, „12 min“, „2 h 05 min“.
    public static func kurz(sekunden: Int) -> String {
        let min = max(0, sekunden) / 60
        if min < 1 { return "<1 min" }
        if min < 60 { return "\(min) min" }
        return String(format: "%d h %02d min", min / 60, min % 60)
    }

    // Rest bis zum Reset in Minuten, für das 5-Stunden-Limit.
    public static func restMinuten(_ epoche: Double, jetzt: Double = Date().timeIntervalSince1970) -> String {
        "\(max(0, Int((epoche - jetzt) / 60))) min"
    }

    // Reset-Zeitpunkt als Wochentag + Uhrzeit, für die Wochenlimits.
    public static func wochentag(_ epoche: Double) -> String {
        let f = DateFormatter()
        f.locale = Locale(identifier: "de_DE")
        f.dateFormat = "EEE HH:mm"
        return f.string(from: Date(timeIntervalSince1970: epoche))
    }

    // Uhrzeit HH:mm in Ortszeit, für die Prognose des 5-Stunden-Limits.
    public static func uhrzeit(_ epoche: Double) -> String {
        let f = DateFormatter()
        f.locale = Locale(identifier: "de_DE")
        f.dateFormat = "HH:mm"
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
