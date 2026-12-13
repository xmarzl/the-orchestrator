import Foundation

// Claude Code aus der App aufrufen und beendete Sessions aus den Verläufen in ~/.claude/projects finden.

public enum ClaudeAufruf {
    public static var pfad: String = {
        for p in ["\(NSHomeDirectory())/.local/bin/claude", "/opt/homebrew/bin/claude", "/usr/local/bin/claude"]
        where FileManager.default.isExecutableFile(atPath: p) { return p }
        return "claude"
    }()

    // Synchron, nur von einem Hintergrund-Thread aus aufrufen.
    public static func ausfuehren(_ args: [String], ordner: String? = nil) -> Data {
        let p = Process()
        if pfad == "claude" {
            p.executableURL = URL(fileURLWithPath: "/bin/zsh")
            p.arguments = ["-l", "-i", "-c", "claude " + args.map { "'" + $0.replacingOccurrences(of: "'", with: "'\\''") + "'" }.joined(separator: " ")]
        } else {
            p.executableURL = URL(fileURLWithPath: pfad)
            p.arguments = args
        }
        if let o = ordner { p.currentDirectoryURL = URL(fileURLWithPath: o) }
        var env = ProcessInfo.processInfo.environment
        env.removeValue(forKey: "CLAUDECODE")
        env.removeValue(forKey: "LEITSTAND_PROBE")
        p.environment = env
        let rohr = Pipe()
        p.standardOutput = rohr
        p.standardError = rohr
        guard (try? p.run()) != nil else { return Data() }
        let d = rohr.fileHandleForReading.readDataToEndOfFile()
        p.waitUntilExit()
        return d
    }

    // Neue Hintergrund-Session im Ordner starten (oder eine beendete fortsetzen). Liefert die volle Session-ID.
    // Hintergrund-Sessions überleben einen Neustart der App und stehen in `claude agents`.
    // Claude startet in einem noch nicht vertrauten Ordner keine Hintergrund-Session. Dann ist das hier wahr.
    nonisolated(unsafe) public static var nichtVertraut = false

    public static var testArgumente: String {
        let env = ProcessInfo.processInfo.environment
        return (env["LEITSTAND_TESTMODELL"] != nil ? "--model haiku --effort low " : "")
            + (env["LEITSTAND_TESTMODUS"].map { "--permission-mode \($0) " } ?? "")
    }

    public static func hintergrund(ordner: String, fortsetzen id: String? = nil, name: String? = nil) -> (kurz: String, voll: String)? {
        // Für Tests: LEITSTAND_TESTMODELL=1 startet mit Haiku und niedrigem Effort.
        let modell = ProcessInfo.processInfo.environment["LEITSTAND_TESTMODELL"] != nil ? ["--model", "haiku", "--effort", "low"] : []
        let modus = ProcessInfo.processInfo.environment["LEITSTAND_TESTMODUS"].map { ["--permission-mode", $0] } ?? []
        let test = modell + modus + (name.map { ["--name", $0] } ?? [])
        let aus = String(decoding: ausfuehren(["--bg"] + test + (id.map { ["--resume", $0] } ?? []), ordner: ordner), as: UTF8.self)
        nichtVertraut = aus.contains("Workspace not trusted")
        guard let r = aus.range(of: "claude attach "), let kurz = aus[r.upperBound...].split(whereSeparator: { $0 == " " || $0 == "\n" }).first else { return nil }
        let k = String(kurz)
        if let id, id.hasPrefix(k) { return (k, id) }
        for _ in 0..<10 {
            if let s = AgentSession.lesen(ausfuehren(["agents", "--json"])).first(where: { $0.kurz == k || $0.id.hasPrefix(k) }) { return (k, s.id) }
            Thread.sleep(forTimeInterval: 0.3)
        }
        return nil
    }
}

public enum Verlauf {
    // Ordnername, wie Claude Code ihn unter ~/.claude/projects ablegt: alles außer Buchstaben und Ziffern wird „-“.
    public static func ordnerName(_ pfad: String) -> String {
        String(pfad.unicodeScalars.map { ($0.isASCII && CharacterSet.alphanumerics.contains($0)) ? Character($0) : "-" })
    }

    // Titel je Verlaufsdatei. Abfrage und Resume-Liste laufen in verschiedenen Threads: Zugriff nur unter der Sperre.
    nonisolated(unsafe) static var cache: [String: (zeit: Date, titel: String?)] = [:]
    static let sperre = NSLock()

    // Beendete Sessions der Projekte aus den letzten Tagen. Nur aus einem Hintergrund-Thread aufrufen.
    public static func beendet(projekte: [String], laufend: Set<String>, tage: Double = 7) -> [AgentSession] {
        let grenze = Date().addingTimeInterval(-tage * 86400)
        return projekte.flatMap { sitzungen(pfad: $0, grenze: grenze, laufend: laufend) }
    }

    // Alle Sessions eines Projektordners mit eigener Eingabe, neueste zuerst, wie claude --resume. Nur aus einem Hintergrund-Thread aufrufen.
    public static func alle(pfad: String) -> [AgentSession] {
        sitzungen(pfad: pfad, grenze: nil, laufend: []).sorted { $0.startedAt > $1.startedAt }
    }

