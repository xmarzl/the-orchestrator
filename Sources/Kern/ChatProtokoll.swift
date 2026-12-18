import Foundation

// Claude als Prozess mit stream-json statt Terminal-Emulation.
// Eine Zeile NDJSON je Nachricht, in beide Richtungen.
// Belege: docs/spike-chat-ansicht/protokoll.md, docs/chat-ansicht/protokoll-klaerung.md.

// Berechtigungsfrage von Claude (control_request can_use_tool).
public struct ChatFrage: Identifiable {
    public let id: String                      // request_id
    public let tool: String                    // tool_name, bei MCP mcp__<server>__<tool>
    public let beschreibung: String
    public let input: [String: Any]            // geht bei „Ja“ unverändert als updatedInput zurück
    public let toolUseId: String
    public let anzeigeName: String             // display_name, sonst tool_name
    public let server: String?                 // mcp_server.name
    public let vorschlaege: [[String: Any]]    // permission_suggestions, für „Ja, immer“ unverändert zurück
    public var inputText: String { ChatProtokoll.json(input) }
}

public enum ChatEntscheidung {
    case ja
    case jaImmer          // allow mit updatedPermissions = permission_suggestions
    case nein(String)     // deny, Text geht als tool_result an Claude
}

// Bild für die user-Nachricht (image/base64). Umwandeln und Größe prüft der Aufrufer.
public struct ChatBild {
    public let medienTyp: String   // image/png, image/jpeg, image/gif, image/webp
    public let daten: Data
    public init(medienTyp: String, daten: Data) { self.medienTyp = medienTyp; self.daten = daten }
}

public enum ChatEreignis {
    case start(sessionId: String, modell: String, modus: String, befehle: [String])
    case text(String, parent: String?)
    case toolAufruf(id: String, name: String, input: String, parent: String?)
    case toolErgebnis(id: String, text: String, fehler: Bool, parent: String?)
    case frage(ChatFrage)
    case abgelehnt(tool: String, grund: String)      // system/permission_denied, ohne Frage
    case kontext(prozent: Int)                       // -1 = unbekannt (Fenster erst nach dem ersten result)
    case rateLimit(fuenfStunden: Int?, sieben: Int?) // Prozent aus rate_limit_event
    case hook(name: String, event: String, ausgabe: String, exitCode: Int?)
    case aufgabe(toolId: String, typ: String, status: String)   // system/task_*
    case unterbrochen
    case rewind(id: String, ok: Bool, grund: String, prefill: String)   // Antwort auf rewind_conversation
    case frageZurueck(id: String)                    // control_cancel_request: offene Frage verfällt
    case ergebnis(fehler: Bool, text: String)
    case stoerung(String)                            // stderr
    case ende(Int32)
}

public final class ChatProtokoll {
    public let ordner: String
    public private(set) var sessionId: String?
    // Callback kommt auf einem Hintergrund-Thread. Zugriff über Sperre, weil schliessen() ihn
    // vom Main-Thread löst, während die Lese-Threads noch melden.
    public var ereignis: ((ChatEreignis) -> Void)? {
        get { sperre.lock(); defer { sperre.unlock() }; return _ereignis }
        set { sperre.lock(); _ereignis = newValue; sperre.unlock() }
    }
    private var _ereignis: ((ChatEreignis) -> Void)?
    private let sperre = NSLock()
    private func melden(_ e: ChatEreignis) { ereignis?(e) }

    private let prozess = Process()
    private let resume: String?
    private let ein = Pipe(), aus = Pipe(), fehler = Pipe()
    private let schreiben = DispatchQueue(label: "chatprotokoll.schreiben")
    private var kontextFenster: Int?                // aus result.modelUsage[<modell>].contextWindow
    private var kontextTokens: Int?                 // letzte echte assistant-usage
    private var kontextModell: String?
    private var aufgaben: [String: (toolId: String, typ: String)] = [:]   // task_id → Tool und Typ
    private var zaehler = 0

    // Mitschnitt im Format der Spike-Mitschnitte: {"dir":"in|out|err","t":sek,"msg":...}
    private let mitschnitt: FileHandle?
    private let mitschnittQueue = DispatchQueue(label: "chatprotokoll.mitschnitt")
    private var startZeit = Date()

