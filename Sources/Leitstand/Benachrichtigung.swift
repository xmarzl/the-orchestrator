import AppKit
import UserNotifications
import Kern

// macOS-Meldungen: eine Session wartet auf den Nutzer oder ist fertig.
// Nur als echte .app: Probe-, Test- und Bilderläufe (LEITSTAND_PROBE, `swift run`) melden nie etwas.
@MainActor
final class Benachrichtigung: NSObject, UNUserNotificationCenterDelegate {
    static let geteilt = Benachrichtigung()

    private var stand: [String: String]?        // Zustand je Session-ID bei der letzten Abfrage, nil = noch kein Abgleich
    private var erlaubt: Bool?                  // nil = noch nicht gefragt
    private var eingerichtet = false
    private weak var projekte: Projekte?

    // Nur in der gebauten App ohne Probelauf. UNUserNotificationCenter stürzt ohne Bundle ab.
    private var verfuegbar: Bool {
        Bundle.main.bundleIdentifier != nil
            && Bundle.main.bundleURL.pathExtension == "app"
            && ProcessInfo.processInfo.environment["LEITSTAND_PROBE"] == nil
    }

    // Nach jeder Abfrage aufrufen. Der erste Aufruf merkt sich nur den Stand.
    func pruefen(_ sessions: [AgentSession], projekte: Projekte) {
        self.projekte = projekte
        let alt = stand
        stand = Dictionary(sessions.map { ($0.id, $0.fragt ? "fragt" : $0.state) }, uniquingKeysWith: { _, neu in neu })
        guard let alt, verfuegbar, AppEinstellungen.shared.benachrichtigungen else { return }
        for s in sessions {
            let vorher = alt[s.id]
            let art: String
            let text: String
            if s.fragt {
                if vorher == "fragt" { continue }
                art = "fragt"
                text = "\(projekte.vollerName(s)) fragt dich"
            } else if s.wartet && vorher != "blocked" && vorher != "fragt" {
                art = "blocked"
                text = "\(projekte.vollerName(s)) wartet auf dich"
            } else if s.state == "done" && vorher == "working" {
                art = "done"
                text = "\(projekte.vollerName(s)) ist fertig"
            } else { continue }
            if wirdGezeigt(s.id) { continue }
            melden(id: s.id, art: art, text: text)
        }
    }

    // Die App ist vorn und diese Session steht im vordersten Fenster: keine Meldung nötig.
    private func wirdGezeigt(_ id: String) -> Bool {
        guard NSApp.isActive, let f = App.laufend?.vorn else { return false }
        return f.fenster.isKeyWindow && f.aktuell == id
    }

    private func einrichten() {
        if eingerichtet { return }
        eingerichtet = true
        UNUserNotificationCenter.current().delegate = self
    }

    private func melden(id: String, art: String, text: String) {
        einrichten()
        let zentrum = UNUserNotificationCenter.current()
        let senden = {
            let inhalt = UNMutableNotificationContent()
            inhalt.title = "The Orchestrator"
            inhalt.body = text
            inhalt.sound = .default
            inhalt.userInfo = ["sessionId": id]
            // Gleiche Kennung ersetzt die vorige Meldung derselben Art.
            zentrum.add(UNNotificationRequest(identifier: "\(id)-\(art)", content: inhalt, trigger: nil))
        }
        if erlaubt == true { return senden() }
        if erlaubt == false { return }
        zentrum.requestAuthorization(options: [.alert, .sound]) { ok, _ in
            DispatchQueue.main.async {
                MainActor.assumeIsolated {
                    self.erlaubt = ok
                    if ok { senden() }
                }
            }
        }
    }

    // Meldung auch zeigen, wenn die App vorn ist (z. B. andere Session im Fenster).
    nonisolated func userNotificationCenter(_ center: UNUserNotificationCenter, willPresent notification: UNNotification,
                                            withCompletionHandler completionHandler: @escaping (UNNotificationPresentationOptions) -> Void) {
        completionHandler([.banner, .sound])
    }

    // Klick: App nach vorn und Session öffnen.
    nonisolated func userNotificationCenter(_ center: UNUserNotificationCenter, didReceive response: UNNotificationResponse,
                                            withCompletionHandler completionHandler: @escaping () -> Void) {
        let id = response.notification.request.content.userInfo["sessionId"] as? String
        DispatchQueue.main.async {
            MainActor.assumeIsolated { Benachrichtigung.geteilt.oeffnen(id) }
        }
        completionHandler()
    }

    private func oeffnen(_ id: String?) {
        NSApp.activate(ignoringOtherApps: true)
        guard let id, let p = projekte, let s = p.sessions.first(where: { $0.id == id }) else { return }
        p.sessionOeffnen?(s)
    }
}
