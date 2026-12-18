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

@MainActor
public final class UpdatePruefung: ObservableObject {
    public static let geteilt = UpdatePruefung()

    @Published public private(set) var installiert: String
    @Published public private(set) var neu: String?
    private var gestartet = false

    public init(installiert: String = UpdateInfo.installiert, neu: String? = nil) {
        self.installiert = installiert
        self.neu = neu
    }

    // Nur für Bilder und Tests: feste Werte, keine Anfrage ins Netz.
    public func vorfuehren(installiert: String, neu: String?) {
        gestartet = true
        self.installiert = installiert
        self.neu = neu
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

    public func pruefen() {
        let aktuell = installiert
        Task {
            guard let online = await Self.onlineVersion(aktuell) else { return }
            let gefunden = UpdateInfo.neuer(online, als: aktuell) ? online : nil
            if gefunden != neu { neu = gefunden }
        }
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
                    .foregroundColor(Status.wartet)
                    .padding(.horizontal, 9).frame(height: 22)
                    .background(Farbe.toenung(Status.wartet, 1.2))
                    .clipShape(Capsule())
                    .contentShape(Capsule())
                    .onTapGesture { NSWorkspace.shared.open(URL(string: UpdateInfo.projektURL)!) }
                    .help("Projektseite öffnen")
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
