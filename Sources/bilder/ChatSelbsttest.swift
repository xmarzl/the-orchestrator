import AppKit
import SwiftUI
import Kern

// Selbsttest der Chat-Ansicht mit erfundenen Zeilen (kein claude, keine echten Pfade) und drei Bildern.
// Prüft: Subagent-Zuordnung, MCP-Ergebnis als Array, Berechtigungskarte (auch zwei gleiche Fragen hintereinander),
// Kontext aus usage, Hook ohne Ausgabe bleibt unsichtbar, Einstellung Standard aus, Umschalter.
@MainActor
func chatSelbsttest(_ ziel: String) {
    var geprueft = 0
    var fehler = 0
    func ok(_ b: Bool, _ was: String) {
        geprueft += 1
        if !b { fehler += 1; print("FEHLER Chat: \(was)") }
    }
    func z(_ o: [String: Any]) -> String { String(decoding: (try? JSONSerialization.data(withJSONObject: o)) ?? Data(), as: UTF8.self) }
    func assistent(_ bloecke: [[String: Any]], parent: String? = nil, usage: [String: Any]? = nil) -> String {
        var msg: [String: Any] = ["id": "m\(bloecke.count)\(parent ?? "")", "model": "claude-haiku-5-5", "content": bloecke]
        if let usage { msg["usage"] = usage }
        return z(["type": "assistant", "message": msg, "parent_tool_use_id": parent as Any? ?? NSNull(), "session_id": "s1"])
    }
    func ergebnis(_ id: String, _ inhalt: Any, parent: String? = nil) -> String {
        z(["type": "user", "message": ["role": "user", "content": [["type": "tool_result", "tool_use_id": id, "content": inhalt]]],
           "parent_tool_use_id": parent as Any? ?? NSNull()])
    }
    func frage(_ id: String, _ befehl: String, vorschlaege: Bool) -> String {
        var req: [String: Any] = ["subtype": "can_use_tool", "tool_name": "Bash", "display_name": "Bash",
                                  "input": ["command": befehl, "description": "Datei anlegen"], "tool_use_id": "toolu_\(id)",
                                  "description": "Datei anlegen"]
        if vorschlaege {
            req["permission_suggestions"] = [["type": "addRules", "rules": [["toolName": "Bash", "ruleContent": befehl]],
                                              "behavior": "allow", "destination": "localSettings"]]
        }
        return z(["type": "control_request", "request_id": id, "request": req])
    }

    let m = ChatModell(ordner: "/tmp/beispiel", name: "Beispiel-Session", starten: false)
    let zeilen = [
        z(["type": "system", "subtype": "init", "session_id": "s1", "model": "claude-haiku-5-5", "permissionMode": "default"]),
        z(["type": "system", "subtype": "hook_response", "hook_name": "start", "hook_event": "SessionStart", "output": ""]),
        z(["type": "system", "subtype": "hook_response", "hook_name": "prompt", "hook_event": "UserPromptSubmit", "output": "Format-Anker"]),
        assistent([["type": "text", "text": "Ich **liste** den Ordner und rechne.\n\n- Punkt eins\n- Punkt zwei"]],
                  usage: ["input_tokens": 1000, "cache_read_input_tokens": 8000, "cache_creation_input_tokens": 1000]),
        assistent([["type": "tool_use", "id": "toolu_A", "name": "Agent",
                    "input": ["description": "Ordner auflisten", "subagent_type": "general-purpose", "prompt": "ls"]]]),
        assistent([["type": "tool_use", "id": "toolu_S", "name": "Bash", "input": ["command": "ls /tmp/beispiel", "description": "Liste"]]], parent: "toolu_A"),
        ergebnis("toolu_S", "a.txt\nb.txt", parent: "toolu_A"),
        ergebnis("toolu_A", [["type": "text", "text": "Zwei Dateien"]]),
        assistent([["type": "tool_use", "id": "toolu_M", "name": "mcp__pruef__addiere", "input": ["a": 2, "b": 3]]]),
        ergebnis("toolu_M", [["type": "text", "text": "Summe: 5"]]),
        frage("r1", "touch /tmp/beispiel/x", vorschlaege: true),
    ]
    for l in zeilen { m.einspielen(l) }

    ok(m.eintraege.first { $0.art == .claude }?.zwischen == true, "Text vor einem Werkzeugaufruf ist eine Zwischennachricht")
    let agent = m.eintraege.first { $0.art == .tool && $0.toolId == "toolu_A" }
    ok(agent?.kinder.count == 1, "Subagent hat genau 1 Kind (parent_tool_use_id)")
    ok(!m.eintraege.contains { $0.toolId == "toolu_S" }, "Subagent-Aufruf steht nicht in der Hauptliste")
    let mcp = m.eintraege.first { $0.toolId == "toolu_M" }
    ok(mcp?.befehl?.ergebnis?.contains("Summe: 5") == true, "MCP-Ergebnis als Array gelesen")
    ok(!m.eintraege.contains { $0.art == .hook && $0.text == "start" }, "Hook ohne Ausgabe bleibt unsichtbar")
    ok(m.eintraege.contains { $0.art == .hook && $0.text == "prompt" }, "Hook mit Ausgabe sichtbar")
    ok(m.dialog.dialog?.optionen.map(\.text) == ["Ja", "Ja, immer", "Nein"], "Karte hat Ja, Ja immer, Nein")
    ok(m.kopf.modell == "claude-haiku-5-5", "Modell aus init")

    // Karte beantworten (ohne Prozess: die Antwort geht ins Leere), zweite gleiche Frage muss wieder sichtbar werden (F7).
    if let o = m.dialog.dialog?.optionen.first { m.dialog.waehlen(o) }
    ok(m.dialog.dialog == nil, "Karte weg nach Antwort")
    m.einspielen(frage("r2", "touch /tmp/beispiel/x", vorschlaege: true))
    ok(m.dialog.dialog != nil, "Zweite gleiche Frage erscheint wieder (F7)")
    if let o = m.dialog.dialog?.optionen.last { m.dialog.waehlen(o) }
    m.einspielen(frage("r3", "rm /tmp/beispiel/x", vorschlaege: false))
    ok(m.dialog.dialog?.optionen.map(\.text) == ["Ja", "Nein"], "Ohne Vorschläge kein Ja immer")
    if let o = m.dialog.dialog?.optionen.first { m.dialog.waehlen(o) }

    // Kontext: (1000 + 8000 + 1000) / 200000 = 5 %
    m.einspielen(z(["type": "result", "subtype": "success", "is_error": false, "result": "fertig",
                    "usage": ["input_tokens": 1], "modelUsage": ["claude-haiku-5-5": ["contextWindow": 200000]]]))
    ok(m.kopf.kontext == 5, "Kontext 5 % aus usage und contextWindow (ist \(m.kopf.kontext))")
    ok(!m.arbeitet, "Nach result arbeitet nichts mehr")

    // Zurückspulen: nur die letzte Nachricht geht auf einmal, ältere Schritt für Schritt von hinten.
    func fertig() { m.einspielen(z(["type": "result", "subtype": "success", "is_error": false, "result": "ok"])) }
    func rewindAntwort(_ id: Int, ok antwort: Bool, grund: String = "", prefill: String = "") {
        var inner: [String: Any] = ["rewound": antwort]
        if !grund.isEmpty { inner["reason"] = grund }
        if !prefill.isEmpty { inner["prefillText"] = prefill }
        m.einspielen(z(["type": "control_response", "response": ["subtype": "success", "request_id": "rw-\(id)", "response": inner]]))
    }
    let vorher = m.eintraege.count
    m.befehl("Eins"); fertig()
    m.befehl("Zwei"); fertig()
    m.befehl("Drei"); fertig()
    let nutzer = m.eintraege.filter { $0.art == .nutzer }
    ok(nutzer.count == 3 && nutzer.allSatisfy { $0.uuid != nil }, "Nutzernachrichten tragen eine uuid")
    ok(m.kannZurueckspulen(nutzer[0]) && !m.arbeitet, "Zurückspulen möglich, wenn Claude frei ist")
    m.zurueckspulen(zu: nutzer[0].id)
    ok(m.arbeitet, "Während des Zurückspulens gesperrt")
    rewindAntwort(nutzer[2].id, ok: true, prefill: "Drei")
    ok(!m.eintraege.contains { $0.text == "Drei" } && m.eintraege.contains { $0.text == "Zwei" }, "Erster Schritt entfernt nur die letzte Nachricht")
    rewindAntwort(nutzer[1].id, ok: true, prefill: "Zwei")
    rewindAntwort(nutzer[0].id, ok: true, prefill: "Eins")
    ok(!m.arbeitet && m.eintraege.count == vorher, "Nach 3 Schritten steht der Stand vor \"Eins\" (\(m.eintraege.count) statt \(vorher))")
    ok(m.eingabe.text == "Eins", "Text der Ziel-Nachricht steht wieder im Eingabefeld (ist \(m.eingabe.text))")
    // Ablehnung: kein Umbau, Hinweis, wieder frei.
    m.befehl("Vier"); fertig()
    let vier = m.eintraege.first { $0.text == "Vier" }!
    m.zurueckspulen(zu: vier.id)
    rewindAntwort(vier.id, ok: false, grund: "stale_target")
    ok(!m.arbeitet && m.eintraege.contains { $0.text == "Vier" } && m.eintraege.last?.text.contains("stale_target") == true, "Ablehnung lässt den Verlauf stehen und meldet den Grund")

    // Einstellung Standard aus, Umschalter nur bei AN oder im Chat (E4).
    let d = UserDefaults(suiteName: "chat-selbsttest-\(UUID().uuidString)")!
    ok(AppEinstellungen(defaults: d, umgebung: [:]).chatAnsicht == false, "Einstellung Chat-Ansicht Standard AUS")
    ok(AppEinstellungen(defaults: d, umgebung: ["LEITSTAND_CHAT": "1"]).chatAnsicht == true, "LEITSTAND_CHAT=1 schaltet an")

    // Bilder: Liste mit Subagent und MCP, offene Karte, Kopf-Umschalter.
    m.einspielen(frage("r4", "touch /tmp/beispiel/y", vorschlaege: true))
    png(ChatSitzungAnsicht(m).background(Color.white), 1000, 720, "chat-ansicht")
    let s = Sitzung(fenster: "selbsttest", ordner: "/tmp/beispiel", sessionID: "s1")
    let an = AppEinstellungen(defaults: d, umgebung: ["LEITSTAND_CHAT": "1"])
    s.ansicht = "chat"
    png(AnsichtUmschalter(s, an).padding(12).background(Color.white), 260, 56, "kopf-umschalter")
    let k = ChatModell(ordner: "/tmp/beispiel", name: "Beispiel-Session", starten: false)
    for l in [zeilen[0], zeilen[3], frage("k1", "touch /tmp/beispiel/x", vorschlaege: true)] { k.einspielen(l) }
    png(ChatSitzungAnsicht(k).background(Color.white), 1000, 520, "chat-karte")

    print("Selbsttest Chat \(geprueft - fehler)/\(geprueft) \(fehler == 0 ? "grün" : "ROT")")
    if fehler > 0 { exit(1) }
}
