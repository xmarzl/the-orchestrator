import AppKit
import SwiftUI
import Kern

// Selbsttest Reiter in der Chat-Session (Kern/ChatReiter.swift), nur erfundene Daten, kein claude:
// welcher Reiter den Chat und welcher die Liste zeigt, Wechsel ins Terminal sofort oder erst nach dem Ende der Antwort,
// Aufheben durch anderen Reiter, andere Session, Übersicht. Dazu ein Bild: Reiterleiste über dem Chat ohne eigene Kopfzeile.
@MainActor
func reiterChatSelbsttest() {
    var geprueft = 0
    var fehler = 0
    func ok(_ b: Bool, _ was: String) {
        geprueft += 1
        if !b { fehler += 1; print("FEHLER Reiter im Chat: \(was)") }
    }

    // Fläche unter der Leiste
    ok(ChatReiter.zeigtChat(.chat) && ChatReiter.zeigtChat(.terminal), "Chat und Terminal (bis zum Wechsel) zeigen den Chat")
    ok([Reiter.befehle, .agents, .log].allSatisfy { !ChatReiter.zeigtChat($0) }, "Befehle, Agents, Log zeigen die Liste aus dem Verlauf")
    ok(Reiter.allCases == [.chat, .befehle, .agents, .log, .terminal], "alle fünf Reiter in fester Reihenfolge")

    // Claude frei: sofort
    var w = TerminalWechsel()
    ok(w.gewaehlt(.terminal, session: "s1", arbeitet: false) == .jetzt && w.vorgemerkt == nil, "frei: Wechsel sofort")
    ok(w.gewaehlt(.befehle, session: "s1", arbeitet: true) == .nichts && w.vorgemerkt == nil, "anderer Reiter: kein Wechsel")

    // Claude arbeitet: warten bis zum Ende der Antwort
    ok(w.gewaehlt(.terminal, session: "s1", arbeitet: true) == .warten && w.vorgemerkt == "s1", "arbeitet: vorgemerkt")
    ok(w.pruefen(gezeigt: "s1", reiter: .terminal, arbeitet: true) == .warten && w.vorgemerkt == "s1", "arbeitet weiter: wartet weiter")
    ok(w.pruefen(gezeigt: "s1", reiter: .terminal, arbeitet: false) == .jetzt && w.vorgemerkt == nil, "Antwort fertig: Wechsel jetzt")
    ok(w.pruefen(gezeigt: "s1", reiter: .terminal, arbeitet: false) == .nichts, "nur einmal")

    // Aufheben
    _ = w.gewaehlt(.terminal, session: "s1", arbeitet: true)
    ok(w.gewaehlt(.chat, session: "s1", arbeitet: true) == .nichts && w.vorgemerkt == nil, "Reiter Chat hebt den Wechsel auf")
    ok(w.pruefen(gezeigt: "s1", reiter: .chat, arbeitet: false) == .nichts, "aufgehoben: kein Wechsel nach dem Ende")
    _ = w.gewaehlt(.terminal, session: "s1", arbeitet: true)
    ok(w.pruefen(gezeigt: "s1", reiter: .log, arbeitet: true) == .nichts && w.vorgemerkt == nil, "Reiter gewechselt während des Wartens")
    _ = w.gewaehlt(.terminal, session: "s1", arbeitet: true)
    ok(w.pruefen(gezeigt: "s2", reiter: .terminal, arbeitet: false) == .nichts && w.vorgemerkt == nil, "andere Session: kein Wechsel")
    _ = w.gewaehlt(.terminal, session: "s1", arbeitet: true)
    ok(w.pruefen(gezeigt: nil, reiter: .terminal, arbeitet: false) == .nichts && w.vorgemerkt == nil, "Übersicht: kein Wechsel")
    _ = w.gewaehlt(.terminal, session: "s1", arbeitet: true)
    ok(w.pruefen(gezeigt: "s1", reiter: .terminal, arbeitet: nil) == .nichts && w.vorgemerkt == nil, "Chat weg: kein Wechsel")

    // Bild: Reiterleiste über dem Chat, Reiter Chat aktiv, keine eigene Kopfzeile mit Name und Modell.
    let m = ChatModell(ordner: "/tmp/beispiel", name: "Beispiel-Session", starten: false)
    func z(_ o: [String: Any]) -> String { String(decoding: (try? JSONSerialization.data(withJSONObject: o)) ?? Data(), as: UTF8.self) }
    m.einspielen(z(["type": "system", "subtype": "init", "session_id": "s1", "model": "claude-haiku-5-5", "permissionMode": "default"]))
    m.einspielen(z(["type": "assistant", "message": ["id": "m1", "model": "claude-haiku-5-5",
                                                    "content": [["type": "text", "text": "Ich sehe mir das **Formular** an."]]], "session_id": "s1"]))
    m.einspielen(z(["type": "assistant", "message": ["id": "m2", "model": "claude-haiku-5-5",
                                                    "content": [["type": "tool_use", "id": "toolu_1", "name": "Bash",
                                                                 "input": ["command": "ls src/login", "description": "Login-Dateien auflisten"]]]], "session_id": "s1"]))
    m.einspielen(z(["type": "user", "message": ["role": "user", "content": [["type": "tool_result", "tool_use_id": "toolu_1", "content": "Formular.tsx\nFormular.test.tsx"]]]]))
    m.einspielen(z(["type": "assistant", "message": ["id": "m3", "model": "claude-haiku-5-5",
                                                    "content": [["type": "text", "text": "Zwei Dateien: das Formular und sein Test."]]], "session_id": "s1"]))
    m.einspielen(z(["type": "result", "subtype": "success", "is_error": false, "result": "ok"]))
    let reiter = ReiterZustand()
    reiter.waehlen(.chat)
    ok(reiter.aktiv == .chat, "Reiter Chat aktiv")
    png(VStack(spacing: 0) {
        ReiterLeiste(reiter, Mitschrift())
        ChatSitzungAnsicht(m, mitKopf: false)
    }.background(Color.white), 1000, 560, "chat-reiter")

    print("Selbsttest Reiter im Chat \(geprueft - fehler)/\(geprueft) \(fehler == 0 ? "grün" : "ROT")")
    if fehler > 0 { exit(1) }
}
