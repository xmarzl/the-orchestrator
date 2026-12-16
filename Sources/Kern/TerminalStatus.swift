import Foundation

// Was das Terminal gerade zeigt, soll auch der Chat zeigen: Claude arbeitet, mit der Zeile, die auch im Terminal steht.
public enum TerminalStatus {
    // Arbeitszeile von Claude Code, z. B. „✶ Pollinating… (1m 54s · ↓ 824 tokens)“. Nil, wenn Claude nicht arbeitet.
    public static func arbeitsZeile(_ zeilen: [String]) -> String? {
        for z in zeilen.suffix(16).reversed() {
            let t = z.trimmingCharacters(in: .whitespaces)
            guard let erstes = t.unicodeScalars.first, !erstes.properties.isAlphabetic, erstes.value > 0x20, !t.hasPrefix("─") else { continue }
            let rest = t.dropFirst().trimmingCharacters(in: .whitespaces)
            // „Wort…“ und die Laufzeit in Klammern
            guard let punkte = rest.range(of: "…"), rest[rest.startIndex..<punkte.lowerBound].allSatisfy({ $0.isLetter || $0 == "-" }),
                  !rest[rest.startIndex..<punkte.lowerBound].isEmpty,
                  rest[punkte.upperBound...].range(of: #"\(\s*(\d+m\s*)?\d+s"#, options: .regularExpression) != nil else { continue }
            return String(rest)
        }
        return nil
    }
}
