import Foundation

// Schema des Session-Namens: „<Projekt> - <Ordner> - <Name>“. Der Ordner (Gruppe) steckt im Namen, so findet eine fortgesetzte
// Session ihren Ordner wieder. Ohne Ordner steht der Platzhalter „_“ an seiner Stelle, die beiden Bindestriche bleiben.
public enum SessionName {
    public static let platzhalter = "_"
    public static let trenner = " - "

    public struct Teile: Equatable {
        public var projekt: String
        public var gruppe: String?   // nil = Platzhalter
        public var name: String
    }

    public static func voll(projekt: String, gruppe: String?, name: String) -> String {
        let g = (gruppe?.trimmingCharacters(in: .whitespaces)).flatMap { $0.isEmpty ? nil : $0 } ?? platzhalter
        return projekt + trenner + g + trenner + name
    }

    // Nur Namen mit mindestens 3 Teilen, Projekt und Ordner nicht leer.
    public static func teile(_ titel: String) -> Teile? {
        let t = titel.components(separatedBy: trenner)
        guard t.count >= 3 else { return nil }
        let projekt = t[0].trimmingCharacters(in: .whitespaces), mitte = t[1].trimmingCharacters(in: .whitespaces)
        let name = t[2...].joined(separator: trenner).trimmingCharacters(in: .whitespaces)
        guard !projekt.isEmpty, !mitte.isEmpty, !name.isEmpty else { return nil }
        return Teile(projekt: projekt, gruppe: mitte == platzhalter ? nil : mitte, name: name)
    }

    // Rest des Titels nach „<Projekt> - “ (ohne Groß/Klein), nil wenn der Titel nicht so beginnt. Das Projekt darf selbst „ - “ enthalten.
    public static func nachProjekt(_ titel: String, projekt: String) -> (projekt: String, rest: String)? {
        let p = projekt.trimmingCharacters(in: .whitespaces)
        let t = titel.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !p.isEmpty, let r = t.range(of: p + trenner, options: [.anchored, .caseInsensitive]) else { return nil }
        return (String(t[t.startIndex..<r.lowerBound]) + p, String(t[r.upperBound...]))
    }

    // Beginnt der Text mit „<Gruppe> - “ einer bekannten Gruppe? Längster Treffer zuerst, damit Gruppen mit „ - “ im Namen stimmen.
    public static func gruppenPraefix(_ text: String, gruppen: [String]) -> (gruppe: String, rest: String)? {
        let namen = gruppen.map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty && $0 != platzhalter }
        for n in namen.sorted(by: { $0.count > $1.count }) {
            guard let r = text.range(of: n + trenner, options: [.anchored, .caseInsensitive]) else { continue }
            let rest = String(text[r.upperBound...]).trimmingCharacters(in: .whitespaces)
            if !rest.isEmpty { return (n, rest) }
        }
        return nil
    }

    // Mit bekanntem Projekt: das Projekt wird per Präfix abgetrennt (es darf „ - “ enthalten), der Rest in Ordner und Name geteilt.
    // Mit bekannten Gruppennamen wird zuerst gegen diese geprüft (Gruppen mit „ - “ im Namen), sonst gilt die einfache Teilung.
    public static func teile(_ titel: String, projekt: String, gruppen: [String] = []) -> Teile? {
        guard let (p, rest) = nachProjekt(titel, projekt: projekt) else { return nil }
        if let m = gruppenPraefix(rest, gruppen: gruppen) { return Teile(projekt: p, gruppe: m.gruppe, name: m.rest) }
        guard let r = rest.range(of: trenner) else { return nil }
        let mitte = rest[..<r.lowerBound].trimmingCharacters(in: .whitespaces)
        let name = rest[r.upperBound...].trimmingCharacters(in: .whitespaces)
        guard !mitte.isEmpty, !name.isEmpty else { return nil }
        return Teile(projekt: p, gruppe: mitte == platzhalter ? nil : mitte, name: name)
    }

    public static func gleich(_ a: String, _ b: String) -> Bool {
        a.trimmingCharacters(in: .whitespaces).caseInsensitiveCompare(b.trimmingCharacters(in: .whitespaces)) == .orderedSame
    }
}
