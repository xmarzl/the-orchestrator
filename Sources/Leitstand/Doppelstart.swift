import AppKit
import Kern

// Nie zwei Prozesse auf derselben Session-ID, Fortsetzen immer unter derselben ID (Logik in Kern/Doppelstart.swift).
// Hier: Einbau ins Fenster und ins App-Ende.
extension Fenster {
    // IDs, deren Start gerade läuft (Prüfung, Waise beenden, claude --bg). Ein zweiter Klick startet nichts.
    static var imStart = Set<String>()

    // Läuft die Session schon in einem Fenster dieser App: dort zeigen, nichts neu starten. true = gezeigt.
    func offenZeigen(_ id: String) -> Bool {
        if terminals[id] != nil || chats[id] != nil { zeigeSession(id); return true }
        guard let f = App.fenster.first(where: { $0 !== self && ($0.terminals[id] != nil || $0.chats[id] != nil) }) else { return false }
        f.fenster.makeKeyAndOrderFront(nil)
        f.zeigeSession(id)
        return true
    }

    // Vor jedem Start auf einer bestehenden ID (der Aufrufer hat offenZeigen schon geprüft). Im Hintergrund: Prozessliste lesen,
    // Waisen aus einem früheren App-Lauf beenden, mit art zusätzlich den Verlauf auf „Hintergrund-Session“ prüfen.
    // Danach im Main-Thread `danach`. Läuft ein fremder Prozess darauf: Ton, `abbruch`, kein Start.
    // springen: die Ansicht ist seit dem Klick unverändert (sonst nichts an sich reißen).
    func ohneDoppel(_ id: String, cwd: String, art: Bool = false, abbruch: (() -> Void)? = nil,
                    danach: @escaping (_ art: Fortsetzen, _ springen: Bool) -> Void) {
        guard Fenster.imStart.insert(id).inserted else { return }
        let stand = ansichtStand()
        DispatchQueue.global(qos: .userInitiated).async {
            let lage = SessionProzesse.freimachen(id)
            let fortsetzen: Fortsetzen = art && lage == .frei ? Fortsetzen.art(id: id, cwd: cwd) : .vordergrund
            DispatchQueue.main.async {
                MainActor.assumeIsolated {
                    Fenster.imStart.remove(id)
                    guard lage == .frei else { NSSound.beep(); abbruch?(); return }
                    let springen = self.ansichtStand() == stand
                    // Inzwischen auf einem anderen Weg geöffnet: nur zeigen.
                    if App.fenster.contains(where: { $0.terminals[id] != nil || $0.chats[id] != nil }) {
                        if springen { _ = self.offenZeigen(id) }
                        return
                    }
                    danach(fortsetzen, springen)
                }
            }
        }
    }

    // Beendete (oder von einer Waise belegte) Session in diesem Fenster fortsetzen, immer unter derselben ID.
    // Hintergrund-Session (sessionKind "bg" im Verlauf): claude --bg --resume, dann attach. Sonst claude --resume im Terminal.
    // Kein --name: der alte Name steht im Verlauf und bleibt.
    func weiterfuehren(_ id: String, cwd: String, titel name: String, zeigen: Bool = true,
                       abbruch: (() -> Void)? = nil, danach: ((String) -> Void)? = nil) {
        ohneDoppel(id, cwd: cwd, art: true, abbruch: abbruch) { [weak self] art, springen in
            guard let self else { return }
            if art == .hintergrund {
                return self.hintergrund(ordner: cwd, fortsetzen: id, titel: name, zeigen: zeigen && springen, danach: danach)
            }
            self.starten(key: id, ordner: cwd, befehl: "--resume \(self.q(id))")
            self.titel[id] = name
            if zeigen && springen { self.zeigeSession(id) } else if !(self.inSession && self.aktuell == id) { self.terminals[id]?.isHidden = true }
            danach?(id)
            App.sofortAbfragen()
        }
    }
}

extension App {
    static var signalQuellen: [DispatchSourceSignal] = []

    // kill, Terminal zu, Strg+C beim Start aus der Shell: wie Cmd+Q beenden, damit applicationWillTerminate die Chats beendet.
    // Eigener leerer Handler statt SIG_IGN: Kindprozesse erben so kein ignoriertes Signal (exec setzt Handler zurück).
    func signaleAbfangen() {
        for s in [SIGTERM, SIGHUP, SIGINT] {
            signal(s) { _ in }
            let quelle = DispatchSource.makeSignalSource(signal: s, queue: .main)
            quelle.setEventHandler { MainActor.assumeIsolated { NSApp.terminate(nil) } }
            quelle.resume()
            App.signalQuellen.append(quelle)
        }
    }
}
