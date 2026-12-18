import Foundation
import Darwin
import Kern

// Selbsttest gegen doppelte Sessions. Nur erfundene IDs und Prozesse: Erkennung aus einer erfundenen Prozessliste,
// --resume oder --bg --resume aus erfundenen Verlaufszeilen, Entdoppeln der Liste. Dann live mit harmlosen Prozessen
// (dieses Programm unter dem Namen „claude“ mit einem sleep-Kind), nie mit echten claude-Prozessen: Waise beenden (SIGINT, SIGTERM, SIGKILL samt Kind),
// eigener und fremder Prozess bleiben, Chat-Kindprozesse beim App-Ende.
func doppelSelbsttest() {
    var geprueft = 0
    func pruef(_ ok: Bool, _ was: String) { precondition(ok, "Doppelstart: " + was); geprueft += 1 }

    // MARK: Erkennung aus erfundener Prozessliste
    let a = "00000000-0000-4000-8000-0000000000a1", b = "00000000-0000-4000-8000-0000000000b2"
    let c = "00000000-0000-4000-8000-0000000000c3", d = "00000000-0000-4000-8000-0000000000d4"
    let liste = SessionProzesse.ausText("""
    101 1 /Users/beispiel/.local/bin/claude -p --input-format stream-json --session-id \(a) --name Beispiel LEITSTAND_FENSTER=f1
    102 501 claude --resume \(a)
    103 1 claude --resume \(b)
    104 501 /bin/zsh -l -i -c cd /tmp/beispiel && exec claude --resume \(c)
    105 502 claude attach 00000000
    106 503 claude bg-pty-host --bg-pty-host /tmp/beispiel.sock 200 50 -- /Users/beispiel/.local/share/claude/versions/9.9.9 --resume \(c)
    107 1 claude --resume \(c) --fork-session LEITSTAND_FENSTER=f2
    108 1 /usr/local/bin/node /usr/local/lib/node_modules/@anthropic-ai/claude-code/cli.js --resume=\(d) LEITSTAND_FENSTER=f3
    109 900 claude -r \(b)
    110 1 claude -r --model haiku LEITSTAND_FENSTER=f4
    """)
    pruef(liste.count == 10, "zehn Zeilen gelesen")
    pruef(liste.map(\.sessionID) == [a, a, b, nil, nil, nil, nil, d, b, nil], "Session-ID je Zeile: \(liste.map { $0.sessionID?.suffix(2) ?? "-" })")
    pruef(liste[0].ausApp && !liste[1].ausApp && liste[0].argumente.last == "Beispiel", "Umgebungsmarke getrennt von den Argumenten")
    pruef(SessionProzesse.auf(a, in: liste).map(\.pid) == [101, 102], "zwei Prozesse auf derselben ID")
    // App = PID 500, ihr Terminal-Kind 501 (zsh vor exec), 502/503 gehören zu anderen.
    let eltern: [Int32: Int32] = [501: 500, 500: 1, 502: 1, 503: 1, 900: 1]
    func art(_ pid: Int32) -> SessionProzesse.Art { SessionProzesse.art(liste.first { $0.pid == pid }!, eigenePID: 500, eltern: eltern) }
    pruef(art(101) == .waise && art(102) == .eigen && art(103) == .fremd && art(109) == .fremd && art(108) == .waise,
          "Waise nur mit PPID 1 und Marke, eigen über die Elternkette")
    let pa = SessionProzesse.pruefen(a, in: liste, eigenePID: 500, eltern: eltern)
    pruef(pa.waisen.map(\.pid) == [101] && pa.hindernis?.pid == 102 && pa.hindernis?.art == .eigen, "Waise beenden, eigener Prozess hindert")
    let pb = SessionProzesse.pruefen(b, in: liste, eigenePID: 500, eltern: eltern)
    pruef(pb.waisen.isEmpty && pb.hindernis?.art == .fremd, "fremder Prozess hindert, wird nicht beendet")
    let pd = SessionProzesse.pruefen(d, in: liste, eigenePID: 500, eltern: eltern)
    pruef(pd.waisen.map(\.pid) == [108] && pd.hindernis == nil, "nur Waise: beenden, dann frei")
    let pf = SessionProzesse.pruefen("00000000-0000-4000-8000-0000000000ff", in: liste, eigenePID: 500, eltern: eltern)
    pruef(pf.waisen.isEmpty && pf.hindernis == nil, "unbekannte ID ist frei")

    // MARK: --resume oder --bg --resume aus erfundenen Verlaufszeilen
    func z(_ o: [String: Any]) -> String { String(decoding: (try? JSONSerialization.data(withJSONObject: o, options: [.sortedKeys])) ?? Data(), as: UTF8.self) }
    let chatVerlauf = [z(["type": "custom-title", "customTitle": "Beispiel"]),
                       z(["type": "user", "entrypoint": "sdk-cli", "sessionId": a, "message": ["role": "user", "content": "Hallo"]]),
                       z(["type": "assistant", "entrypoint": "cli", "sessionId": a, "message": ["content": [["type": "text", "text": "sessionKind bg"]]]])]
        .joined(separator: "\n") + "\n"
    let bgVerlauf = [z(["type": "custom-title", "customTitle": "Beispiel"]),
                     z(["type": "user", "entrypoint": "cli", "sessionKind": "bg", "sessionId": b, "message": ["role": "user", "content": "Hallo"]])]
        .joined(separator: "\n") + "\n"
    pruef(Fortsetzen.art(verlauf: Data(chatVerlauf.utf8)) == .vordergrund, "Chat-Verlauf ohne sessionKind: --resume")
    pruef(Fortsetzen.art(verlauf: Data(bgVerlauf.utf8)) == .hintergrund, "Verlauf mit sessionKind bg: --bg --resume")
    pruef(Fortsetzen.argumente(.vordergrund, id: a) == ["--resume", a] && Fortsetzen.argumente(.hintergrund, id: b) == ["--bg", "--resume", b], "Argumente")
    let tmp = NSTemporaryDirectory() + "orchestrator-doppel-\(getpid())"
    try? FileManager.default.createDirectory(atPath: tmp, withIntermediateDirectories: true)
    try? (chatVerlauf + chatVerlauf).write(toFile: tmp + "/chat.jsonl", atomically: true, encoding: .utf8)
    try? (chatVerlauf + bgVerlauf).write(toFile: tmp + "/bg.jsonl", atomically: true, encoding: .utf8)
    // Kleine Stücke: die Marke liegt über einer Stückgrenze.
    pruef(Fortsetzen.art(pfad: tmp + "/bg.jsonl", stueck: 7) == .hintergrund && Fortsetzen.art(pfad: tmp + "/bg.jsonl") == .hintergrund, "Datei in Stücken: Marke über der Grenze")
    pruef(Fortsetzen.art(pfad: tmp + "/chat.jsonl", stueck: 7) == .vordergrund && Fortsetzen.art(pfad: tmp + "/fehlt.jsonl") == .vordergrund, "Datei ohne Marke oder fehlend: --resume")
    try? FileManager.default.removeItem(atPath: tmp)

    // MARK: Entdoppeln der Liste
    func s(_ id: String, _ kind: String, _ state: String, _ start: Double) -> AgentSession {
        AgentSession(id: id, kurz: String(id.suffix(8)), name: "\(kind)-\(state)", cwd: "/tmp/beispiel", kind: kind, state: state, startedAt: start)
    }
    let agents = [s(a, "interactive", "idle", 10), s(a, "interactive", "working", 20), s(b, "background", "done", 30)]
    let beendet = [s(a, "beendet", "beendet", 40), s(c, "beendet", "beendet", 50)]
    let chats = [s(b, "interactive", "idle", 5)]
    let e = SessionListe.entdoppeln(agents: agents, beendet: beendet, chats: chats)
    pruef(e.map(\.id) == [a, c, b], "jede ID einmal: \(e.map { $0.id.suffix(2) })")
    pruef(e[0].state == "working" && e[2].name == "interactive-idle" && e[2].startedAt == 5, "laufend vor beendet, Chat vor agents, arbeitend vor ruhend")
    let nurBeendet = SessionListe.entdoppeln(agents: [], beendet: [s(c, "beendet", "beendet", 1), s(c, "beendet", "beendet", 2)], chats: [])
    pruef(nurBeendet.count == 1 && nurBeendet[0].startedAt == 2, "zwei Verläufe einer ID: die jüngste")
    pruef(SessionListe.entdoppeln(agents: agents, beendet: [], chats: []).count == 2, "zwei agents-Einträge einer ID: einer")

    // MARK: Live mit harmlosen Prozessen
    let t0 = Date()
    let echt = SessionProzesse.liste()
    let ms = Int(Date().timeIntervalSince(t0) * 1000)
    print("prozessliste: \(echt.eltern.count) Prozesse, \(echt.prozesse.count) mit Session-ID, \(ms) ms")
    pruef(!echt.eltern.isEmpty && echt.eltern[getpid()] == getppid(), "Prozessliste per sysctl")

    let marke = "00000000-0000-4000-8000-5e1b57e57"   // erfundene IDs, Endung je Fall
    let (w1, w2, w3, w4) = (marke + "001", marke + "002", marke + "003", marke + "004")
    // Testprozess: dieses Programm unter dem Namen „claude“. Kein Systemprogramm wie bash: nur bei solchen gibt macOS die Umgebung heraus.
    let selbst = Bundle.main.executablePath ?? CommandLine.arguments[0]
    func schlaefer(_ fallen: String, _ rest: String) -> String {
        "exec -a claude '\(selbst.replacingOccurrences(of: "'", with: "'\\''"))' --doppel-schlaefer \(fallen) \(rest)"
    }
    // Startet über eine Unter-Shell, die sofort endet: der Prozess bekommt PPID 1 (Waise). mitMarke: LEITSTAND_FENSTER gesetzt.
    func waise(_ id: String, falle: String, mitMarke: Bool) {
        let umgebung = mitMarke ? "export LEITSTAND_FENSTER=selbsttest" : "unset LEITSTAND_FENSTER"
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/bin/bash")
        p.arguments = ["-c", "( \(umgebung); \(schlaefer(falle, "--resume \(id)")) & )"]
        p.standardOutput = FileHandle.nullDevice
        p.standardError = FileHandle.nullDevice
        try? p.run()
        p.waitUntilExit()
    }
    func warteAuf(_ id: String) -> ClaudeProzess? {
        for _ in 0..<100 {
            if let p = SessionProzesse.auf(id, in: SessionProzesse.liste().prozesse).first,
               !Prozessliste.nachkommen(p.pid, in: Prozessliste.alle()).isEmpty { return p }
            usleep(20_000)
        }
        return nil
    }
    func uebrig() -> [Int32] {
        var puffer: [UInt8] = []
        return Prozessliste.alle().filter { e in
            e.uid == getuid() && !e.zombie && (Prozessliste.argumente(e.pid, puffer: &puffer)?.argv.contains { $0 == "3017" || $0 == "3018" || $0.hasPrefix(marke) } ?? false)
        }.map(\.pid)
    }
    let kurz: Prozessliste.Stufen = [(SIGINT, 0.4), (SIGTERM, 0.4), (SIGKILL, 0.4)]

    // Waise, die SIGINT ignoriert: SIGTERM beendet sie, danach ihr sleep-Kind (sonst PPID 1).
    waise(w1, falle: "INT", mitMarke: true)
    let p1 = warteAuf(w1)
    pruef(p1?.ppid == 1 && p1?.ausApp == true, "Testwaise 1 läuft mit PPID 1 und Marke")
    var t = Date()
    pruef(SessionProzesse.freimachen(w1, stufen: kurz, warten: 0) == .frei, "Waise 1 beendet, ID frei")
    print("waise 1 (ignoriert SIGINT): \(Int(Date().timeIntervalSince(t) * 1000)) ms")
    // Waise, die SIGINT und SIGTERM ignoriert (ihr Kind auch): erst SIGKILL, dann das Kind mit SIGKILL.
    waise(w2, falle: "INT,TERM", mitMarke: true)
    pruef(warteAuf(w2) != nil, "Testwaise 2 läuft")
    t = Date()
    pruef(SessionProzesse.freimachen(w2, stufen: kurz, warten: 0) == .frei, "Waise 2 mit SIGKILL beendet, ID frei")
    print("waise 2 (ignoriert SIGINT und SIGTERM): \(Int(Date().timeIntervalSince(t) * 1000)) ms")
    usleep(100_000)
    pruef(uebrig().isEmpty, "kein Testprozess und kein Kind übrig: \(uebrig())")

    // Fremder Prozess (PPID 1 ohne Marke): bleibt, Start abgelehnt.
    waise(w3, falle: "INT", mitMarke: false)
    let p3 = warteAuf(w3)
    pruef(p3.map { SessionProzesse.freimachen(w3, stufen: kurz, warten: 0) == .belegt(pid: $0.pid, art: .fremd) } ?? false, "fremder Prozess: belegt, nicht beendet")
    pruef(p3.map { Prozessliste.eintrag($0.pid) != nil } ?? false, "fremder Prozess lebt noch")

    // Eigener Prozess (Kind dieses Tests): belegt, nicht beendet.
    let eigen = Process()
    eigen.executableURL = URL(fileURLWithPath: "/bin/bash")
    eigen.arguments = ["-c", "export LEITSTAND_FENSTER=selbsttest; " + schlaefer("keine", "--resume \(w4)")]
    try? eigen.run()
    let p4 = warteAuf(w4)
    pruef(p4.map { SessionProzesse.freimachen(w4, stufen: kurz, warten: 0.2) == .belegt(pid: $0.pid, art: .eigen) } ?? false, "eigener Prozess: belegt, nicht beendet")
    // Aufräumen der beiden absichtlich belassenen Testprozesse (mit Kindern).
    Prozessliste.baumBeenden([p3?.pid, p4?.pid].compactMap { $0 }, stufen: [(SIGTERM, 0.5), (SIGKILL, 0.5)])
    eigen.waitUntilExit()

    // App-Ende: Chat-Kindprozess (ignoriert SIGINT, Kind ignoriert nichts) synchron beendet, nichts bleibt mit PPID 1.
    let chat = Process()
    chat.executableURL = URL(fileURLWithPath: "/bin/bash")
    chat.arguments = ["-c", schlaefer("INT", "-p --session-id \(marke)005")]
    chat.standardInput = Pipe()
    try? chat.run()
    pruef(warteAuf(marke + "005") != nil, "Test-Chat läuft")
    Kindprozesse.eintragen(chat)
    t = Date()
    pruef(Kindprozesse.alleBeenden(), "App-Ende beendet den Chat-Prozess")
    let dauer = Date().timeIntervalSince(t)
    print("app-ende: \(Int(dauer * 1000)) ms")
    pruef(dauer < 3, "App-Ende blockiert kurz (\(dauer) s)")
    chat.waitUntilExit()
    Kindprozesse.austragen(chat)
    usleep(100_000)
    pruef(uebrig().isEmpty, "nach allem kein Testprozess übrig: \(uebrig())")

    print("Selbsttest Doppelstart \(geprueft)/\(geprueft) grün")
}

// Testprozess (dieses Programm, per exec -a als „claude“ gestartet): ignoriert die genannten Signale (INT, TERM),
// startet ein sleep-Kind, das sie erbt, und wartet, bis man ihn beendet.
func doppelSchlaefer(_ fallen: String) -> Never {
    for f in fallen.split(separator: ",") {
        if f == "INT" { signal(SIGINT, SIG_IGN) }
        if f == "TERM" { signal(SIGTERM, SIG_IGN) }
    }
    var pid: pid_t = 0
    var argv: [UnsafeMutablePointer<CChar>?] = [strdup("sleep"), strdup("3017"), nil]
    var env: [UnsafeMutablePointer<CChar>?] = [nil]
    _ = posix_spawn(&pid, "/bin/sleep", nil, nil, &argv, &env)
    while true { pause() }
}
