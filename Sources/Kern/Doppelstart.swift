import Foundation
import Darwin

// Nie zwei Prozesse auf derselben Session-ID, nie eine neue ID beim Fortsetzen, jede ID nur einmal in der Liste.
// Die Entscheidungen sind rein (Argumentlisten, Ausgaben, Listen rein, Ergebnis raus) und lassen sich mit erfundenen Daten prüfen.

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

    // Eigen: Nachkomme der App (Terminal oder Chat dieses Laufs). Waise: PPID 1 und von The Orchestrator gestartet, also ein Chat
    // aus einem früheren Lauf, der seinen letzten Zug zu Ende rechnet. Fremd: alles andere (anderes Terminal, andere App, zweite App).
    public static func art(_ p: ClaudeProzess, eigenePID: Int32, eltern: [Int32: Int32]) -> Art {
        var x = p.ppid, schritte = 0
        while x > 1, schritte < 64 {
            if x == eigenePID { return .eigen }
            x = eltern[x] ?? 0
            schritte += 1
        }
        return p.ppid == 1 && p.ausApp ? .waise : .fremd
    }

    // Wer auf dieser ID läuft. Vorrang: fremd vor eigen vor Waise. Ohne Prozess: frei.
    public static func pruefen(_ id: String, in liste: [ClaudeProzess], eigenePID: Int32, eltern: [Int32: Int32]) -> Lage {
        var lage = Lage.frei
        for p in auf(id, in: liste) {
            let a = art(p, eigenePID: eigenePID, eltern: eltern)
            if a == .fremd { return .belegt(pid: p.pid, art: .fremd) }
            if a == .eigen || lage == .frei { lage = .belegt(pid: p.pid, art: a) }
        }
        return lage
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

    // Vor dem Start: Wer läuft auf dieser ID? Ein eigener Prozess darf bis `warten` Sekunden zu Ende gehen (Fenster eben geschlossen).
    // Beendet nie etwas. Nur aus einem Hintergrund-Thread aufrufen.
    public static func lage(_ id: String, warten: TimeInterval = 3) -> Lage {
        let ende = Date().addingTimeInterval(warten)
        while true {
            let (prozesse, eltern) = liste()
            let l = pruefen(id, in: prozesse, eigenePID: getpid(), eltern: eltern)
            if case .belegt(_, .eigen) = l, Date() < ende { usleep(200_000); continue }
            return l
        }
    }

    // Vor dem Start auf einer bestehenden ID, im Hintergrund. Eine Waise (Chat aus einem früheren App-Lauf) rechnet ihren Zug
    // zu Ende und wird nie beendet: `waise` meldet das Warten, danach alle `takt` Sekunden prüfen, bis sie von selbst endet.
    // `fertig` bekommt die Lage danach (frei, oder belegt von einem eigenen oder fremden Prozess). Blockiert keinen Thread.
    public static func abwarten(_ id: String, takt: TimeInterval = 1, warten: TimeInterval = 3,
                                waise: @escaping () -> Void, fertig: @escaping (Lage) -> Void) {
        let q = DispatchQueue.global(qos: .userInitiated)
        func runde() {
            q.asyncAfter(deadline: .now() + takt) {
                let l = lage(id, warten: 0)
                if case .belegt(_, .waise) = l { runde() } else { fertig(l) }
            }
        }
        q.async {
            let l = lage(id, warten: warten)
            guard case .belegt(_, .waise) = l else { return fertig(l) }
            waise()
            runde()
        }
    }

    // Session-IDs aus `claude agents --json --all`, deren Prozess (pid) eine Waise der App ist. Eine Waise lebt nur, solange
    // sie ihren letzten Zug zu Ende rechnet (stdin ist zu): die Liste zeigt sie als „arbeitet“. Nur aus einem Hintergrund-Thread.
    public static func waisen(agents daten: Data) -> Set<String> {
        guard let anfang = daten.firstIndex(of: UInt8(ascii: "[")),
              let liste = (try? JSONSerialization.jsonObject(with: daten[anfang...])) as? [[String: Any]] else { return [] }
        var puffer: [UInt8] = []
        var ids = Set<String>()
        for e in liste {
            guard let id = e["sessionId"] as? String, let pid = (e["pid"] as? NSNumber)?.int32Value, pid > 1,
                  let p = Prozessliste.eintrag(pid), p.ppid == 1, !p.zombie, p.uid == getuid(),
                  let a = Prozessliste.argumente(pid, puffer: &puffer), sessionID(a.argv) == id,
                  a.env.contains(where: { $0.hasPrefix(marke) }) else { continue }
            ids.insert(id)
        }
        return ids
    }
}

// Fortsetzen einer beendeten Session: immer `claude --bg --resume <id>`, für jede Session (Chat, Terminal, Hintergrund).
// Claude setzt sie im Hintergrund unter derselben ID fort, sie überlebt Cmd+Q. Nur wenn sie doch noch läuft, startet Claude
// eine Kopie mit neuer ID und sagt das. Die Kopie erkennt `kopie` an der kurzen ID, ClaudeAufruf.hintergrund entfernt sie sofort.
public enum Fortsetzen {
    // Argumente für `claude`: neue Hintergrund-Session (id nil) oder Fortsetzen. zusatz: Modell, Modus.
    // name: beim Fortsetzen der eigene Titel aus dem Verlauf (EigenerTitel), sonst vergibt Claude Code einen neuen Agent-Namen.
    public static func argumente(_ id: String?, zusatz: [String] = [], name: String? = nil) -> [String] {
        ["--bg"] + zusatz + (name.map { ["--name", $0] } ?? []) + (id.map { ["--resume", $0] } ?? [])
    }

    // Kurze ID aus der Ausgabe von `claude --bg` („… claude attach <kurz> …“). nil: kein Start.
    public static func kurz(_ ausgabe: String) -> String? {
        guard let r = ausgabe.range(of: "claude attach "),
              let k = ausgabe[r.upperBound...].split(whereSeparator: { $0 == " " || $0 == "\n" }).first else { return nil }
        return String(k)
    }

    // Kopie: die kurze ID gehört nicht zur fortgesetzten Session.
    public static func kopie(_ id: String, kurz: String) -> Bool { !id.hasPrefix(kurz) }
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

    // Waisen und Sessions, auf deren Waise die App wartet: als „arbeitet“ zeigen. Wartende bleiben wartend.
    public static func arbeitend(_ liste: [AgentSession], ids: Set<String>) -> [AgentSession] {
        guard !ids.isEmpty else { return liste }
        return liste.map { s in
            !ids.contains(s.id) || s.wartet || s.beendet || s.arbeitet ? s
                : AgentSession(id: s.id, kurz: s.kurz, name: s.name, cwd: s.cwd, kind: s.kind, state: "working", startedAt: s.startedAt,
                               eigenerTitel: s.eigenerTitel)
        }
    }
}
