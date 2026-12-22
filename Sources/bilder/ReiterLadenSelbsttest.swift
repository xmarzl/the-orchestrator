import Foundation
import Kern

// Selbsttest: Chat, Log, Befehle und Agents füllen sich über Mitschrift.laden, so wie das Fenster es jede Sekunde ruft.
// Bug 18.12.: Session im Terminal mit zwei Subagenten, die Reiter Chat, Agents und Log blieben leer.
// Ursache: Wechsel A -> B -> A, während noch für A gelesen wurde. Das Ergebnis wurde verworfen, der Leser hielt seinen Stand
// aber für gemeldet. Ohne neue Zeilen im Verlauf (Session wartet auf eine Freigabe) kam nie wieder etwas an.
// Nur erfundene IDs, Pfade und Zeilen in einem Temp-Ordner. Der Verlauf hat den Aufbau neuerer Claude-Code-Versionen
// (api-request, api-request-blob, call-started, queue-operation, attachment, tools-used, system informational …).
func reiterLadenSelbsttest() {
    var geprueft = 0
    func pruef(_ ok: Bool, _ was: String) { precondition(ok, "Reiter laden: " + was); geprueft += 1 }

    let fm = FileManager.default
    let tmp = NSTemporaryDirectory() + "reiter-laden-selbsttest-\(UUID().uuidString)"
    defer { try? fm.removeItem(atPath: tmp) }
    let projekte = "\(tmp)/projects"
    let cwd = "/tmp/beispiel-projekt"
    let ordner = "\(projekte)/\(Verlauf.ordnerName(cwd))"
    let a = "00000000-0000-4000-8000-00000000d0a1", b = "00000000-0000-4000-8000-00000000d0b2", n = "00000000-0000-4000-8000-00000000d0c3"
    let subagents = "\(ordner)/\(a)/subagents"
    try? fm.createDirectory(atPath: "\(subagents)/model-calls", withIntermediateDirectories: true)

    // MARK: Erfundene Zeilen
    func z(_ o: [String: Any]) -> String {
        String(decoding: try! JSONSerialization.data(withJSONObject: o, options: [.withoutEscapingSlashes]), as: UTF8.self) + "\n"
    }
    var sek = 0
    func zeit() -> String {
        sek += 7
        return String(format: "2026-12-09T10:%02d:%02d.000Z", sek / 60, sek % 60)
    }
    func roh(_ typ: String, _ id: String, _ zusatz: [String: Any] = [:]) -> String {
        z(zusatz.merging(["type": typ, "sessionId": id]) { $1 })
    }
    func anhang(_ art: String, _ id: String, _ zusatz: [String: Any] = [:], neben: Bool = false) -> String {
        z(["type": "attachment", "isSidechain": neben, "timestamp": zeit(), "sessionId": id, "uuid": UUID().uuidString.lowercased(),
           "attachment": zusatz.merging(["type": art]) { $1 }])
    }
    func nutzer(_ inhalt: Any, _ id: String, neben: Bool = false, zusatz: [String: Any] = [:]) -> String {
        z(zusatz.merging(["type": "user", "isSidechain": neben, "timestamp": zeit(), "sessionId": id, "uuid": UUID().uuidString.lowercased(),
                          "message": ["role": "user", "content": inhalt]]) { $1 })
    }
    var nachricht = 0
    func claude(_ bloecke: [[String: Any]], _ id: String, neben: Bool = false, gleiche: Bool = false) -> String {
        if !gleiche { nachricht += 1 }
        return bloecke.map { b in
            z(["type": "assistant", "isSidechain": neben, "timestamp": zeit(), "sessionId": id, "uuid": UUID().uuidString.lowercased(),
               "message": ["id": "msg_beispiel_\(nachricht)", "role": "assistant", "model": "claude-opus-5-5", "content": [b]]])
        }.joined()
    }
    func ergebnis(_ tid: String, _ text: String, _ id: String, neben: Bool = false) -> String {
        nutzer([["type": "tool_result", "tool_use_id": tid, "content": text]], id, neben: neben)
    }
    func werkzeug(_ tid: String, _ name: String, _ eingabe: [String: Any]) -> [String: Any] {
        ["type": "tool_use", "id": tid, "name": name, "input": eingabe]
    }
    let fuell = String(repeating: "Erfundener Hinweistext für den Selbsttest. ", count: 900)   // große Anhänge wie im echten Verlauf

    let titel = "beispiel-projekt - _ - Startseite überarbeiten"
    let prompt = "Bitte die Startseite des Beispielprojekts überarbeiten und zwei Entwürfe vergleichen."
    let t1 = "Ich lasse zwei Subagenten je einen Entwurf prüfen."
    let t2 = "Zwei Subagenten arbeiten im Hintergrund. Ich melde mich, sobald beide fertig sind."
    let t3 = "Beide Entwürfe laufen noch."
    var haupt = roh("custom-title", a, ["customTitle": titel]) + roh("agent-name", a, ["agentName": titel])
        + roh("session-owner", a, ["accountUuid": "00000000-0000-4000-8000-0000000000e1", "organizationUuid": "00000000-0000-4000-8000-0000000000e2", "via": "login"])
        + roh("api-request-route", a, ["provider": "anthropic", "credential": "login"])
        + roh("queue-operation", a, ["operation": "enqueue", "timestamp": zeit(), "content": prompt])
        + roh("queue-operation", a, ["operation": "dequeue", "timestamp": zeit()])
        + anhang("hook_success", a, ["hookName": "SessionStart:startup", "hookEvent": "SessionStart", "stdout": "ok", "exitCode": 0])
        + anhang("hook_additional_context", a, ["content": ["Erfundener Zusatzkontext"]])
        + nutzer(prompt, a, zusatz: ["promptId": "00000000-0000-4000-8000-0000000000f1", "entrypoint": "sdk-cli"])
        + anhang("environment", a, ["text": "Erfundene Umgebung"]) + anhang("output_style_instructions", a, ["content": fuell])
        + anhang("skill_listing", a, ["content": fuell + fuell]) + anhang("deferred_tools_delta", a, ["added": ["Beispiel"]])
        + roh("atis-latch", a, ["atis": ""])
        + roh("api-request-shape", a, ["timestamp": zeit(), "shapeHash": "beispiel", "shape": ["system": [["type": "text", "text": "Erfundener Systemtext"]]]])
        // Blob mit vollständigen Nachrichten im Inneren: zählt nie als eigene Zeile des Chats.
        + roh("api-request-blob", a, ["hash": "beispiel-1", "message": ["role": "user", "content": [
            ["type": "text", "text": "{\"type\":\"user\",\"message\":{\"role\":\"user\",\"content\":\"Blobtext, keine Nachricht\"}}"],
            ["type": "tool_result", "tool_use_id": "toolu_blob", "content": "\"type\":\"assistant\""]]]])
        + roh("api-request", a, ["id": "00000000-0000-4000-8000-0000000000f2", "timestamp": zeit(), "params": ["model": "claude-opus-5-5"]])
        + roh("last-prompt", a, ["leafUuid": "00000000-0000-4000-8000-0000000000f3"])
        + roh("call-started", a, ["timestamp": zeit(), "toolUseId": "toolu_beispiel_1", "name": "Bash", "input": ["command": "ls"]])
        + roh("tools-used", a, ["tools": ["Bash"]])
        + claude([["type": "thinking", "thinking": "", "signature": "beispiel"], werkzeug("toolu_beispiel_1", "Bash", ["command": "ls", "description": "Dateien zeigen"])], a)
        + ergebnis("toolu_beispiel_1", "index.html\nstil.css", a)
        + anhang("silent_turn_reminder", a, ["text": "Erfundene Erinnerung"])
        + claude([["type": "text", "text": t1],
                  werkzeug("toolu_beispiel_2", "Agent", ["description": "Entwurf A prüfen", "prompt": "Prüfe Entwurf A.", "run_in_background": true]),
                  werkzeug("toolu_beispiel_3", "Agent", ["description": "Entwurf B prüfen", "prompt": "Prüfe Entwurf B.", "run_in_background": true])], a)
        + ergebnis("toolu_beispiel_2", "Async agent launched successfully.", a) + ergebnis("toolu_beispiel_3", "Async agent launched successfully.", a)
        + claude([["type": "text", "text": t2]], a)
        + nutzer("Stop hook feedback:\nErfundener Hinweis eines Hooks", a, zusatz: ["isMeta": true])
        + anhang("hook_blocking_error", a, ["hookName": "Stop", "blockingError": "Erfundener Hinweis"])
        + z(["type": "system", "subtype": "stop_hook_summary", "timestamp": zeit(), "sessionId": a, "hookCount": 1])
        + claude([["type": "text", "text": t3]], a)
        + z(["type": "system", "subtype": "stop_hook_summary", "timestamp": zeit(), "sessionId": a, "hookCount": 1])
        + roh("cost-state", a, ["totalCostUSD": 0.5, "totalDuration": 1000])
        // Fortgesetzt (claude --bg --resume): Meldungen der Subagenten, dann wartet die Session auf eine Freigabe.
        + roh("queue-operation", a, ["operation": "enqueue", "timestamp": zeit(), "content": "<task-notification>\n<task-id>abeispiel1</task-id>\n</task-notification>"])
        + roh("queue-operation", a, ["operation": "dequeue", "timestamp": zeit()])
        + nutzer("<task-notification>\n<task-id>abeispiel1</task-id>\n<status>running</status>\n</task-notification>", a,
                 zusatz: ["origin": ["kind": "task-notification"], "promptSource": "system"])
        + z(["type": "system", "subtype": "informational", "level": "notice", "timestamp": zeit(), "sessionId": a, "isMeta": false,
             "content": "beispiel-plugin: The PreToolUse hook's ask stands over beispiel-mod's answer on this Write call"])
        + roh("tools-used", a, ["tools": ["Write"]])
    fm.createFile(atPath: "\(ordner)/\(a).jsonl", contents: Data(haupt.utf8))
    func rundeEnde(_ id: String) -> String { z(["type": "system", "subtype": "turn_duration", "durationMs": 4000, "timestamp": zeit(), "sessionId": id]) }
    fm.createFile(atPath: "\(ordner)/\(b).jsonl", contents: Data((nutzer("Kurze Frage zu B", b) + claude([["type": "text", "text": "Antwort B"]], b) + rundeEnde(b)).utf8))

    // Zwei Subagenten im Hintergrund, mit meta.json wie Claude Code sie schreibt.
    func agentSchreiben(_ aid: String, _ beschreibung: String, _ zeilen: String) {
        fm.createFile(atPath: "\(subagents)/agent-\(aid).jsonl", contents: Data(zeilen.utf8))
        let meta: [String: Any] = ["agentType": "general-purpose", "isBuiltIn": true, "description": beschreibung, "model": "claude-opus-5-5",
                                   "requestShape": "background", "spawnDepth": 1]
        fm.createFile(atPath: "\(subagents)/agent-\(aid).meta.json", contents: try! JSONSerialization.data(withJSONObject: meta))
    }
    agentSchreiben("abeispiel1", "Entwurf A prüfen", nutzer("Prüfe Entwurf A.", a, neben: true)
        + claude([werkzeug("toolu_neben_1", "Bash", ["command": "wc -l entwurf-a.html", "description": "Zeilen zählen"])], a, neben: true)
        + ergebnis("toolu_neben_1", "120 entwurf-a.html", a, neben: true)
        + claude([["type": "text", "text": "Entwurf A hat 120 Zeilen."]], a, neben: true))
    agentSchreiben("abeispiel2", "Entwurf B prüfen", nutzer("Prüfe Entwurf B.", a, neben: true)
        + claude([werkzeug("toolu_neben_2", "Write", ["file_path": "/tmp/beispiel-projekt/entwurf-b.html", "content": "<p>B</p>"])], a, neben: true))
    fm.createFile(atPath: "\(subagents)/model-calls/beispiel.json", contents: Data("{}".utf8))

    // MARK: Leser direkt: die neueren Zeilentypen stören nicht
    let d = MitschriftDatei(pfad: "\(ordner)/\(a).jsonl")
    d.nachladen()
    pruef(d.leser.chat.map(\.text) == [prompt, t1, t2, t3], "Chat aus dem Verlauf: \(d.leser.chat.map { $0.text.prefix(20) })")
    pruef(d.leser.log.count == 4 && d.leser.befehle.map(\.werkzeug) == ["Bash", "Agent", "Agent"],
          "Log und Befehle: \(d.leser.log.count) \(d.leser.befehle.map(\.werkzeug))")

    // Wie das Fenster: laden jede Runde, dazwischen läuft die Hauptschleife (dort kommt das Ergebnis an).
    @discardableResult
    func pumpen(_ m: Mitschrift, _ id: String, _ o: String, frist: TimeInterval, bis: () -> Bool) -> Bool {
        let ende = Date().addingTimeInterval(frist)
        while Date() < ende {
            m.laden(sessionID: id, ordner: o)
            if bis() { return true }
            RunLoop.main.run(until: Date().addingTimeInterval(0.05))
        }
        return bis()
    }
    func voll(_ m: Mitschrift) -> Bool { m.chat.count == 4 && m.log.count == 4 && m.befehle.count == 3 && m.agents.count == 2 }
    func stand(_ m: Mitschrift) -> String { "chat=\(m.chat.count) log=\(m.log.count) befehle=\(m.befehle.count) agents=\(m.agents.count)" }

    // MARK: Fortsetzen und attach: der Verlauf liegt schon da
    let m = Mitschrift(basis: projekte)
    pruef(pumpen(m, a, cwd, frist: 10) { voll(m) }, "Fortsetzen: Reiter gefüllt (\(stand(m)))")
    pruef(Set(m.agents.map(\.beschreibung)) == ["Entwurf A prüfen", "Entwurf B prüfen"] && m.agents.allSatisfy { $0.modell == "Opus 5.5" },
          "Agents mit Beschreibung und Modell: \(m.agents.map(\.beschreibung))")

    // MARK: Der Fehlerfall: A -> B -> A, während das erste Lesen für A noch läuft
    // Ohne Hauptschleife dazwischen kann das Ergebnis für A erst nach beiden Wechseln ankommen: es wird sicher verworfen.
    let m2 = Mitschrift(basis: projekte)
    m2.laden(sessionID: a, ordner: cwd)
    m2.laden(sessionID: b, ordner: cwd)
    m2.laden(sessionID: a, ordner: cwd)
    pruef(m2.chat.isEmpty && m2.agents.isEmpty, "nach dem Wechsel zuerst leer")
    pruef(pumpen(m2, a, cwd, frist: 10) { voll(m2) }, "A -> B -> A: Chat, Log, Befehle und Agents wieder gefüllt (\(stand(m2)))")
    // Und gefüllt bleiben, auch wenn keine neue Zeile kommt.
    pumpen(m2, a, cwd, frist: 0.5) { false }
    pruef(voll(m2), "bleibt gefüllt ohne neue Zeilen (\(stand(m2)))")

    // Normaler Wechsel zu B und zurück, jeweils nach dem Lesen.
    pruef(pumpen(m2, b, cwd, frist: 10) { m2.chat.map(\.text) == ["Kurze Frage zu B", "Antwort B"] && m2.agents.isEmpty }, "Wechsel zu B zeigt B (\(stand(m2)))")
    pruef(pumpen(m2, a, cwd, frist: 10) { voll(m2) }, "zurück zu A zeigt A (\(stand(m2)))")

    // MARK: Falscher oder leerer Ordner (Fenster kennt die cwd nicht): Suche über alle Projektordner
    let m3 = Mitschrift(basis: projekte)
    pruef(pumpen(m3, a, "/tmp/anderer-ordner", frist: 10) { voll(m3) }, "anderer Ordner: gefunden (\(stand(m3)))")
    let m3b = Mitschrift(basis: projekte)
    pruef(pumpen(m3b, a, "", frist: 10) { voll(m3b) }, "leerer Ordner: gefunden (\(stand(m3b)))")

    // MARK: Neue Session: der Verlauf entsteht erst mit der ersten Nachricht
    let m4 = Mitschrift(basis: projekte)
    pumpen(m4, n, cwd, frist: 0.3) { false }
    pruef(m4.chat.isEmpty && m4.sitzungID == n, "neue Session ohne Verlauf: leer")
    fm.createFile(atPath: "\(ordner)/\(n).jsonl", contents: Data((roh("custom-title", n, ["customTitle": "beispiel-projekt - _ - Neu"])
        + nutzer("Hallo neue Session", n) + claude([["type": "text", "text": "Hallo zurück"]], n) + rundeEnde(n)).utf8))
    pruef(pumpen(m4, n, cwd, frist: 10) { m4.chat.map(\.text) == ["Hallo neue Session", "Hallo zurück"] }, "neue Session: Verlauf erscheint (\(stand(m4)))")

    // MARK: Session läuft nach dem Fortsetzen weiter (Waise beendet, claude --bg --resume, attach): neue Zeilen kommen an
    let h = FileHandle(forWritingAtPath: "\(ordner)/\(a).jsonl")!
    _ = try? h.seekToEnd()
    h.write(Data((roh("queue-operation", a, ["operation": "enqueue", "timestamp": zeit(), "content": "<task-notification>\n<task-id>abeispiel2</task-id>\n</task-notification>"])
        + nutzer("<task-notification>\n<task-id>abeispiel2</task-id>\n<status>completed</status>\n</task-notification>", a,
                 zusatz: ["origin": ["kind": "task-notification"]])
        + claude([["type": "text", "text": "Fertig: Entwurf A wird übernommen."]], a)
        + z(["type": "system", "subtype": "stop_hook_summary", "timestamp": zeit(), "sessionId": a, "hookCount": 1])).utf8))
    try? h.close()
    pruef(pumpen(m2, a, cwd, frist: 10) { m2.chat.last?.text == "Fertig: Entwurf A wird übernommen." && m2.chat.count == 5 },
          "neue Antwort nach dem Fortsetzen erscheint (\(stand(m2)))")

    print("Selbsttest Reiter laden \(geprueft)/\(geprueft) grün")
}
