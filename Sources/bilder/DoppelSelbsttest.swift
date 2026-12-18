import Foundation
import Darwin
import Kern

// Selbsttest gegen doppelte Sessions. Nur erfundene IDs und Prozesse: Erkennung aus einer erfundenen Prozessliste,
// Fortsetzen immer mit --bg --resume, Kopie erkennen, Entdoppeln der Liste, Waisen als „arbeitet“, Einstellung „Cmd+Q beendet Chats“.
// Dann live mit harmlosen Prozessen (dieses Programm unter dem Namen „claude“), nie mit echten claude-Prozessen:
// Waise wird nie beendet, Fortsetzen erst nach ihrem Ende, eigener und fremder Prozess bleiben, App-Ende mit AN und mit AUS.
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
    func lage(_ id: String) -> SessionProzesse.Lage { SessionProzesse.pruefen(id, in: liste, eigenePID: 500, eltern: eltern) }
    pruef(lage(a) == .belegt(pid: 102, art: .eigen), "Waise und eigener Prozess: der eigene hindert")
    pruef(lage(b) == .belegt(pid: 103, art: .fremd), "fremder Prozess hindert, wird nicht beendet")
    pruef(lage(d) == .belegt(pid: 108, art: .waise), "nur Waise: belegt, wird abgewartet, nicht beendet")
    pruef(lage("00000000-0000-4000-8000-0000000000ff") == .frei, "unbekannte ID ist frei")

    // MARK: Fortsetzen immer mit --bg --resume, Kopie erkennen
    pruef(Fortsetzen.argumente(a) == ["--bg", "--resume", a] && Fortsetzen.argumente(b) == ["--bg", "--resume", b], "Fortsetzen immer --bg --resume")
    pruef(Fortsetzen.argumente(c, zusatz: ["--model", "haiku"]) == ["--bg", "--model", "haiku", "--resume", c]
          && Fortsetzen.argumente(nil, zusatz: ["--name", "Beispiel"]) == ["--bg", "--name", "Beispiel"], "Zusatz vor --resume, neue Session ohne --resume")
    let kurzA = String(a.prefix(8))
    pruef(Fortsetzen.kurz("Started in the background.\n  claude attach \(kurzA)\n") == kurzA && Fortsetzen.kurz("Workspace not trusted\n") == nil, "kurze ID aus der Ausgabe")
    pruef(!Fortsetzen.kopie(a, kurz: kurzA) && Fortsetzen.kopie(a, kurz: "5e1b57e5"), "Kopie an fremder kurzer ID erkannt")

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
    let w = SessionListe.arbeitend([s(a, "interactive", "", 1), s(b, "interactive", "blocked", 2), s(c, "beendet", "beendet", 3), s(d, "interactive", "", 4)], ids: [a, b, c])
    pruef(w.map(\.state) == ["working", "blocked", "beendet", ""], "Waise arbeitet, wartende bleibt wartend, andere unverändert: \(w.map(\.state))")

    // MARK: Einstellung „Cmd+Q beendet Chats“
    let suite = "doppel-selbsttest-\(UUID().uuidString)"
    let ud = UserDefaults(suiteName: suite)!
    pruef(AppEinstellungen(defaults: ud, umgebung: [:]).cmdQBeendetChats == false, "Einstellung Cmd+Q beendet Chats Standard AUS")
    AppEinstellungen(defaults: ud, umgebung: [:]).cmdQBeendetChats = true
    pruef(AppEinstellungen(defaults: ud, umgebung: [:]).cmdQBeendetChats == true, "Einstellung wird gespeichert")
    ud.removePersistentDomain(forName: suite)

    // MARK: Live mit harmlosen Prozessen
    let t0 = Date()
    let echt = SessionProzesse.liste()
    let ms = Int(Date().timeIntervalSince(t0) * 1000)
    print("prozessliste: \(echt.eltern.count) Prozesse, \(echt.prozesse.count) mit Session-ID, \(ms) ms")
    pruef(!echt.eltern.isEmpty && echt.eltern[getpid()] == getppid(), "Prozessliste per sysctl")

    let marke = "00000000-0000-4000-8000-5e1b57e57"   // erfundene IDs, Endung je Fall
    let (w1, w2, w3, w4) = (marke + "001", marke + "002", marke + "003", marke + "004")
    let tmp = NSTemporaryDirectory() + "orchestrator-doppel-\(getpid())"
    try? FileManager.default.createDirectory(atPath: tmp, withIntermediateDirectories: true)
    // Testprozess: dieses Programm unter dem Namen „claude“. Kein Systemprogramm wie bash: nur bei solchen gibt macOS die Umgebung heraus.
    let selbst = Bundle.main.executablePath ?? CommandLine.arguments[0]
    func alsClaude(_ rest: String) -> String { "exec -a claude '\(selbst.replacingOccurrences(of: "'", with: "'\\''"))' \(rest)" }
    // Startet über eine Unter-Shell, die sofort endet: der Prozess bekommt PPID 1 (Waise). mitMarke: LEITSTAND_FENSTER gesetzt.
    func waise(_ befehl: String, mitMarke: Bool) {
        let umgebung = mitMarke ? "export LEITSTAND_FENSTER=selbsttest" : "unset LEITSTAND_FENSTER"
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/bin/bash")
        p.arguments = ["-c", "( \(umgebung); \(alsClaude(befehl)) & )"]
        p.standardOutput = FileHandle.nullDevice
        p.standardError = FileHandle.nullDevice
        try? p.run()
        p.waitUntilExit()
    }
    // kind: erst zählen, wenn auch das sleep-Kind läuft (Schläfer).
    func warteAuf(_ id: String, kind: Bool = true) -> ClaudeProzess? {
        for _ in 0..<100 {
            if let p = SessionProzesse.auf(id, in: SessionProzesse.liste().prozesse).first,
               !kind || !Prozessliste.nachkommen(p.pid, in: Prozessliste.alle()).isEmpty { return p }
            usleep(20_000)
        }
        return nil
    }
    func lebt(_ p: ClaudeProzess?) -> Bool { p.flatMap { Prozessliste.eintrag($0.pid) }.map { !$0.zombie } ?? false }
    func uebrig() -> [Int32] {
        var puffer: [UInt8] = []
        return Prozessliste.alle().filter { e in
            e.uid == getuid() && !e.zombie && (Prozessliste.argumente(e.pid, puffer: &puffer)?.argv.contains { $0 == "3017" || $0 == "3018" || $0.hasPrefix(marke) } ?? false)
        }.map(\.pid)
    }
    // Leser (/bin/cat), die dieser Test über loslassen gestartet hat.
    func leser() -> [Int32] {
        var puffer: [UInt8] = []
        return Prozessliste.alle().filter { e in
            e.ppid == getpid() && !e.zombie && Prozessliste.argumente(e.pid, puffer: &puffer)?.argv == ["/bin/cat"]
        }.map(\.pid)
    }
    func msSeit(_ seit: Date) -> Int { Int(Date().timeIntervalSince(seit) * 1000) }

    // Waise (PPID 1, Marke), ignoriert SIGINT: belegt die ID und wird nie beendet.
    waise("--doppel-schlaefer INT --resume \(w1)", mitMarke: true)
    let p1 = warteAuf(w1)
    pruef(p1?.ppid == 1 && p1?.ausApp == true, "Testwaise läuft mit PPID 1 und Marke")
    pruef(p1.map { SessionProzesse.lage(w1, warten: 0) == .belegt(pid: $0.pid, art: .waise) } ?? false, "Waise: belegt")
    usleep(200_000)
    pruef(lebt(p1), "Waise wird beim Prüfen nicht beendet")

    // Fremder Prozess (PPID 1 ohne Marke): bleibt, Start abgelehnt.
    waise("--doppel-schlaefer INT --resume \(w3)", mitMarke: false)
    let p3 = warteAuf(w3)
    pruef(p3.map { SessionProzesse.lage(w3, warten: 0) == .belegt(pid: $0.pid, art: .fremd) } ?? false, "fremder Prozess: belegt, nicht beendet")
    pruef(lebt(p3), "fremder Prozess lebt noch")

    // Eigener Prozess (Kind dieses Tests): belegt, nicht beendet.
    let eigen = Process()
    eigen.executableURL = URL(fileURLWithPath: "/bin/bash")
    eigen.arguments = ["-c", "export LEITSTAND_FENSTER=selbsttest; " + alsClaude("--doppel-schlaefer keine --resume \(w4)")]
    try? eigen.run()
    let p4 = warteAuf(w4)
    pruef(p4.map { SessionProzesse.lage(w4, warten: 0.2) == .belegt(pid: $0.pid, art: .eigen) } ?? false, "eigener Prozess: belegt, nicht beendet")

    // Liste: nur die Waise zählt als „arbeitet“ (agents-Zeilen mit PID wie bei claude -p).
    if let p1, let p3, let p4 {
        let json = "[{\"sessionId\":\"\(w1)\",\"pid\":\(p1.pid),\"kind\":\"interactive\",\"status\":\"busy\"},"
            + "{\"sessionId\":\"\(w3)\",\"pid\":\(p3.pid)},{\"sessionId\":\"\(w4)\",\"pid\":\(p4.pid)},{\"sessionId\":\"\(w2)\",\"pid\":\(p1.pid)}]"
        pruef(SessionProzesse.waisen(agents: Data(json.utf8)) == [w1], "nur die Waise arbeitet (nicht fremd, nicht eigen, nicht fremde ID auf ihrer PID)")
    }
    // Aufräumen der drei absichtlich belassenen Testprozesse (mit Kindern).
    Prozessliste.baumBeenden([p1?.pid, p3?.pid, p4?.pid].compactMap { $0 }, stufen: [(SIGTERM, 0.5), (SIGKILL, 0.5)])
    eigen.waitUntilExit()

    // Öffnen, während die Waise noch arbeitet: nie beenden, warten, erst nach ihrem Ende fortsetzen.
    let fertigDatei = tmp + "/waise-fertig"
    waise("--doppel-arbeiter 1.5 '\(fertigDatei)' -p --session-id \(w2)", mitMarke: true)
    let p2 = warteAuf(w2, kind: false)
    pruef(p2?.ppid == 1 && p2?.ausApp == true, "Testwaise 2 arbeitet mit PPID 1 und Marke")
    let sperre = NSLock()
    var gemeldet = false, ergebnis: SessionProzesse.Lage?, frei = Date.distantPast
    let ende = DispatchSemaphore(value: 0)
    var t = Date()
    SessionProzesse.abwarten(w2, takt: 0.2, warten: 0, waise: { sperre.lock(); gemeldet = true; sperre.unlock() },
                             fertig: { l in sperre.lock(); ergebnis = l; frei = Date(); sperre.unlock(); ende.signal() })
    usleep(700_000)
    sperre.lock(); let zwischen = (gemeldet, ergebnis); sperre.unlock()
    pruef(zwischen.0 && zwischen.1 == nil && lebt(p2), "Öffnen: Waise nicht beendet, Fortsetzen wartet")
    pruef(ende.wait(timeout: .now() + 5) == .success, "Warten endet mit der Waise")
    let geschrieben = (try? FileManager.default.attributesOfItem(atPath: fertigDatei)[.modificationDate]) as? Date
    pruef(ergebnis == .frei && (try? String(contentsOfFile: fertigDatei, encoding: .utf8)) == "fertig" && geschrieben.map { frei >= $0 } == true,
          "Fortsetzen erst nach ihrem Ende, sie hat ihre Arbeit zu Ende gebracht")
    print("waise abwarten: frei nach \(Int(frei.timeIntervalSince(t) * 1000)) ms")
    usleep(100_000)
    pruef(uebrig().isEmpty, "kein Testprozess und kein Kind übrig: \(uebrig())")

    // App-Ende mit AN: Chat-Kindprozess (ignoriert SIGINT, Kind ignoriert nichts) synchron beendet, nichts bleibt mit PPID 1.
    let chat = Process()
    chat.executableURL = URL(fileURLWithPath: "/bin/bash")
    chat.arguments = ["-c", alsClaude("--doppel-schlaefer INT -p --session-id \(marke)005")]
    chat.standardInput = Pipe()
    try? chat.run()
    pruef(warteAuf(marke + "005") != nil, "Test-Chat läuft")
    Kindprozesse.eintragen(chat)
    t = Date()
    Kindprozesse.appEnde(beenden: true)
    let dauer = Date().timeIntervalSince(t)
    print("app-ende an: \(Int(dauer * 1000)) ms")
    pruef(!chat.isRunning || { usleep(100_000); return !chat.isRunning }(), "App-Ende mit AN beendet den Chat-Prozess")
    pruef(dauer < 3, "App-Ende blockiert kurz (\(dauer) s)")
    chat.waitUntilExit()
    Kindprozesse.austragen(chat)
    usleep(100_000)
    pruef(uebrig().isEmpty, "nach App-Ende AN kein Testprozess übrig: \(uebrig())")

    // App-Ende mit AUS (Standard): kein Signal, nur stdin zu. Der Chat sieht EOF, schreibt danach noch weiter (SIGPIPE nicht
    // abgefangen: ohne Leser stürbe er) und endet von selbst. Zuletzt, weil danach nichts mehr Chat-Prozesse beendet.
    let eofDatei = tmp + "/chat-eof"
    let chat2 = Process()
    chat2.executableURL = URL(fileURLWithPath: "/bin/bash")
    chat2.arguments = ["-c", alsClaude("--doppel-chat '\(eofDatei)' -p --session-id \(marke)006")]
    let aus2 = Pipe(), fehler2 = Pipe()
    chat2.standardInput = Pipe()
    chat2.standardOutput = aus2
    chat2.standardError = fehler2
    try? chat2.run()
    pruef(warteAuf(marke + "006", kind: false) != nil, "Test-Chat 2 läuft")
    Kindprozesse.eintragen(chat2)
    t = Date()
    Kindprozesse.appEnde(beenden: false)
    let dauerAus = msSeit(t)
    // App-Ende nachstellen: die App hält ihre Leseenden nicht mehr.
    try? aus2.fileHandleForReading.close()
    try? fehler2.fileHandleForReading.close()
    pruef(chat2.isRunning && Kindprozesse.losgelassen && dauerAus < 500, "App-Ende mit AUS: kein Signal, Chat lebt weiter (\(dauerAus) ms)")
    pruef(leser().count == 2, "zwei Leser übernehmen stdout und stderr: \(leser())")
    let frist = Date().addingTimeInterval(5)
    while chat2.isRunning && Date() < frist { usleep(20_000) }
    if !chat2.isRunning { chat2.waitUntilExit() }
    pruef(!chat2.isRunning && chat2.terminationReason == .exit && chat2.terminationStatus == 0,
          "AUS: Chat endet von selbst, ohne Signal (Grund \(chat2.terminationReason.rawValue), Code \(chat2.terminationStatus))")
    pruef((try? String(contentsOfFile: eofDatei, encoding: .utf8)) == "eof", "AUS: stdin zu, Zug nach EOF zu Ende geschrieben")
    Kindprozesse.austragen(chat2)
    usleep(200_000)
    pruef(leser().isEmpty && uebrig().isEmpty, "Leser enden mit dem Chat, nichts übrig: \(leser()) \(uebrig())")
    try? FileManager.default.removeItem(atPath: tmp)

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

