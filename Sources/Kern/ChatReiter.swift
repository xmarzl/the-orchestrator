import Foundation

// Reiter in einer Chat-Session: dieselbe Leiste wie bei Terminal-Sessions (Chat | Befehle | Agents | Log | Terminal).
// Chat zeigt den Chat (ChatSitzungAnsicht), Befehle, Agents und Log die Listen aus dem Verlauf (Mitschrift, ReiterInhalt),
// Terminal holt die Session ins Terminal. Einbau ins Fenster: Leitstand/ChatWechsel.swift.
public enum ChatReiter {
    // true = der Chat steht unter der Leiste. Im Reiter Terminal bleibt er stehen, bis der Wechsel ins Terminal fertig ist.
    public static func zeigtChat(_ r: Reiter) -> Bool { r == .chat || r == .terminal }
}

// Wechsel einer Chat-Session ins Terminal über den Reiter Terminal. Der Wechsel schließt den Chat-Prozess:
// arbeitet Claude, wartet er deshalb bis zum Ende der Antwort, auch eingereihter Nachrichten.
// Ein anderer Reiter, eine andere Session oder die Übersicht heben einen wartenden Wechsel auf.
public struct TerminalWechsel: Equatable {
    public enum Schritt: Equatable { case jetzt, warten, nichts }
    public private(set) var vorgemerkt: String? = nil   // Session, deren Wechsel auf das Ende der Antwort wartet

    public init() {}

    // Der Nutzer wählt in der Chat-Session `session` den Reiter `r`.
    public mutating func gewaehlt(_ r: Reiter, session: String, arbeitet: Bool) -> Schritt {
        vorgemerkt = nil
        guard r == .terminal else { return .nichts }
        guard arbeitet else { return .jetzt }
        vorgemerkt = session
        return .warten
    }

    // Im Takt, solange ein Wechsel wartet. gezeigt: Session im Fenster (nil = Übersicht). arbeitet: nil = kein Chat mehr.
    public mutating func pruefen(gezeigt: String?, reiter: Reiter, arbeitet: Bool?) -> Schritt {
        guard let v = vorgemerkt else { return .nichts }
        guard gezeigt == v, reiter == .terminal, let arbeitet else {
            vorgemerkt = nil
            return .nichts
        }
        if arbeitet { return .warten }
        vorgemerkt = nil
        return .jetzt
    }
}
