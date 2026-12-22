import Foundation

// Was das Terminal gerade zeigt, soll auch der Chat zeigen: Claude arbeitet, mit der Zeile, die auch im Terminal steht.
public enum TerminalStatus {
    // Randlinie von Claudes Eingabe: „──────── Name ─“ oder nur „────────“. Ein langer Name in der Linie (wie
    // „tool-the-orchestrator - _ - Chat-Ansicht ohne Terminal bauen“) senkt den Anteil an „─“ unter 60 %, die Linie gilt trotzdem.
    public static func istRand(_ z: String) -> Bool {
        let s = z.trimmingCharacters(in: .whitespaces)
        guard s.count >= 20 else { return false }
        if s.range(of: "^─{3,}(?: .+ ─+)?$", options: .regularExpression) != nil { return true }
        return Double(s.filter { $0 == "─" }.count) >= 0.6 * Double(s.count)
    }

    // Claudes Eingabebereich: die zwei untersten Randlinien (höchstens 30 Zeilen vom unteren Rand), direkt unter der oberen
    // eine Zeile mit „❯“ oder „>“, die keine nummerierte Auswahl ist. Die Agents-Ansicht prüft das nicht, siehe agentsMarke.
    public static func eingabeRahmen(_ zeilen: [String]) -> (oben: Int, unten: Int)? {
        let n = zeilen.count
        var raender: [Int] = []
        var r = n - 1
        while r >= max(0, n - 30) {
            if istRand(zeilen[r]) {
                raender.append(r)
                if raender.count == 2 { break }
            }
            r -= 1
        }
        guard raender.count == 2, raender[0] - raender[1] >= 2 else { return nil }
        let zeile = (raender[1] + 1 < n ? zeilen[raender[1] + 1] : "").trimmingCharacters(in: .whitespaces)
        guard zeile.hasPrefix("❯") || zeile.hasPrefix(">") else { return nil }
        let rest = zeile.dropFirst().trimmingCharacters(in: .whitespaces)
        if rest.range(of: "^\\d+\\.", options: .regularExpression) != nil { return nil }
        return (raender[1], raender[0])
    }

    // Claudes Agents-Ansicht (Liste aller Hintergrund-Sessions): Zeile mit ihrem Platzhalter oder ihrer Fußzeile unter den
    // letzten 6 Zeilen. Gibt die unterste solche Zeile zurück.
    public static func agentsMarke(_ zeilen: [String]) -> Int? {
        for r in stride(from: zeilen.count - 1, through: max(0, zeilen.count - 6), by: -1) {
            let z = zeilen[r]
            if z.contains("describe a task for a new session") || (z.contains("enter to return") && z.contains("space to reply")) { return r }
        }
        return nil
    }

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
