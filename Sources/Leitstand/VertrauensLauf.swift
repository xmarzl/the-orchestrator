import AppKit
import SwiftTerm
import Kern

// Trägt das Vertrauen für einen Ordner ein: Claude startet unsichtbar im Ordner, stellt seine Frage, die App wählt „Yes, I trust …“.
// Claude schreibt den Eintrag selbst, danach endet der Prozess. Ohne Hooks und MCP-Server: hier läuft keine echte Session.
@MainActor
final class VertrauensLauf: NSObject, LocalProcessTerminalViewDelegate {
    private static var laufend: [VertrauensLauf] = []   // hält den Lauf bis zum Ende am Leben

    private let ordner: String
    private let fertig: (Bool) -> Void
    private let t = LocalProcessTerminalView(frame: NSRect(x: 0, y: 0, width: 1000, height: 700))
    private var takt: Timer?
    private var letzteTaste = Date.distantPast
    private let frist = Date().addingTimeInterval(25)
    private var zu = false

    static func starten(_ ordner: String, fertig: @escaping (Bool) -> Void) {
        laufend.append(VertrauensLauf(ordner, fertig))
    }

    private init(_ ordner: String, _ fertig: @escaping (Bool) -> Void) {
        self.ordner = ordner
        self.fertig = fertig
        super.init()
        t.processDelegate = self
        var env = ProcessInfo.processInfo.environment
        env["TERM"] = "xterm-256color"
        env["LANG"] = env["LANG"] ?? "de_DE.UTF-8"
        for k in ["CLAUDECODE", "LEITSTAND_PROBE", "LEITSTAND_FENSTER"] { env.removeValue(forKey: k) }
        func q(_ s: String) -> String { "'" + s.replacingOccurrences(of: "'", with: "'\\''") + "'" }
        let befehl = "cd \(q(ordner)) && exec claude --settings \(q(#"{"disableAllHooks":true}"#)) --strict-mcp-config"
        t.startProcess(executable: "/bin/zsh", args: ["-l", "-i", "-c", befehl], environment: env.map { "\($0.key)=\($0.value)" }, execName: nil)
        let timer = Timer(timeInterval: 0.1, repeats: true) { [weak self] _ in MainActor.assumeIsolated { self?.pruefen() } }
        RunLoop.main.add(timer, forMode: .common)
        takt = timer
    }

    private func pruefen() {
        if Vertrauen.gilt(ordner) { return ende(true) }
        if Date() > frist { return ende(false) }
        // Nach jeder Taste kurz warten, bis Claude neu gezeichnet hat.
        guard Date().timeIntervalSince(letzteTaste) > 0.4, let p = Fenster.puffer(t) else { return }
        let z = Fenster.zeilen(p)
        switch Vertrauen.schritt(z, eingabeZeile: Fenster.eingabeZeile(z) != nil) {
        case .warten: break
        case .fertig: ende(true)
        case .taste(let s):
            letzteTaste = Date()
            t.send(txt: s)
        }
    }

    private func ende(_ ok: Bool) {
        guard !zu else { return }
        zu = true
        takt?.invalidate()
        // SIGTERM lässt Claude seine Konfiguration zu Ende schreiben. Endet er nicht, nach 4 s hart.
        let pid = t.process.shellPid
        if t.process.running, pid > 0 { kill(pid, SIGTERM) }
        DispatchQueue.main.asyncAfter(deadline: .now() + 4) {
            MainActor.assumeIsolated {
                if self.t.process.running, pid > 0 { kill(pid, SIGKILL) }
                VertrauensLauf.laufend.removeAll { $0 === self }
            }
        }
        fertig(ok)
    }

    func processTerminated(source: TerminalView, exitCode: Int32?) { ende(Vertrauen.gilt(ordner)) }
    func sizeChanged(source: LocalProcessTerminalView, newCols: Int, newRows: Int) {}
    func setTerminalTitle(source: LocalProcessTerminalView, title: String) {}
    func hostCurrentDirectoryUpdate(source: TerminalView, directory: String?) {}
}