    static func sitzungen(pfad: String, grenze: Date?, laufend: Set<String>) -> [AgentSession] {
        let fm = FileManager.default
        let dir = "\(NSHomeDirectory())/.claude/projects/\(ordnerName(pfad))"
        var ergebnis: [AgentSession] = []
        for datei in (try? fm.contentsOfDirectory(atPath: dir)) ?? [] where datei.hasSuffix(".jsonl") {
            let id = String(datei.dropLast(6))
            guard !laufend.contains(id), id.count == 36 else { continue }
            let voll = "\(dir)/\(datei)"
            guard let zeit = (try? fm.attributesOfItem(atPath: voll)[.modificationDate]) as? Date else { continue }
            if let g = grenze, zeit <= g { continue }
            sperre.lock()
            let alt = cache[voll]
            sperre.unlock()
            let titel: String?
            if let c = alt, c.zeit == zeit { titel = c.titel } else {
                titel = titelLesen(voll)
                sperre.lock()
                cache[voll] = (zeit, titel)
                sperre.unlock()
            }
            guard let t = titel else { continue }   // ohne eigene Eingabe: keine echte Session
            ergebnis.append(AgentSession(id: id, kurz: String(id.prefix(8)), name: t, cwd: pfad, kind: "beendet", state: "beendet",
                                         startedAt: zeit.timeIntervalSince1970))
        }
        return ergebnis
    }

    // Beendete Session umbenennen: denselben Eintrag anhängen, den Claude Code bei /rename schreibt.
    public static func umbenennen(id: String, cwd: String, name: String) -> Bool {
        let pfad = "\(NSHomeDirectory())/.claude/projects/\(ordnerName(cwd))/\(id).jsonl"
        guard let h = FileHandle(forWritingAtPath: pfad),
              let zeile = try? JSONSerialization.data(withJSONObject: ["type": "custom-title", "customTitle": name, "sessionId": id]) else { return false }
        defer { try? h.close() }
        _ = try? h.seekToEnd()
        h.write(zeile + Data("\n".utf8))
        return true
    }

    // Titel: letzter eigener Name (/rename), sonst der Anfang der ersten Eingabe.
    static func titelLesen(_ pfad: String) -> String? {
        guard let h = FileHandle(forReadingAtPath: pfad) else { return nil }
        defer { try? h.close() }
        let groesse = (try? h.seekToEnd()) ?? 0
        let ende = min(groesse, 262_144)
        try? h.seek(toOffset: groesse - ende)
        let hinten = String(decoding: h.readDataToEndOfFile(), as: UTF8.self)
        for zeile in hinten.split(separator: "\n").reversed() where zeile.contains("\"customTitle\"") {
            if let j = try? JSONSerialization.jsonObject(with: Data(zeile.utf8)) as? [String: Any], let t = j["customTitle"] as? String, !t.isEmpty { return t }
        }
        try? h.seek(toOffset: 0)
        let vorne = String(decoding: h.readData(ofLength: 262_144), as: UTF8.self)
        for zeile in vorne.split(separator: "\n") where zeile.contains("\"type\":\"user\"") {
            guard let j = try? JSONSerialization.jsonObject(with: Data(zeile.utf8)) as? [String: Any],
                  (j["isMeta"] as? Bool) != true,
                  let text = (j["message"] as? [String: Any])?["content"] as? String else { continue }
            let t = text.trimmingCharacters(in: .whitespacesAndNewlines)
            if t.isEmpty || t.hasPrefix("<") { continue }
            let eins = t.replacingOccurrences(of: "\n", with: " ")
            return eins.count > 70 ? String(eins.prefix(70)) + "…" : eins
        }
        return nil
    }
}

// Kontext in Prozent (Statusline-Payload der Session) und Zeit der letzten Antwort von Claude (Verlauf) je Session.
public enum SessionZusatz {
    public static func lesen(_ l: [AgentSession]) -> (kontext: [String: Int], antwort: [String: Double]) {
        let heim = NSHomeDirectory()
        var k: [String: Int] = [:], a: [String: Double] = [:]
        for s in l {
            if let d = FileManager.default.contents(atPath: "\(heim)/.claude/leitstand/\(s.id).lage.json"), let p = prozent(d) { k[s.id] = p }
            if !s.beendet, let t = letzteAntwort(pfad: "\(heim)/.claude/projects/\(Verlauf.ordnerName(s.cwd))/\(s.id).jsonl") { a[s.id] = t }
        }
        return (k, a)
    }

    public static func prozent(_ d: Data) -> Int? {
        guard let j = try? JSONSerialization.jsonObject(with: d) as? [String: Any],
              let c = j["context_window"] as? [String: Any], let n = c["used_percentage"] as? NSNumber else { return nil }
        return n.intValue
    }

    // Nur das Ende des Verlaufs lesen: die letzte Antwort steht dort.
    static func letzteAntwort(pfad: String) -> Double? {
        guard let h = FileHandle(forReadingAtPath: pfad) else { return nil }
        defer { try? h.close() }
        let ende = h.seekToEndOfFile()
        h.seek(toFileOffset: ende > 65536 ? ende - 65536 : 0)
        return letzteAntwort(h.readDataToEndOfFile())
    }

    public static func letzteAntwort(_ d: Data) -> Double? {
        let marke = Data(#""type":"assistant""#.utf8)
        for z in d.split(separator: UInt8(ascii: "\n")).reversed() where z.range(of: marke) != nil {
            guard let j = try? JSONSerialization.jsonObject(with: Data(z)) as? [String: Any], j["type"] as? String == "assistant",
                  let ts = j["timestamp"] as? String, let t = zeit(ts) else { continue }
            return t
        }
        return nil
    }

    static func zeit(_ s: String) -> Double? {
        let f = ISO8601DateFormatter()
        f.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        if let d = f.date(from: s) { return d.timeIntervalSince1970 }
        f.formatOptions = [.withInternetDateTime]
        return f.date(from: s)?.timeIntervalSince1970
    }
}
