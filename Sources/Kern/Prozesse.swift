import Foundation
import Darwin

// Prozessliste des Rechners (sysctl, ohne ps) und stufenweises Beenden samt Kindprozessen.
// Wer auf welcher Session-ID läuft, entscheidet SessionProzesse (Doppelstart.swift) aus den Argumenten.

public enum Prozessliste {
    public struct Eintrag: Equatable {
        public let pid: Int32
        public let ppid: Int32
        public let uid: uid_t
        public let start: UInt64     // Startzeit in Mikrosekunden: schützt vor einer neu vergebenen PID
        public let zombie: Bool
    }

    // Alle Prozesse. Leer, wenn sysctl scheitert.
    public static func alle() -> [Eintrag] {
        var mib: [Int32] = [CTL_KERN, KERN_PROC, KERN_PROC_ALL, 0]
        var groesse = 0
        guard sysctl(&mib, 4, nil, &groesse, nil, 0) == 0, groesse > 0 else { return [] }
        let schritt = MemoryLayout<kinfo_proc>.stride
        var puffer = [kinfo_proc](repeating: kinfo_proc(), count: groesse / schritt + 32)
        groesse = puffer.count * schritt
        guard sysctl(&mib, 4, &puffer, &groesse, nil, 0) == 0 else { return [] }
        return puffer.prefix(groesse / schritt).map(eintrag)
    }

    public static func eintrag(_ pid: Int32) -> Eintrag? {
        var mib: [Int32] = [CTL_KERN, KERN_PROC, KERN_PROC_PID, pid]
        var k = kinfo_proc()
        var groesse = MemoryLayout<kinfo_proc>.stride
        guard sysctl(&mib, 4, &k, &groesse, nil, 0) == 0, groesse > 0, k.kp_proc.p_pid == pid else { return nil }
        return eintrag(k)
    }

    static func eintrag(_ k: kinfo_proc) -> Eintrag {
        let t = k.kp_proc.p_un.__p_starttime
        return Eintrag(pid: k.kp_proc.p_pid, ppid: k.kp_eproc.e_ppid, uid: k.kp_eproc.e_ucred.cr_uid,
                       start: UInt64(max(0, t.tv_sec)) * 1_000_000 + UInt64(max(0, t.tv_usec)), zombie: k.kp_proc.p_stat == SZOMB)
    }

    // Lebt der Prozess noch, und ist es noch derselbe (gleiche Startzeit)? Ein Zombie zählt als beendet.
    public static func lebt(_ e: Eintrag) -> Bool {
        guard let jetzt = eintrag(e.pid) else { return false }
        return !jetzt.zombie && jetzt.start == e.start
    }

    // Argumente und Umgebung eines Prozesses (KERN_PROCARGS2). Nur für Prozesse desselben Nutzers lesbar, sonst nil.
    public static func argumente(_ pid: Int32, puffer: inout [UInt8]) -> (argv: [String], env: [String])? {
        if puffer.isEmpty {
            var mib: [Int32] = [CTL_KERN, KERN_ARGMAX]
            var argmax: Int32 = 0
            var g = MemoryLayout<Int32>.size
            guard sysctl(&mib, 2, &argmax, &g, nil, 0) == 0, argmax > 0 else { return nil }
            puffer = [UInt8](repeating: 0, count: Int(argmax))
        }
        var mib: [Int32] = [CTL_KERN, KERN_PROCARGS2, pid]
        var groesse = puffer.count
        guard sysctl(&mib, 3, &puffer, &groesse, nil, 0) == 0, groesse > MemoryLayout<Int32>.size else { return nil }
        return zerlegen(puffer, groesse)
    }

    // Aufbau: argc (Int32), Programmpfad, Nullbytes, argv[0..<argc], dann die Umgebung bis zu einem leeren Eintrag.
    static func zerlegen(_ b: [UInt8], _ n: Int) -> (argv: [String], env: [String])? {
        let argc = Int(b.withUnsafeBytes { $0.loadUnaligned(as: Int32.self) })
        var i = MemoryLayout<Int32>.size
        while i < n, b[i] != 0 { i += 1 }   // Programmpfad
        while i < n, b[i] == 0 { i += 1 }   // Auffüllung
        func naechster() -> String? {
            guard i < n else { return nil }
            let a = i
            while i < n, b[i] != 0 { i += 1 }
            let s = String(decoding: b[a..<i], as: UTF8.self)
            i += 1
            return s
        }
        var argv: [String] = []
        while argv.count < argc, let s = naechster() { argv.append(s) }
        var env: [String] = []
        while let s = naechster(), !s.isEmpty { env.append(s) }
        return (argv, env)
    }

    // Alle Nachkommen von pid in der Liste (Kinder, Enkel, …).
    public static func nachkommen(_ pid: Int32, in liste: [Eintrag]) -> [Eintrag] {
        var kinder: [Int32: [Eintrag]] = [:]
        for e in liste where e.pid != e.ppid { kinder[e.ppid, default: []].append(e) }
        var ergebnis: [Eintrag] = [], offen = [pid], gesehen: Set<Int32> = [pid]
        while let p = offen.popLast() {
            for k in kinder[p] ?? [] where gesehen.insert(k.pid).inserted {
                ergebnis.append(k)
                offen.append(k.pid)
            }
        }
        return ergebnis
    }