    public init(ordner: String, resume: String? = nil, zusatz: [String] = [],
                fenster: String? = nil, mitschnitt: String? = nil) {
        self.ordner = ordner
        self.resume = resume
        prozess.executableURL = URL(fileURLWithPath: ChatProtokoll.claudePfad())
        prozess.arguments = ChatProtokoll.argumente(ordner: ordner, resume: resume) + zusatz
        prozess.currentDirectoryURL = URL(fileURLWithPath: ordner)
        var umgebung = ProcessInfo.processInfo.environment
        umgebung["CLAUDECODE"] = nil
        umgebung["LEITSTAND_PROBE"] = nil
        if let fenster { umgebung["LEITSTAND_FENSTER"] = fenster }
        prozess.environment = umgebung
        prozess.standardInput = ein
        prozess.standardOutput = aus
        prozess.standardError = fehler
        if let mitschnitt, FileManager.default.createFile(atPath: mitschnitt, contents: nil) {
            self.mitschnitt = FileHandle(forWritingAtPath: mitschnitt)
        } else {
            self.mitschnitt = nil
        }
    }

    // Argumente des Chat-Prozesses. Fortsetzen (resume) gibt den eigenen Titel aus dem Verlauf als --name mit (EigenerTitel),
    // sonst vergibt Claude Code der Session selbst einen Namen. Ohne eigenen Titel bleibt es ohne --name.
    public static func argumente(ordner: String, resume: String?, basis: String = Mitschrift.projekteBasis) -> [String] {
        var args = ["-p", "--input-format", "stream-json", "--output-format", "stream-json",
                    "--verbose", "--permission-prompt-tool", "stdio", "--include-hook-events"]
        guard let resume else { return args }
        args += ["--resume", resume]
        if let titel = EigenerTitel.lesen(id: resume, cwd: ordner, basis: basis) { args += ["--name", titel] }
        return args
    }

    static func claudePfad() -> String {
        let heim = FileManager.default.homeDirectoryForCurrentUser.path
        for p in ["\(heim)/.local/bin/claude", "/opt/homebrew/bin/claude", "/usr/local/bin/claude"]
        where FileManager.default.isExecutableFile(atPath: p) { return p }
        return "/usr/bin/env"   // Fallback; dann muss „claude“ als erstes Argument stehen
    }

    public func starten() throws {
        if prozess.executableURL?.path == "/usr/bin/env" { prozess.arguments = ["claude"] + (prozess.arguments ?? []) }
        // Schreiben in eine geschlossene Pipe soll einen Fehler liefern, kein SIGPIPE.
        _ = fcntl(ein.fileHandleForWriting.fileDescriptor, F_SETNOSIGPIPE, 1)
        startZeit = Date()
        // Sicherheitsnetz: nie ein zweiter Prozess auf derselben Session-ID (auch nicht beim Neustart nach Absturz).
        if let id = SessionProzesse.sessionID(["claude"] + (prozess.arguments ?? [])), let p = SessionProzesse.laeuft(id) {
            throw NSError(domain: "ChatProtokoll", code: 1, userInfo: [NSLocalizedDescriptionKey: "Session läuft schon (PID \(p.pid))"])
        }
        // Liegengebliebener Befehl aus der App (z. B. /rename): beim Fortsetzen nie ausführen.
        if let resume { Sitzung.befehlVerwerfen(sessionID: resume) }
        protokolliere("in", ["_argv": [prozess.executableURL?.path ?? ""] + (prozess.arguments ?? []), "_cwd": ordner])
        try prozess.run()
        // App-Ende (applicationWillTerminate): beendet ihn, oder schließt nur stdin, je nach Einstellung „Cmd+Q beendet Chats“.
        // stdin zu in der Reihenfolge der Schreibvorgänge, höchstens 0,5 s warten (sonst schließt das Prozessende der App die Pipe).
        Kindprozesse.eintragen(prozess) { [ein = self.ein, schreiben = self.schreiben] in
            let fertig = DispatchSemaphore(value: 0)
            schreiben.async { try? ein.fileHandleForWriting.close(); fertig.signal() }
            _ = fertig.wait(timeout: .now() + 0.5)
        }
        // Die Lese-Threads halten nur Handles und Prozess, nicht self.
        let p = prozess, aus = aus.fileHandleForReading, err = fehler.fileHandleForReading
        Thread { [weak self] in
            ChatProtokoll.zeilen(aus) { self?.zeile($0) }
            p.waitUntilExit()
            Kindprozesse.austragen(p)
            self?.protokolliere("in", ["_exit": Int(p.terminationStatus)])
            self?.melden(.ende(p.terminationStatus))
        }.start()
        Thread { [weak self] in
            ChatProtokoll.zeilen(err) { s in self?.protokolliere("err", s); self?.melden(.stoerung(s)) }
        }.start()
    }

