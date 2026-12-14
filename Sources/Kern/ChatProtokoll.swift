import Foundation

// Spike: Claude als Prozess mit stream-json statt Terminal-Emulation.
// Eine Zeile NDJSON je Nachricht, in beide Richtungen. Belege: Run 2026-12-14-chat-ansicht-spike, P1-Report.

// Berechtigungsfrage von Claude (control_request can_use_tool).
public struct ChatFrage: Identifiable {
    public let id: String            // request_id
    public let tool: String
    public let beschreibung: String
    public let input: [String: Any]  // geht bei „Ja“ unverändert als updatedInput zurück
    public var inputText: String { ChatProtokoll.json(input) }
}

public enum ChatEreignis {
    case start(sessionId: String, modell: String)
    case text(String)
    case toolAufruf(id: String, name: String, input: String)
    case toolErgebnis(id: String, text: String, fehler: Bool)
    case frage(ChatFrage)
    case abgelehnt(tool: String, grund: String)      // system/permission_denied, ohne Frage
    case kontext(prozent: Int)
    case unterbrochen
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
    private let ein = Pipe(), aus = Pipe(), fehler = Pipe()
    private let schreiben = DispatchQueue(label: "chatprotokoll.schreiben")
    private var kontextFenster = 200_000            // bis result.modelUsage.contextWindow kommt
    private var kontextTokens = 0
    private var zaehler = 0

    public init(ordner: String, resume: String? = nil, zusatz: [String] = []) {
        self.ordner = ordner
        var args = ["-p", "--input-format", "stream-json", "--output-format", "stream-json",
                    "--verbose", "--permission-prompt-tool", "stdio"]
        if let resume { args += ["--resume", resume] }
        prozess.executableURL = URL(fileURLWithPath: ChatProtokoll.claudePfad())
        prozess.arguments = args + zusatz
        prozess.currentDirectoryURL = URL(fileURLWithPath: ordner)
        prozess.standardInput = ein
        prozess.standardOutput = aus
        prozess.standardError = fehler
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
        try prozess.run()
        // Die Lese-Threads halten nur Handles und Prozess, nicht self.
        let p = prozess, aus = aus.fileHandleForReading, err = fehler.fileHandleForReading
        Thread { [weak self] in
            ChatProtokoll.zeilen(aus) { self?.zeile($0) }
            p.waitUntilExit()
            self?.melden(.ende(p.terminationStatus))
        }.start()
        Thread { [weak self] in ChatProtokoll.zeilen(err) { self?.melden(.stoerung($0)) } }.start()
    }

    // MARK: Schreiben

    public func senden(_ text: String) {
        schreibe(["type": "user", "message": ["role": "user", "content": text]])
    }

    public func antworten(_ frage: ChatFrage, erlauben: Bool, nachricht: String = "Nutzer lehnt ab") {
        let antwort: [String: Any] = erlauben
            ? ["behavior": "allow", "updatedInput": frage.input]
            : ["behavior": "deny", "message": nachricht]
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

    public func abbrechen() { if prozess.isRunning { prozess.terminate() } }

    // Beim Schließen der Ansicht: Callback lösen, stdin zu, nach Frist hart beenden.
    public func schliessen(frist: TimeInterval = 3) {
        ereignis = nil
        beenden()
        let p = prozess
        DispatchQueue.global().asyncAfter(deadline: .now() + frist) { if p.isRunning { p.terminate() } }
    }

    deinit { if prozess.isRunning { prozess.terminate() } }

    private func schreibe(_ obj: [String: Any]) {
        guard let d = try? JSONSerialization.data(withJSONObject: obj) else { return }
        schreiben.async { try? self.ein.fileHandleForWriting.write(contentsOf: d + Data([0x0A])) }
    }

    // MARK: Lesen

    private func zeile(_ zeile: String) {
        guard let d = zeile.data(using: .utf8),
              let m = (try? JSONSerialization.jsonObject(with: d)) as? [String: Any] else { return }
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

    func deuten(_ m: [String: Any]) -> [ChatEreignis] {
        let typ = m["type"] as? String ?? ""
        let sub = m["subtype"] as? String ?? ""
        switch typ {
        case "system" where sub == "init":
            let sid = m["session_id"] as? String ?? ""
            sessionId = sid
            return [.start(sessionId: sid, modell: m["model"] as? String ?? "")]
        case "system" where sub == "permission_denied":
            return [.abgelehnt(tool: m["tool_name"] as? String ?? "", grund: m["decision_reason"] as? String ?? "")]
        case "assistant":
            let msg = m["message"] as? [String: Any] ?? [:]
            var r: [ChatEreignis] = []
            for b in msg["content"] as? [[String: Any]] ?? [] {
                switch b["type"] as? String {
                case "text": r.append(.text(b["text"] as? String ?? ""))
                case "tool_use":
                    r.append(.toolAufruf(id: b["id"] as? String ?? "", name: b["name"] as? String ?? "",
                                         input: ChatProtokoll.json(b["input"] ?? [:])))
                default: break
                }
            }
            // Kontext-Näherung: Eingabe-Tokens der letzten Antwort (P1-Report, Frage 7).
            if let u = msg["usage"] as? [String: Any] {
                kontextTokens = ["input_tokens", "cache_read_input_tokens", "cache_creation_input_tokens"]
                    .reduce(0) { $0 + ((u[$1] as? Int) ?? 0) }
                r.append(.kontext(prozent: kontextProzent))
            }
            return r
        case "user":
            let msg = m["message"] as? [String: Any] ?? [:]
            return (msg["content"] as? [[String: Any]] ?? []).compactMap { b in
                guard b["type"] as? String == "tool_result" else { return nil }
                return .toolErgebnis(id: b["tool_use_id"] as? String ?? "", text: ChatProtokoll.inhalt(b["content"]),
                                     fehler: b["is_error"] as? Bool ?? false)
            }
        case "control_request":
            guard let req = m["request"] as? [String: Any], req["subtype"] as? String == "can_use_tool" else { return [] }
            return [.frage(ChatFrage(id: m["request_id"] as? String ?? "", tool: req["tool_name"] as? String ?? "",
                                     beschreibung: req["description"] as? String ?? "",
                                     input: req["input"] as? [String: Any] ?? [:]))]
        case "control_cancel_request":
            return [.frageZurueck(id: m["request_id"] as? String ?? "")]
        case "control_response":
            let r = m["response"] as? [String: Any] ?? [:]
            return (r["request_id"] as? String ?? "").hasPrefix("int-") ? [.unterbrochen] : []
        case "result":
            var r: [ChatEreignis] = []
            if let mu = m["modelUsage"] as? [String: Any],
               let fenster = mu.values.compactMap({ ($0 as? [String: Any])?["contextWindow"] as? Int }).first {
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

    public var kontextProzent: Int { kontextFenster > 0 ? kontextTokens * 100 / kontextFenster : 0 }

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
