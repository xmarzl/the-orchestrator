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

    // Fortsetzen hat statt derselben ID eine Kopie gestartet, und `claude rm` hat sie behalten: ihre volle ID (zum Ausblenden).
    nonisolated(unsafe) public static var kopieGeblieben: String?

    public static func hintergrund(ordner: String, fortsetzen id: String? = nil, name: String? = nil) -> (kurz: String, voll: String)? {
        // Für Tests: LEITSTAND_TESTMODELL=1 startet mit Haiku und niedrigem Effort.
        let modell = ProcessInfo.processInfo.environment["LEITSTAND_TESTMODELL"] != nil ? ["--model", "haiku", "--effort", "low"] : []
        let modus = ProcessInfo.processInfo.environment["LEITSTAND_TESTMODUS"].map { ["--permission-mode", $0] } ?? []
        let test = modell + modus + (name.map { ["--name", $0] } ?? [])
        let aus = String(decoding: ausfuehren(Fortsetzen.argumente(id, zusatz: test), ordner: ordner), as: UTF8.self)
        nichtVertraut = aus.contains("Workspace not trusted")
        kopieGeblieben = nil
        guard let k = Fortsetzen.kurz(aus) else { return nil }
        if let id {
            if !Fortsetzen.kopie(id, kurz: k) { return (k, id) }
            // Sicherheitsnetz: Die Session lief doch noch, Claude hat eine Kopie mit neuer ID gestartet. Sofort wieder entfernen.
            // `claude rm` löscht nur, wenn es sicher ist (behält sie z. B. bei ungesicherten Änderungen im Worktree): dann ausblenden.
            _ = ausfuehren(["stop", k])
            _ = ausfuehren(["rm", k])
            kopieGeblieben = AgentSession.lesen(ausfuehren(["agents", "--json", "--all"])).first { $0.kurz == k || $0.id.hasPrefix(k) }?.id
            return nil
        }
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
    nonisolated(unsafe) static var cache: [String: (zeit: Date, titel: String?, cwd: String?)] = [:]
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
        // Projektordner und die Ordner seiner Worktrees (<projekt>/.claude/worktrees/<name> heißt dort <projekt>--claude-worktrees-<name>).
        let basis = "\(NSHomeDirectory())/.claude/projects"
        let name = ordnerName(pfad)
        let dateien = ((try? fm.contentsOfDirectory(atPath: basis)) ?? [])
            .filter { $0 == name || $0.hasPrefix(name + "--claude-worktrees-") }
            .sorted { ($0 == name ? 0 : 1, $0) < ($1 == name ? 0 : 1, $1) }
            .flatMap { o in ((try? fm.contentsOfDirectory(atPath: "\(basis)/\(o)")) ?? []).map { ("\(basis)/\(o)", $0) } }
        var ergebnis: [AgentSession] = []
        var gesehen = Set<String>()
        for (dir, datei) in dateien where datei.hasSuffix(".jsonl") {
            let id = String(datei.dropLast(6))
            guard !laufend.contains(id), id.count == 36 else { continue }
            let voll = "\(dir)/\(datei)"
            guard let zeit = (try? fm.attributesOfItem(atPath: voll)[.modificationDate]) as? Date else { continue }
            if let g = grenze, zeit <= g { continue }
            sperre.lock()
            let alt = cache[voll]
            sperre.unlock()
            let titel: String?, gelesenCwd: String?
            if let c = alt, c.zeit == zeit { titel = c.titel; gelesenCwd = c.cwd } else {
                titel = titelLesen(voll)
                gelesenCwd = dir.hasSuffix("/" + name) ? nil : cwdLesen(voll)
                sperre.lock()
                cache[voll] = (zeit, titel, gelesenCwd)
                sperre.unlock()
            }
            guard let t = titel else { continue }   // ohne eigene Eingabe: keine echte Session
            // Echte cwd der Session (Worktree) aus dem Verlauf, damit resume dort läuft. Zuordnung geht über projekt.
            if gelesenCwd == nil && !dir.hasSuffix("/" + name) { continue }   // Worktree-Verlauf ohne lesbare cwd
            let cwd = gelesenCwd ?? pfad
            guard AgentSession.projekt(von: cwd) == pfad else { continue }
            // Gelöschter Worktree: Öffnen würde scheitern. Gleiche ID: der Projektordner gewinnt (steht zuerst).
            if cwd != pfad && !fm.fileExists(atPath: cwd) { continue }
            guard gesehen.insert(id).inserted else { continue }
            ergebnis.append(AgentSession(id: id, kurz: String(id.prefix(8)), name: t, cwd: cwd, kind: "beendet", state: "beendet",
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

    // Erster Wert von "cwd":"..." als Teilstring, ohne die Zeile als JSON zu parsen (die erste Zeile kann ein Bild über 64 KB sein).
    public static func cwdAus(_ daten: Data) -> String? {
        guard let r = daten.range(of: Data("\"cwd\":\"".utf8)) else { return nil }
        var ende = r.upperBound, maskiert = false
        while ende < daten.endIndex {
            let b = daten[ende]
            if maskiert { maskiert = false } else if b == 0x5C { maskiert = true } else if b == 0x22 {
                let roh = Data("\"".utf8) + daten[r.upperBound..<ende] + Data("\"".utf8)
                return try? JSONSerialization.jsonObject(with: roh, options: .fragmentsAllowed) as? String
            }
            ende += 1
        }
        return nil
    }

    // Erst 64 KB, nur wenn dort keine cwd steht bis 1 MB.
    static func cwdLesen(_ pfad: String) -> String? {
        guard let h = FileHandle(forReadingAtPath: pfad) else { return nil }
        defer { try? h.close() }
        var daten = h.readData(ofLength: 65_536)
        if let c = cwdAus(daten) { return c }
        daten += h.readData(ofLength: 1_048_576 - 65_536)
        return cwdAus(daten)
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
