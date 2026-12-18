import Foundation
import Darwin

// Nie zwei Prozesse auf derselben Session-ID, nie eine neue ID beim Fortsetzen, jede ID nur einmal in der Liste.
// Die Entscheidungen sind rein (Argumentlisten, Verlaufszeilen, Listen rein, Ergebnis raus) und lassen sich mit erfundenen Daten prüfen.

// Ein claude-Prozess, der auf einer Session-ID läuft.
public struct ClaudeProzess: Equatable {
    public let pid: Int32
    public let ppid: Int32
    public let argumente: [String]
    public let ausApp: Bool   // Umgebung enthält LEITSTAND_FENSTER: The Orchestrator hat ihn gestartet
    public var start: UInt64 = 0

    public init(pid: Int32, ppid: Int32, argumente: [String], ausApp: Bool, start: UInt64 = 0) {
        self.pid = pid; self.ppid = ppid; self.argumente = argumente; self.ausApp = ausApp; self.start = start
    }

    public var sessionID: String? { SessionProzesse.sessionID(argumente) }
}

public enum SessionProzesse {
    public static let marke = "LEITSTAND_FENSTER="

    public enum Art: String { case eigen, waise, fremd }

    public enum Lage: Equatable {
        case frei
        case belegt(pid: Int32, art: Art)
    }

    // claude selbst (nativ oder über node), keine Hülle wie zsh -c „… exec claude …“.
    public static func istClaude(_ argv: [String]) -> Bool {
        guard let erstes = argv.first else { return false }
        let name = (erstes as NSString).lastPathComponent
        if name == "claude" || erstes.contains("/claude/versions/") { return true }
        return name.hasPrefix("node") && argv.count > 1 && argv[1].contains("claude")
    }

    // Session-ID aus --session-id, sonst aus --resume/-r (nicht mit --fork-session, das legt eine neue ID an).
    // Prozesse des Hintergrund-Dienstes (daemon, bg-pty-host, bg-spare) tragen keine Session: nil.
    public static func sessionID(_ argv: [String]) -> String? {
        guard istClaude(argv) else { return nil }
        let rest = Array(argv.dropFirst())
        if rest.first == "daemon" || rest.contains(where: { $0 == "--bg-pty-host" || $0 == "--bg-spare" }) { return nil }
        var feste: String?, resume: String?, fork = false
        var i = 0
        while i < rest.count {
            let a = rest[i]
            let wert = i + 1 < rest.count && !rest[i + 1].hasPrefix("-") ? rest[i + 1] : nil
            switch a {
            case "--session-id": feste = wert; if wert != nil { i += 1 }
            case "--resume", "-r": resume = wert; if wert != nil { i += 1 }
            case "--fork-session": fork = true
            default:
                if a.hasPrefix("--session-id=") { feste = String(a.dropFirst(13)) }
                else if a.hasPrefix("--resume=") { resume = String(a.dropFirst(9)) }
            }
            i += 1
        }
        return feste ?? (fork ? nil : resume)
    }

    // Prozesse auf dieser ID.
    public static func auf(_ id: String, in liste: [ClaudeProzess]) -> [ClaudeProzess] {
        liste.filter { $0.sessionID == id }
    }

    // Eigen: Nachkomme der App (Terminal oder Chat dieses Laufs). Waise: PPID 1 und von The Orchestrator gestartet,
    // also aus einem früheren Lauf, nicht mehr bedienbar. Fremd: alles andere (anderes Terminal, andere App, laufende zweite App).
    public static func art(_ p: ClaudeProzess, eigenePID: Int32, eltern: [Int32: Int32]) -> Art {
        var x = p.ppid, schritte = 0
        while x > 1, schritte < 64 {
            if x == eigenePID { return .eigen }
            x = eltern[x] ?? 0
            schritte += 1
        }
        return p.ppid == 1 && p.ausApp ? .waise : .fremd
    }

    // Was vor dem Start zu tun ist: diese Waisen beenden. hindernis != nil: nicht starten (eigener oder fremder Prozess läuft).
    public static func pruefen(_ id: String, in liste: [ClaudeProzess], eigenePID: Int32, eltern: [Int32: Int32])
        -> (waisen: [ClaudeProzess], hindernis: (pid: Int32, art: Art)?) {
        var waisen: [ClaudeProzess] = []
        var hindernis: (pid: Int32, art: Art)?
        for p in auf(id, in: liste) {
            let a = art(p, eigenePID: eigenePID, eltern: eltern)
            if a == .waise { waisen.append(p) } else if hindernis == nil || a == .fremd { hindernis = (p.pid, a) }
        }
        return (waisen, hindernis)
    }

    // Zeilen wie `ps -axo pid=,ppid=,args=`, nur für Selbsttests. Ein Wort LEITSTAND_FENSTER=… steht für die Umgebung.
    public static func ausText(_ text: String) -> [ClaudeProzess] {
        text.split(separator: "\n").compactMap { zeile in
            let w = zeile.split(whereSeparator: { $0 == " " || $0 == "\t" }).map(String.init)
            guard w.count >= 3, let pid = Int32(w[0]), let ppid = Int32(w[1]) else { return nil }
            let args = Array(w.dropFirst(2))
            return ClaudeProzess(pid: pid, ppid: ppid, argumente: args.filter { !$0.hasPrefix(marke) }, ausApp: args.contains { $0.hasPrefix(marke) })
        }
    }

