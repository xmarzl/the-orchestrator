import Foundation
import SwiftUI
import AppKit

// Update-Prüfung wie im Token-Proxy: liest die Datei VERSION im öffentlichen GitHub-Repo und vergleicht sie mit der eigenen Version.
// Sendet nur die Anfrage selbst (IP-Adresse, User-Agent "The-Orchestrator/<Version>"). Installiert nichts: ein Klick öffnet die Projektseite.
public enum UpdateInfo {
    public static let versionURL = "https://raw.githubusercontent.com/xmarzl/the-orchestrator/main/VERSION"
    public static let projektURL = "https://github.com/xmarzl/the-orchestrator"
    public static let releasesURL = "https://github.com/xmarzl/the-orchestrator/releases/latest"
    public static let installiert = (Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String) ?? "0"

    public static func teile(_ s: String) -> [Int]? {
        let t = s.split(separator: ".", omittingEmptySubsequences: false).map { Int($0) }
        guard !t.isEmpty, t.count <= 4, !t.contains(where: { $0 == nil }) else { return nil }
        return t.map { $0! }
    }

    public static func neuer(_ neu: String, als alt: String) -> Bool {
        guard var a = teile(neu), var b = teile(alt) else { return false }
        while a.count < b.count { a.append(0) }
        while b.count < a.count { b.append(0) }
        return a != b && !a.lexicographicallyPrecedes(b)
    }
}

// Stand der letzten Suche, für die Zeile „Nach Updates suchen“ im Einstellungsmenü. Gilt für die automatische und die Hand-Suche.
public enum UpdateStand: Equatable {
    case offen                 // noch nicht gesucht
    case sucht
    case aktuell               // online gleich oder älter
    case verfuegbar(String)
    case keineVerbindung       // Netzfehler, anderer HTTP-Status oder kein gültiger Inhalt
}

@MainActor
public final class UpdatePruefung: ObservableObject {
    public static let geteilt = UpdatePruefung()

    @Published public private(set) var installiert: String
    @Published public private(set) var neu: String?
    @Published public private(set) var stand: UpdateStand = .offen
    @Published public private(set) var zuletzt: Date?
    // Austauschbar für den Selbsttest: liefert die Online-Version oder nil bei jedem Fehler.
    public var abfrage: @Sendable (String) async -> String? = { await UpdatePruefung.onlineVersion($0) }
    private var gestartet = false

    public init(installiert: String = UpdateInfo.installiert, neu: String? = nil) {
        self.installiert = installiert
        self.neu = neu
    }

    // Nur für Bilder und Tests: feste Werte, keine Anfrage ins Netz.
    public func vorfuehren(installiert: String, neu: String?, stand: UpdateStand = .offen, zuletzt: Date? = nil) {
        gestartet = true
        self.installiert = installiert
        self.neu = neu
        self.stand = stand
        self.zuletzt = zuletzt
    }

    // Beim ersten Aufruf sofort prüfen, danach alle 6 Stunden.
    public func starten() {
        guard !gestartet else { return }
        gestartet = true
        pruefen()
        Timer.scheduledTimer(withTimeInterval: 6 * 3600, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.pruefen() }
        }
    }

    // Läuft schon eine Suche, zählt deren Ergebnis. Ein Fehler lässt eine gefundene neue Version stehen.
    public func pruefen() {
        guard stand != .sucht else { return }
        stand = .sucht
        let aktuell = installiert
        let f = abfrage
        Task {
            let online = await f(aktuell)
            zuletzt = Date()
            guard let online else { stand = .keineVerbindung; return }
            let gefunden = UpdateInfo.neuer(online, als: aktuell) ? online : nil
            if gefunden != neu { neu = gefunden }
            stand = gefunden.map { .verfuegbar($0) } ?? .aktuell
        }
    }

    // Ergebnis in der Zeile. nil = noch nicht gesucht.
    public nonisolated static func text(_ stand: UpdateStand, installiert: String) -> String? {
        switch stand {
        case .offen: return nil
        case .sucht: return "Suche …"
        case .aktuell: return "\(installiert) ist aktuell"
        case .verfuegbar(let v): return "\(v) verfügbar"
        case .keineVerbindung: return "Keine Verbindung"
        }
    }

    // Zeit der letzten Suche: heute nur die Uhrzeit, sonst mit Datum.
    public nonisolated static func uhrzeit(_ d: Date, jetzt: Date = Date(), kalender: Calendar = .current) -> String {
        let f = DateFormatter()
        f.locale = Locale(identifier: "de_DE")
        f.timeZone = kalender.timeZone
        f.dateFormat = kalender.isDate(d, inSameDayAs: jetzt) ? "HH:mm" : "dd.MM. HH:mm"
        return f.string(from: d)
    }

    nonisolated static func onlineVersion(_ aktuell: String) async -> String? {
        guard let url = URL(string: UpdateInfo.versionURL) else { return nil }
        var req = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalAndRemoteCacheData, timeoutInterval: 15)
        req.setValue("The-Orchestrator/\(aktuell)", forHTTPHeaderField: "User-Agent")
        let cfg = URLSessionConfiguration.ephemeral
        cfg.httpCookieStorage = nil
        cfg.urlCredentialStorage = nil
        guard let (d, antwort) = try? await URLSession(configuration: cfg).data(for: req),
              (antwort as? HTTPURLResponse)?.statusCode == 200, d.count <= 32,
              let s = String(data: d, encoding: .utf8)?.trimmingCharacters(in: .whitespacesAndNewlines),
              UpdateInfo.teile(s) != nil else { return nil }
        return s
    }
}