// Testwaise (dieses Programm als „claude“): rechnet `sekunden` lang, schreibt dann „fertig“ in die Datei und endet von selbst.
func doppelArbeiter(_ sekunden: String, _ datei: String) -> Never {
    usleep(useconds_t((Double(sekunden) ?? 1) * 1_000_000))
    try? "fertig".write(toFile: datei, atomically: true, encoding: .utf8)
    exit(0)
}

// Test-Chat (dieses Programm als „claude“): liest stdin bis EOF wie claude -p, schreibt danach noch 0,8 s lang Zeilen
// nach stdout und eine nach stderr (SIGPIPE mit Standardwirkung: ohne Leser stirbt er), dann „eof“ in die Datei, Ende 0.
func doppelChat(_ datei: String) -> Never {
    signal(SIGPIPE, SIG_DFL)
    _ = FileHandle.standardInput.readDataToEndOfFile()
    for i in 0..<16 {
        let zeile = "{\"type\":\"assistant\",\"n\":\(i)}\n"
        if write(1, zeile, zeile.utf8.count) < 0 { exit(3) }
        if i == 8, write(2, "warnung\n", 8) < 0 { exit(4) }
        usleep(50_000)
    }
    try? "eof".write(toFile: datei, atomically: true, encoding: .utf8)
    exit(0)
}