    // MARK: Schreiben

    public func senden(_ text: String, bilder: [ChatBild] = [], uuid: String? = nil) {
        let content: Any = bilder.isEmpty ? text
            : bilder.map { ["type": "image", "source": ["type": "base64", "media_type": $0.medienTyp,
                                                       "data": $0.daten.base64EncodedString()]] as [String: Any] }
              + [["type": "text", "text": text]]
        var nachricht: [String: Any] = ["type": "user", "message": ["role": "user", "content": content]]
        if let uuid { nachricht["uuid"] = uuid }
        schreibe(nachricht)
    }

    // Gespräch auf den Stand vor dieser user-Nachricht zurücksetzen (nur die jeweils letzte geht, ältere schrittweise).
    public func rewind(zu uuid: String, id: String) {
        schreibe(["type": "control_request", "request_id": id,
                  "request": ["subtype": "rewind_conversation", "target_message_uuid": uuid]])
    }

    public func antworten(_ frage: ChatFrage, entscheidung: ChatEntscheidung) {
        var antwort: [String: Any]
        switch entscheidung {
        case .ja: antwort = ["behavior": "allow", "updatedInput": frage.input]
        case .jaImmer:
            antwort = ["behavior": "allow", "updatedInput": frage.input]
            if !frage.vorschlaege.isEmpty {
                // Dieselben Regeln zuerst für den laufenden Prozess (gilt sicher, P0b q1_session), danach wie vorgeschlagen (localSettings, bleibt erhalten).
                antwort["updatedPermissions"] = frage.vorschlaege.flatMap { v -> [[String: Any]] in
                    if (v["destination"] as? String) == "session" { return [v] }
                    var k = v; k["destination"] = "session"
                    return [k, v]
                }
            }
        case .nein(let text): antwort = ["behavior": "deny", "message": text]
        }
        schreibe(["type": "control_response",
                  "response": ["subtype": "success", "request_id": frage.id, "response": antwort]])
    }

    public func unterbrechen() {
        zaehler += 1
        schreibe(["type": "control_request", "request_id": "int-\(zaehler)", "request": ["subtype": "interrupt"]])
    }

    // stdin schließen: Claude beendet sich nach dem laufenden Turn.
    public func beenden() {
        schreiben.async { try? self.ein.fileHandleForWriting.close() }
    }

    public func abbrechen() { ChatProtokoll.hartBeenden(prozess) }

    // Beim Schließen der Ansicht: Callback lösen, stdin zu, nach Frist hart beenden.
    public func schliessen(frist: TimeInterval = 3) {
        ereignis = nil
        beenden()
        let p = prozess
        DispatchQueue.global().asyncAfter(deadline: .now() + frist) { ChatProtokoll.hartBeenden(p) }
    }

    deinit { ChatProtokoll.hartBeenden(prozess) }

    // SIGTERM, außer die App hat ihre Chats beim Ende losgelassen (Cmd+Q beendet Chats: aus). Dann tötet auch
    // ein verzögertes Abbrechen (schliessen, Fenster zu) oder deinit nichts mehr nachträglich.
    static func hartBeenden(_ p: Process) {
        if p.isRunning && !Kindprozesse.losgelassen { p.terminate() }
    }

    private func schreibe(_ obj: [String: Any]) {
        guard let d = try? JSONSerialization.data(withJSONObject: obj) else { return }
        protokolliere("in", obj)
        schreiben.async { try? self.ein.fileHandleForWriting.write(contentsOf: d + Data([0x0A])) }
    }

    private func protokolliere(_ richtung: String, _ msg: Any) {
        guard let mitschnitt else { return }
        let t = (Date().timeIntervalSince(startZeit) * 100).rounded() / 100
        guard let d = try? JSONSerialization.data(withJSONObject: ["dir": richtung, "t": t, "msg": msg]) else { return }
        mitschnittQueue.async { try? mitschnitt.write(contentsOf: d + Data([0x0A])) }
    }

    // MARK: Lesen