    // MARK: Live (sysctl). Nur aus einem Hintergrund-Thread aufrufen, außer laeuft(), das ist kurz.

    // claude-Prozesse des eigenen Nutzers mit Session-ID, dazu die Elternkette aller Prozesse.
    public static func liste() -> (prozesse: [ClaudeProzess], eltern: [Int32: Int32]) {
        let alle = Prozessliste.alle()
        var eltern: [Int32: Int32] = [:]
        for e in alle { eltern[e.pid] = e.ppid }
        let ich = getuid(), selbst = getpid()
        var puffer: [UInt8] = []
        var ergebnis: [ClaudeProzess] = []
        for e in alle where e.uid == ich && e.pid != selbst && !e.zombie && e.pid > 1 {
            guard let a = Prozessliste.argumente(e.pid, puffer: &puffer), sessionID(a.argv) != nil else { continue }
            ergebnis.append(ClaudeProzess(pid: e.pid, ppid: e.ppid, argumente: a.argv, ausApp: a.env.contains { $0.hasPrefix(marke) }, start: e.start))
        }
        return (ergebnis, eltern)
    }

    // Läuft schon ein claude-Prozess auf dieser ID? Kurz genug für den Main-Thread (Sicherheitsnetz vor dem Chat-Start).
    public static func laeuft(_ id: String) -> ClaudeProzess? { auf(id, in: liste().prozesse).first }

    // Vor dem Start: Waisen auf dieser ID beenden (samt ihren Kindern). Ein eigener Prozess darf bis `warten` Sekunden
    // zu Ende gehen (Fenster eben geschlossen). Danach frei oder belegt.
    public static func freimachen(_ id: String, stufen: Prozessliste.Stufen = Prozessliste.waise, warten: TimeInterval = 3) -> Lage {
        let ende = Date().addingTimeInterval(warten)
        var runden = 0
        while true {
            let (prozesse, eltern) = liste()
            let p = pruefen(id, in: prozesse, eigenePID: getpid(), eltern: eltern)
            if let h = p.hindernis {
                if h.art == .eigen, Date() < ende { usleep(200_000); continue }
                return .belegt(pid: h.pid, art: h.art)
            }
            guard let w = p.waisen.first else { return .frei }
            runden += 1
            if runden > 3 || !Prozessliste.baumBeenden(p.waisen.map(\.pid), stufen: stufen) { return .belegt(pid: w.pid, art: .waise) }
        }
    }
}

// Wie eine beendete Session fortgesetzt wird. Nur Hintergrund-Sessions (sessionKind "bg" im Verlauf) behalten mit
// `claude --bg --resume` ihre ID. Alle anderen (Chat, Terminal) setzt die App mit `claude --resume <id>` fort.
public enum Fortsetzen: String {
    case hintergrund, vordergrund

    static let marke = Data(#""sessionKind":"bg""#.utf8)

    public static func art(verlauf: Data) -> Fortsetzen { verlauf.range(of: marke) != nil ? .hintergrund : .vordergrund }

    public static func argumente(_ art: Fortsetzen, id: String) -> [String] {
        art == .hintergrund ? ["--bg", "--resume", id] : ["--resume", id]
    }

    // Verlaufsdatei der Session in Stücken lesen, beim ersten Treffer aufhören. Ohne Datei: vordergrund.
    // Nur aus einem Hintergrund-Thread aufrufen (große Verläufe).
    public static func art(id: String, cwd: String) -> Fortsetzen {
        guard let ordner = Mitschrift.projektOrdner(sessionID: id, cwd: cwd) else { return .vordergrund }
        return art(pfad: "\(ordner)/\(id).jsonl")
    }

    public static func art(pfad: String, stueck: Int = 4 << 20) -> Fortsetzen {
        guard let h = FileHandle(forReadingAtPath: pfad) else { return .vordergrund }
        defer { try? h.close() }
        var rest = Data()
        while true {
            let d = h.readData(ofLength: stueck)
            if d.isEmpty { return .vordergrund }
            let teil = rest + d
            if teil.range(of: marke) != nil { return .hintergrund }
            rest = Data(teil.suffix(marke.count - 1))
        }
    }
}

// Liste für die Übersicht: jede Session-ID höchstens einmal, egal aus wie vielen Quellen.
public enum SessionListe {
    // Vorrang: laufend vor beendet, dann Chat im Fenster vor `claude agents`, dann wartend vor arbeitend vor ruhend, dann die jüngste.
    // Die Reihenfolge bleibt die der Eingabe (agents, beendet, Chats), je ID an der Stelle des Gewinners.
    public static func entdoppeln(agents: [AgentSession], beendet: [AgentSession], chats: [AgentSession]) -> [AgentSession] {
        let alle = agents.map { ($0, 1) } + beendet.map { ($0, 2) } + chats.map { ($0, 0) }
        func rang(_ s: AgentSession, _ quelle: Int) -> (Int, Int, Int, Double) {
            (s.beendet ? 1 : 0, quelle, s.wartet ? 0 : s.arbeitet ? 1 : 2, -s.startedAt)
        }
        var bester: [String: Int] = [:]
        for (i, (s, q)) in alle.enumerated() {
            if let b = bester[s.id], rang(alle[b].0, alle[b].1) <= rang(s, q) { continue }
            bester[s.id] = i
        }
        return alle.indices.filter { bester[alle[$0].0.id] == $0 }.map { alle[$0].0 }
    }
}
