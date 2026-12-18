import AppKit
import Kern

// Nie zwei Prozesse auf derselben Session-ID, Fortsetzen immer im Hintergrund unter derselben ID (Logik in Kern/Doppelstart.swift).
// Hier: Einbau ins Fenster und ins App-Ende.
extension Fenster {
    // IDs, deren Start gerade läuft (Prüfung, Warten auf eine Waise, claude --bg). Ein zweiter Klick startet nichts.
    static var imStart = Set<String>()
    // IDs, auf deren Waise (Chat aus einem früheren App-Lauf) die App wartet. Die Liste zeigt sie als „arbeitet“.
    static var wartenAuf = Set<String>()

    // Läuft die Session schon in einem Fenster dieser App: dort zeigen, nichts neu starten. true = gezeigt.
    func offenZeigen(_ id: String) -> Bool {
        if terminals[id] != nil || chats[id] != nil { zeigeSession(id); return true }
        guard let f = App.fenster.first(where: { $0 !== self && ($0.terminals[id] != nil || $0.chats[id] != nil) }) else { return false }
        f.fenster.makeKeyAndOrderFront(nil)
        f.zeigeSession(id)
        return true
    }

    // Vor jedem Start auf einer bestehenden ID (der Aufrufer hat offenZeigen schon geprüft). Im Hintergrund die Prozessliste lesen.
    // Eine Waise aus einem früheren App-Lauf rechnet ihren Zug zu Ende: nie beenden, warten, bis sie von selbst endet (jede Sekunde
    // prüfen). Danach im Main-Thread `danach`. Läuft ein fremder Prozess darauf: Ton, `abbruch`, kein Start.
    // springen: die Ansicht ist seit dem Klick unverändert (sonst nichts an sich reißen).
    func ohneDoppel(_ id: String, abbruch: (() -> Void)? = nil, danach: @escaping (_ springen: Bool) -> Void) {
        guard Fenster.imStart.insert(id).inserted else { return }
        let stand = ansichtStand()
        SessionProzesse.abwarten(id, waise: {
            DispatchQueue.main.async {
                MainActor.assumeIsolated {
                    Fenster.wartenAuf.insert(id)
                    App.sofortAbfragen()
                }
            }
        }, fertig: { lage in
            DispatchQueue.main.async {
                MainActor.assumeIsolated {
                    Fenster.imStart.remove(id)
                    if Fenster.wartenAuf.remove(id) != nil { App.sofortAbfragen() }
                    guard lage == .frei else { NSSound.beep(); abbruch?(); return }
                    // Fenster inzwischen zu (das Warten auf eine Waise kann dauern): nichts starten.
                    guard App.fenster.contains(where: { $0 === self }) else { return }
                    let springen = self.ansichtStand() == stand
                    // Inzwischen auf einem anderen Weg geöffnet: nur zeigen.
                    if App.fenster.contains(where: { $0.terminals[id] != nil || $0.chats[id] != nil }) {
                        if springen { _ = self.offenZeigen(id) }
                        return
                    }
                    danach(springen)
                }
            }
        })
    }

    // Beendete (oder von einer Waise belegte) Session in diesem Fenster fortsetzen: immer claude --bg --resume unter derselben ID,
    // dann attach. Gilt für jede Session (Chat, Terminal, Hintergrund). Sie läuft danach im Hintergrund und überlebt Cmd+Q.
    // Den eigenen Titel aus dem Verlauf bekommt Claude als --name (ClaudeAufruf.hintergrund), sonst vergibt es einen Agent-Namen.
    func weiterfuehren(_ id: String, cwd: String, titel name: String, zeigen: Bool = true,
                       abbruch: (() -> Void)? = nil, danach: ((String) -> Void)? = nil) {
        ohneDoppel(id, abbruch: abbruch) { [weak self] springen in
            self?.hintergrund(ordner: cwd, fortsetzen: id, titel: name, zeigen: zeigen && springen, abbruch: abbruch, danach: danach)
        }
    }
}

extension App {
    static var signalQuellen: [DispatchSourceSignal] = []

    // kill, Terminal zu, Strg+C beim Start aus der Shell: wie Cmd+Q beenden. applicationWillTerminate folgt dann derselben
    // Einstellung „Cmd+Q beendet Chats“ (an: Chats beenden, aus: nur stdin zu).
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