    private func zeile(_ zeile: String) {
        guard let d = zeile.data(using: .utf8),
              let m = (try? JSONSerialization.jsonObject(with: d)) as? [String: Any] else {
            protokolliere("out", zeile)
            return
        }
        protokolliere("out", m)
        for e in deuten(m) { melden(e) }
    }

    private static func zeilen(_ h: FileHandle, _ jede: (String) -> Void) {
        var puffer = Data()
        while true {
            let d = h.availableData
            if d.isEmpty { break }
            puffer.append(d)
            while let i = puffer.firstIndex(of: 0x0A) {
                let zeile = String(decoding: puffer[puffer.startIndex..<i], as: UTF8.self)
                puffer.removeSubrange(puffer.startIndex...i)
                if !zeile.isEmpty { jede(zeile) }
            }
        }
        if !puffer.isEmpty { jede(String(decoding: puffer, as: UTF8.self)) }
    }

    // Mitschnitt ohne Prozess abspielen: out-Zeilen über deuten, err als stoerung, _exit als ende.
    public static func wiedergabe(_ pfad: String) throws -> [ChatEreignis] {
        let p = ChatProtokoll(ordner: "/")
        var r: [ChatEreignis] = []
        for z in try String(contentsOfFile: pfad, encoding: .utf8).split(separator: "\n") {
            guard let o = (try? JSONSerialization.jsonObject(with: Data(z.utf8))) as? [String: Any] else { continue }
            switch o["dir"] as? String {
            case "out": if let m = o["msg"] as? [String: Any] { r += p.deuten(m) }
            case "err": if let s = o["msg"] as? String { r.append(.stoerung(s)) }
            case "in":
                if let c = (o["msg"] as? [String: Any])?["_exit"] as? Int { r.append(.ende(Int32(c))) }
            default: break
            }
        }
        return r
    }

