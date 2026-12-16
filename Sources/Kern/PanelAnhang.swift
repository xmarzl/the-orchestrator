import Foundation

// Die App hängt Panel-Rückmeldungen als JSON an die Nachricht (Eingabe.swift). Im Chat steht dieser Teil eingeklappt unter der Blase.
public enum PanelAnhang {
    static let marke = "Rückmeldungen aus dem Panel (JSON):"

    // text = Nachricht ohne Anhang, json = der JSON-Block ohne Marke und Zaun, nil = kein Anhang.
    public static func trennen(_ t: String) -> (text: String, json: String?) {
        guard let r = t.range(of: marke) else { return (t, nil) }
        let text = String(t[..<r.lowerBound]).trimmingCharacters(in: .whitespacesAndNewlines)
        var rest = String(t[r.upperBound...]).trimmingCharacters(in: .whitespacesAndNewlines)
        if rest.hasPrefix("```json") { rest = String(rest.dropFirst(7)) }
        else if rest.hasPrefix("```") { rest = String(rest.dropFirst(3)) }
        if rest.hasSuffix("```") { rest = String(rest.dropLast(3)) }
        rest = rest.trimmingCharacters(in: .whitespacesAndNewlines)
        return (text, rest.isEmpty ? nil : rest)
    }

    // Anzahl der Rückmeldungen im JSON-Array, sonst 0.
    public static func anzahl(_ json: String) -> Int {
        ((try? JSONSerialization.jsonObject(with: Data(json.utf8))) as? [Any])?.count ?? 0
    }
}