// Zeile neben „Aktiv“: Version, GitHub, Open Source. Bei einer neueren Version zusätzlich ein Knopf mit der Versionsnummer.
// Bei wenig Platz fällt zuerst „Open Source“, dann der GitHub-Link weg. Die Reiter davor behalten ihren Platz.
struct VersionZeile: View {
    @ObservedObject var u: UpdatePruefung

    var body: some View {
        ViewThatFits(in: .horizontal) {
            zeile(github: true, quelle: true)
            zeile(github: true, quelle: false)
            zeile(github: false, quelle: false)
        }
        .layoutPriority(-1)
    }

    func zeile(github: Bool, quelle: Bool) -> some View {
        HStack(spacing: 10) {
            Text("v\(u.installiert)").font(.system(size: 11, weight: .semibold, design: .monospaced))
            if github { link("GitHub", UpdateInfo.projektURL) }
            if quelle { Text("Open Source by Marcell Dirbach").font(.system(size: 11)).lineLimit(1) }
            if let neu = u.neu {
                Text("Neue Version \(neu)")
                    .font(.system(size: 11, weight: .bold))
                    .foregroundColor(.white)
                    .padding(.horizontal, 9).frame(height: 22)
                    .background(Status.wartet)
                    .clipShape(Capsule())
                    .contentShape(Capsule())
                    .onTapGesture { NSWorkspace.shared.open(URL(string: UpdateInfo.projektURL)!) }
                    .help("Projektseite öffnen")
            }
        }
        .foregroundColor(Farbe.leise)
        .lineLimit(1)
        .fixedSize(horizontal: true, vertical: false)
    }

    func link(_ titel: String, _ url: String) -> some View {
        Text(titel)
            .font(.system(size: 11, weight: .medium))
            .underline()
            .contentShape(Rectangle())
            .onTapGesture { NSWorkspace.shared.open(URL(string: url)!) }
    }
}

// Zeile „Nach Updates suchen“ am Ende der Gruppe „The Orchestrator“ im Einstellungsmenü.
// Links installierte Version, Ergebnis und Zeit der letzten Suche, rechts „Jetzt suchen“. Kein System-Dialog.
// Eine neue Version öffnet per Klick die Projektseite wie der Knopf unten in der Übersicht.
struct UpdateSucheZeile: View {
    @ObservedObject var u = UpdatePruefung.geteilt

    static let text = "Fragt auf GitHub die Datei VERSION ab und vergleicht sie mit der installierten Version. Sonst sendet die App nichts. Das passiert auch beim Start und alle 6 Stunden von selbst. Ist eine neue Version da, öffnet ein Klick auf sie die Projektseite. Dort die App laden und mit werkzeuge/einrichten.sh einrichten, wie beim ersten Mal."

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 6) {
                Text("Nach Updates suchen").font(.system(size: 13, weight: .semibold))
                Image(systemName: "questionmark.circle")
                    .font(.system(size: 12, weight: .medium))
                    .foregroundColor(Farbe.leise)
                    .contentShape(Rectangle())
                    .help(UpdateSucheZeile.text)
            }
            HStack(spacing: 14) {
                Text("Installiert \(u.installiert)").foregroundColor(Farbe.leise)
                ergebnis
                if let z = u.zuletzt { Text("Zuletzt \(UpdatePruefung.uhrzeit(z))").foregroundColor(Farbe.leise) }
                Spacer(minLength: 12)
                suchen
            }
            .font(.system(size: 12.5))
            .lineLimit(1)
            .frame(height: 26)
        }
        .padding(.vertical, 12)
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    @ViewBuilder var ergebnis: some View {
        if let t = UpdatePruefung.text(u.stand, installiert: u.installiert) {
            switch u.stand {
            case .verfuegbar:
                Text(t)
                    .font(.system(size: 12, weight: .bold))
                    .foregroundColor(.white)
                    .padding(.horizontal, 9).frame(height: 22)
                    .background(Status.wartet)
                    .clipShape(Capsule())
                    .contentShape(Capsule())
                    .onTapGesture { NSWorkspace.shared.open(URL(string: UpdateInfo.projektURL)!) }
                    .help("Projektseite öffnen")
            case .keineVerbindung:
                Text(t).fontWeight(.semibold).foregroundColor(Farbe.warn)
            default:
                Text(t).fontWeight(.semibold).foregroundColor(Farbe.text)
            }
        }
    }

    // Optik wie AppEinstellungenListe.knopf, nicht gesetzt. Während der Suche blass.
    var suchen: some View {
        Text("Jetzt suchen")
            .font(.system(size: 12.5, weight: .medium))
            .foregroundColor(Farbe.text)
            .padding(.horizontal, 11).frame(height: 26)
            .background(Farbe.karte)
            .overlay(RoundedRectangle(cornerRadius: 7).stroke(Farbe.linie))
            .clipShape(RoundedRectangle(cornerRadius: 7))
            .opacity(u.stand == .sucht ? 0.5 : 1)
            .contentShape(Rectangle())
            .onTapGesture { u.pruefen() }
    }
}