    public func deuten(_ m: [String: Any]) -> [ChatEreignis] {
        let typ = m["type"] as? String ?? ""
        let sub = m["subtype"] as? String ?? ""
        let parent = m["parent_tool_use_id"] as? String
        switch typ {
        case "system" where sub == "init":
            let sid = m["session_id"] as? String ?? ""
            sessionId = sid
            return [.start(sessionId: sid, modell: m["model"] as? String ?? "",
                           modus: m["permissionMode"] as? String ?? "",
                           befehle: m["slash_commands"] as? [String] ?? [])]
        case "system" where sub == "permission_denied":
            return [.abgelehnt(tool: m["tool_name"] as? String ?? "", grund: m["decision_reason"] as? String ?? "")]
        case "system" where sub == "hook_response":
            return [.hook(name: m["hook_name"] as? String ?? "", event: m["hook_event"] as? String ?? "",
                          ausgabe: m["output"] as? String ?? m["stdout"] as? String ?? "",
                          exitCode: m["exit_code"] as? Int)]
        case "system" where sub.hasPrefix("task_"):
            let taskId = m["task_id"] as? String ?? ""
            var a = aufgaben[taskId] ?? (toolId: "", typ: "")
            if let t = m["tool_use_id"] as? String { a.toolId = t }
            if let t = m["subagent_type"] as? String ?? m["task_type"] as? String { a.typ = t }
            aufgaben[taskId] = a
            let status: String?
            switch sub {
            case "task_started": status = "started"
            case "task_updated": status = (m["patch"] as? [String: Any])?["status"] as? String
            case "task_notification": status = m["status"] as? String
            default: status = nil   // task_progress: nur Zwischenstand
            }
            guard let status, !a.toolId.isEmpty else { return [] }
            return [.aufgabe(toolId: a.toolId, typ: a.typ, status: status)]
        case "rate_limit_event":
            let fenster = (m["rate_limit_info"] as? [String: Any])?["unifiedWindows"] as? [String: Any] ?? [:]
            func prozent(_ k: String) -> Int? {
                ((fenster[k] as? [String: Any])?["utilization"] as? Double).map { Int(($0 * 100).rounded()) }
            }
            return [.rateLimit(fuenfStunden: prozent("five_hour"), sieben: prozent("seven_day"))]
        case "assistant":
            let msg = m["message"] as? [String: Any] ?? [:]
            var r: [ChatEreignis] = []
            for b in msg["content"] as? [[String: Any]] ?? [] {
                switch b["type"] as? String {
                case "text": r.append(.text(b["text"] as? String ?? "", parent: parent))
                case "tool_use":
                    r.append(.toolAufruf(id: b["id"] as? String ?? "", name: b["name"] as? String ?? "",
                                         input: ChatProtokoll.json(b["input"] ?? [:]), parent: parent))
                default: break
                }
            }
            // Kontext: Eingabe-Tokens der letzten echten Antwort der Haupt-Session (P0b, Frage 6).
            // Ohne <synthetic> (lokale Slash-Antworten) und ohne Subagent-Zeilen.
            let modell = msg["model"] as? String
            if parent == nil, modell != "<synthetic>", let u = msg["usage"] as? [String: Any] {
                kontextTokens = ["input_tokens", "cache_read_input_tokens", "cache_creation_input_tokens"]
                    .reduce(0) { $0 + ((u[$1] as? Int) ?? 0) }
                kontextModell = modell
                r.append(.kontext(prozent: kontextProzent))
            }
            return r
        case "user":
            let msg = m["message"] as? [String: Any] ?? [:]
            return (msg["content"] as? [[String: Any]] ?? []).compactMap { b in
                guard b["type"] as? String == "tool_result" else { return nil }
                return .toolErgebnis(id: b["tool_use_id"] as? String ?? "", text: ChatProtokoll.inhalt(b["content"]),
                                     fehler: b["is_error"] as? Bool ?? false, parent: parent)
            }
        case "control_request":
            guard let req = m["request"] as? [String: Any], req["subtype"] as? String == "can_use_tool" else { return [] }
            let tool = req["tool_name"] as? String ?? ""
            return [.frage(ChatFrage(id: m["request_id"] as? String ?? "", tool: tool,
                                     beschreibung: req["description"] as? String ?? "",
                                     input: req["input"] as? [String: Any] ?? [:],
                                     toolUseId: req["tool_use_id"] as? String ?? "",
                                     anzeigeName: req["display_name"] as? String ?? tool,
                                     server: (req["mcp_server"] as? [String: Any])?["name"] as? String,
                                     vorschlaege: req["permission_suggestions"] as? [[String: Any]] ?? []))]
        case "control_cancel_request":
            return [.frageZurueck(id: m["request_id"] as? String ?? "")]
        case "control_response":
            let r = m["response"] as? [String: Any] ?? [:]
            let rid = r["request_id"] as? String ?? ""
            if rid.hasPrefix("rw-") {
                let inner = r["response"] as? [String: Any] ?? [:]
                let ok = (r["subtype"] as? String) == "success" && (inner["rewound"] as? Bool) == true
                let grund = (inner["reason"] as? String) ?? (inner["error"] as? String) ?? (r["error"] as? String) ?? "unbekannt"
                return [.rewind(id: rid, ok: ok, grund: grund, prefill: inner["prefillText"] as? String ?? "")]
            }
            return rid.hasPrefix("int-") ? [.unterbrochen] : []
        case "result":
            var r: [ChatEreignis] = []
            if let mu = m["modelUsage"] as? [String: Any],
               let eintrag = (kontextModell.flatMap { mu[$0] } ?? mu.values.first) as? [String: Any],
               let fenster = eintrag["contextWindow"] as? Int, fenster > 0 {
                kontextFenster = fenster
                r.append(.kontext(prozent: kontextProzent))
            }
            let fehler = (m["is_error"] as? Bool ?? false) || sub != "success"
            r.append(.ergebnis(fehler: fehler, text: m["result"] as? String ?? sub))
            return r
        default:
            return []
        }
    }

    // -1 = unbekannt: bis zum ersten result fehlt das Fenster, keine Schätzung.
    public var kontextProzent: Int {
        guard let f = kontextFenster, let t = kontextTokens else { return -1 }
        return t * 100 / f
    }

    static func inhalt(_ c: Any?) -> String {
        if let s = c as? String { return s }
        if let a = c as? [[String: Any]] { return a.compactMap { $0["text"] as? String }.joined(separator: "\n") }
        return ""
    }

    static func json(_ o: Any) -> String {
        guard JSONSerialization.isValidJSONObject(o),
              let d = try? JSONSerialization.data(withJSONObject: o, options: [.sortedKeys, .withoutEscapingSlashes])
        else { return "\(o)" }
        return String(decoding: d, as: UTF8.self)
    }
}