// Einbau ins Fenster.
extension Fenster {
    // Vor jedem Start in einem Ordner. Vertraut: sofort weiter. Sonst erst die Frage, „Nein“ führt zu `abbruch`.
    // immer: Claude hat den Start schon abgelehnt, also auch fragen, wenn der Eintrag zu gelten scheint.
    func mitVertrauen(_ ordner: String, immer: Bool = false, abbruch: (() -> Void)? = nil, weiter: @escaping () -> Void) {
        if !immer, Vertrauen.gilt(ordner) { return weiter() }
        if !vertrauen.fragen(ordner, abbruch: abbruch, weiter: weiter) {
            NSSound.beep()
            abbruch?()
        }
    }

    func vertrauenEinhaengen(_ an: Bool) {
        if an, vertrauenView.superview == nil {
            if suche.offen { suche.schliessen() }
            if einstellungen.offen { einstellungen.umschalten() }
            // Kein Feld behält die Tastatur: Getipptes darf nicht hinter der Karte landen.
            fenster.makeFirstResponder(nil)
            inhalt.addSubview(vertrauenView)
            NSLayoutConstraint.activate([
                vertrauenView.topAnchor.constraint(equalTo: inhalt.topAnchor),
                vertrauenView.bottomAnchor.constraint(equalTo: inhalt.bottomAnchor),
                vertrauenView.leadingAnchor.constraint(equalTo: inhalt.leadingAnchor),
                vertrauenView.trailingAnchor.constraint(equalTo: inhalt.trailingAnchor),
            ])
            inhalt.layoutSubtreeIfNeeded()
        } else if !an, vertrauenView.superview != nil {
            vertrauenView.removeFromSuperview()
            if inSession { tastaturZurueck() }
        }
    }
}

// Probe (ohne Fenster, ohne Fokus). LEITSTAND_VERTRAUENTEST="ja|||sende:<text>|||reiter:terminal": alle 4 s ein Schritt, je Schritt eine
// Zeile und ein Bild <probe>-<nr>.png. Schritte: warten, ja, nein, esc, sende:<text> (Chat), reiter:<name>.
extension Fenster {
    func vertrauenTest(_ schritte: [String], bild: String) {
        for (i, s) in schritte.enumerated() {
            DispatchQueue.main.asyncAfter(deadline: .now() + 2 + 4 * Double(i)) { [weak self] in
                MainActor.assumeIsolated {
                    guard let self else { return }
                    self.vertrauenStand("\(i) vor \(s)", bild: (bild as NSString).deletingPathExtension + "-\(i).png")
                    if s == "ja" { self.vertrauen.ja() }
                    if s == "nein" { self.vertrauen.nein() }
                    if s.hasPrefix("sende:") { self.chat?.befehl(String(s.dropFirst(6))) }
                    if s.hasPrefix("reiter:"), let r = Reiter(rawValue: String(s.dropFirst(7))) { self.reiter.waehlen(r) }
                }
            }
        }
    }

    func vertrauenStand(_ was: String, bild: String) {
        inhalt.layoutSubtreeIfNeeded()
        print("vertrauen \(was): karte=\(vertrauen.ordner ?? "-") laeuft=\(vertrauen.laeuft) fehler=\(vertrauen.fehler) inSession=\(inSession)"
              + " aktuell=\(aktuell ?? "-") chats=\(chats.count) terminals=\(terminals.count) reiter=\(reiter.aktiv.rawValue)"
              + " modus=\(chat?.kopf.modus ?? "-") arbeitet=\(chat.map { "\($0.arbeitet)" } ?? "-")"
              + " signal=\(projekte.sessions.first { $0.id == aktuell }.map { $0.fragt ? "rot" : $0.wartet ? "orange" : $0.arbeitet ? "gruen" : "ruhig" } ?? "-")")
        fflush(stdout)
        guard let v = fenster.contentView, let rep = v.bitmapImageRepForCachingDisplay(in: v.bounds) else { return }
        v.cacheDisplay(in: v.bounds, to: rep)
        try? rep.representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: bild))
    }
}
