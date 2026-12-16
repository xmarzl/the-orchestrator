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

    public static func gleich(_ a: String, _ b: String) -> Bool {
        a.trimmingCharacters(in: .whitespaces).caseInsensitiveCompare(b.trimmingCharacters(in: .whitespaces)) == .orderedSame
    }
}
