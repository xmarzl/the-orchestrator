import Foundation
import SwiftUI
import AppKit

// Update-Prüfung wie im Token-Proxy: liest die Datei VERSION im öffentlichen GitHub-Repo und vergleicht sie mit der eigenen Version.
// Sendet nur die Anfrage selbst (IP-Adresse, User-Agent "The-Orchestrator/<Version>"). Installiert erst nach einem Ja (UpdateEinbau.swift).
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

    // Einbau aus der App (UpdateEinbau.swift). „Nein“ gilt für diese Version, die nächste meldet sich wieder.
    @Published public private(set) var einbau: UpdateEinbau = .ruht
    @Published public private(set) var abgelehnt: String?
    private let defaults: UserDefaults
    static let schluesselAbgelehnt = "updateAbgelehnt"
    // Austauschbar für den Selbsttest: installiert und liefert nil oder den Grund.
    public var einrichten: @Sendable (String, @escaping @Sendable (String) -> Void) async -> String? = {
        await UpdateEinrichter.ausfuehren(installiert: $0, melden: $1)
    }

    public init(installiert: String = UpdateInfo.installiert, neu: String? = nil, defaults: UserDefaults = .standard) {
        self.installiert = installiert
        self.neu = neu
        self.defaults = defaults
        abgelehnt = defaults.string(forKey: UpdatePruefung.schluesselAbgelehnt)
    }

    // Glühbirne rosa und Streifen unter ihrer Liste: neue Version, die nicht abgelehnt ist, oder ein Einbau, der noch etwas zeigt.
    public var hinweis: Bool {
        switch einbau {
        case .ruht: return neu != nil && neu != abgelehnt
        case .fragt: return neu != nil
        default: return true
        }
    }

    // Klick auf „Neues Update verfügbar“ oder auf die Versionsnummer. Läuft schon etwas, bleibt dessen Stand stehen.
    public func fragen() { if einbau == .ruht, neu != nil { einbau = .fragt } }

    public func ablehnen() {
        guard einbau == .fragt else { return }
        abgelehnt = neu
        defaults.set(neu, forKey: UpdatePruefung.schluesselAbgelehnt)
        einbau = .ruht
    }

    // Ja oder Nochmal. Läuft im Hintergrund, ein zweiter Klick startet nichts.
    public func installieren() {
        switch einbau {
        case .laeuft, .fertig: return
        default: break
        }
        einbau = .laeuft("Update wird geladen …")
        let f = einrichten, alt = installiert
        Task {
            let grund = await f(alt) { schritt in
                Task { @MainActor [weak self] in
                    if case .laeuft = self?.einbau { self?.einbau = .laeuft(schritt) }
                }
            }
            einbau = grund.map(UpdateEinbau.fehler) ?? .fertig
        }
    }

    // Nur für Bilder und Tests: feste Werte, keine Anfrage ins Netz.
    public func vorfuehren(installiert: String, neu: String?, stand: UpdateStand = .offen, zuletzt: Date? = nil, einbau: UpdateEinbau = .ruht) {
        self.einbau = einbau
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
            Text("v\(u.installiert)").font(.system(size: 11, weight: .medium).monospacedDigit())
            if github { link("GitHub", UpdateInfo.projektURL) }
            if quelle { Text("Open Source by Marcell Dirbach").font(.system(size: 11)).lineLimit(1) }
            if let neu = u.neu {
                Text("Neue Version \(neu)")
                    .font(.system(size: 11, weight: .medium))
                    .foregroundColor(Status.update)
                    .padding(.horizontal, 9).frame(height: 22)
                    .background(Farbe.toenung(Status.update, 1.2))
                    .clipShape(Capsule())
                    .contentShape(Capsule())
                    .onTapGesture { UpdateStreifen.zeigen(u) }
            }
        }
        .foregroundColor(Farbe.dezent)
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
// Klick auf eine neue Version fragt wie der Knopf unten in der Übersicht, ob sie installiert werden soll.
struct UpdateSucheZeile: View {
    @ObservedObject var u = UpdatePruefung.geteilt

    static let text = "Fragt auf GitHub die Datei VERSION ab und vergleicht sie mit der installierten Version. Sonst sendet die App nichts. Das passiert auch beim Start und alle 6 Stunden von selbst. Ist eine neue Version da, leuchtet die Glühbirne rosa. Nach einem Ja lädt die App den Quelltext von GitHub, baut sich neu und richtet sich ein. Das läuft einige Minuten im Hintergrund. Danach startet sie auf Klick neu."

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 6) {
                Text("Nach Updates suchen").font(Schrift.kopf)
                FrageZeichen(UpdateSucheZeile.text)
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
                    .font(.system(size: 12, weight: .medium))
                    .foregroundColor(Status.update)
                    .padding(.horizontal, 9).frame(height: 22)
                    .background(Farbe.toenung(Status.update, 1.2))
                    .clipShape(Capsule())
                    .contentShape(Capsule())
                    .onTapGesture { UpdateStreifen.zeigen(u) }
            case .keineVerbindung:
                Text(t).fontWeight(.medium).foregroundColor(Farbe.warn)
            default:
                Text(t).fontWeight(.medium).foregroundColor(Farbe.text)
            }
        }
    }

    // Optik wie AppEinstellungenListe.knopf, nicht gesetzt. Während der Suche blass.
    var suchen: some View {
        Text("Jetzt suchen")
            .font(.system(size: 12.5, weight: .medium))
            .foregroundColor(Farbe.text)
            .padding(.horizontal, 11).frame(height: 26)
            .flaeche(Farbe.karte, radius: Radius.klein)
            .opacity(u.stand == .sucht ? 0.5 : 1)
            .contentShape(Rectangle())
            .onTapGesture { u.pruefen() }
    }
}