    public typealias Stufen = [(signal: Int32, frist: TimeInterval)]
    // App-Ende im Main-Thread: kurz, mit den Kindern (rest) höchstens etwa 2,4 s.
    public static let appEnde: Stufen = [(SIGINT, 0.8), (SIGTERM, 0.5), (SIGKILL, 0.3)]
    public static let rest: Stufen = [(SIGTERM, 0.5), (SIGKILL, 0.3)]

    // Alle Ziele gleichzeitig Stufe für Stufe beenden. Liefert die, die danach noch leben.
    @discardableResult
    public static func beenden(_ ziele: [Eintrag], stufen: Stufen) -> [Eintrag] {
        var offen = ziele.filter(lebt)
        for (signal, frist) in stufen where !offen.isEmpty {
            for z in offen { kill(z.pid, signal) }
            let ende = Date().addingTimeInterval(frist)
            repeat {
                usleep(20_000)
                offen = offen.filter(lebt)
            } while !offen.isEmpty && Date() < ende
        }
        return offen
    }

    // Prozesse samt ihren Kindern beenden: erst die Wurzeln, danach alles aus ihrem Baum, das noch lebt
    // (MCP-Server, Shells). So bleibt kein Kind mit PPID 1 zurück. true = alles beendet.
    @discardableResult
    public static func baumBeenden(_ pids: [Int32], stufen: Stufen, rest restStufen: Stufen = rest) -> Bool {
        let liste = alle()
        let wurzeln = liste.filter { pids.contains($0.pid) && !$0.zombie }
        guard !wurzeln.isEmpty else { return true }
        let baum = wurzeln.flatMap { nachkommen($0.pid, in: liste) }
        let uebrig = beenden(wurzeln, stufen: stufen)
        // Kinder, die währenddessen noch etwas gestartet haben, gehören dazu.
        let neu = alle()
        var kinder = baum.filter(lebt)
        for k in kinder { kinder += nachkommen(k.pid, in: neu).filter { n in !kinder.contains { $0.pid == n.pid } } }
        let restKinder = beenden(kinder, stufen: restStufen)
        return uebrig.isEmpty && restKinder.isEmpty
    }
}

// Chat-Kindprozesse der App (claude -p), auch die aus schon geschlossenen Fenstern. Was beim App-Ende mit ihnen geschieht,
// entscheidet die Einstellung „Cmd+Q beendet Chats“ (appEnde): alle synchron beenden, oder loslassen.
public enum Kindprozesse {
    nonisolated(unsafe) static var liste: [Int32: (prozess: Process, stdinZu: (() -> Void)?)] = [:]
    static let sperre = NSLock()
    // Nach loslassen(): die App endet gleich, nichts beendet mehr einen Chat-Prozess (verzögertes Abbrechen, deinit).
    nonisolated(unsafe) public private(set) static var losgelassen = false

    // stdinZu: schließt stdin in der Reihenfolge der Schreibvorgänge. Ohne: das Schreibende der stdin-Pipe direkt schließen.
    public static func eintragen(_ p: Process, stdinZu: (() -> Void)? = nil) {
        sperre.lock(); liste[p.processIdentifier] = (p, stdinZu); sperre.unlock()
    }

    public static func austragen(_ p: Process) {
        sperre.lock(); liste[p.processIdentifier] = nil; sperre.unlock()
    }

    public static var pids: [Int32] {
        sperre.lock(); defer { sperre.unlock() }
        return liste.values.map(\.prozess).filter(\.isRunning).map(\.processIdentifier)
    }

    // Aus applicationWillTerminate (Cmd+Q, Signale, letztes Fenster zu). beenden: Einstellung „Cmd+Q beendet Chats“.
    public static func appEnde(beenden: Bool) {
        if beenden { alleBeenden() } else { loslassen() }
    }

    // Synchron: SIGINT, SIGTERM, SIGKILL mit kurzen Fristen, danach ihre Kinder. Blockiert höchstens etwa 2,4 s.
    @discardableResult
    public static func alleBeenden(stufen: Prozessliste.Stufen = Prozessliste.appEnde) -> Bool {
        let p = pids
        guard !p.isEmpty else { return true }
        return Prozessliste.baumBeenden(p, stufen: stufen)
    }

    // Kein Signal. Nur die eigene Seite der Verbindung schließen: stdin zu. Ein ruhender Chat endet sofort, einer mitten im Zug
    // rechnet ihn zu Ende und endet dann von selbst (danach Waise mit PPID 1). Seine Ausgabe liest ab jetzt ein /bin/cat nach
    // /dev/null mit: Endet die App, schreibt Claude sonst in eine Pipe ohne Leser (EPIPE, SIGPIPE) und bricht den Zug ab.
    public static func loslassen() {
        sperre.lock()
        losgelassen = true
        let offen = liste.values.filter { $0.prozess.isRunning }
        sperre.unlock()
        for (p, stdinZu) in offen {
            for rohr in [p.standardOutput, p.standardError] {
                guard let r = rohr as? Pipe else { continue }
                let leser = Process()
                leser.executableURL = URL(fileURLWithPath: "/bin/cat")
                leser.standardInput = r.fileHandleForReading   // FileHandle, nicht Pipe: die App behält ihr Leseende bis zum Schluss
                leser.standardOutput = FileHandle.nullDevice
                leser.standardError = FileHandle.nullDevice
                try? leser.run()
            }
            if let stdinZu { stdinZu() } else { try? (p.standardInput as? Pipe)?.fileHandleForWriting.close() }
        }
    }
}
