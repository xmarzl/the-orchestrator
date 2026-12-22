import SwiftUI
import AppKit

// Neue Version direkt aus der App installieren. Die Glühbirne leuchtet rosa, unter ihrer Liste hängt ein rosa Streifen:
// „Neues Update verfügbar“ -> Klick -> „Neues Update installieren?“ Ja / Nein -> läuft im Hintergrund -> „Neu starten“.
// Nichts öffnet sich von selbst, die App startet nur auf Klick neu.

// Stand des Einbaus.
public enum UpdateEinbau: Equatable {
    case ruht                  // „Neues Update verfügbar“
    case fragt                 // „Neues Update installieren?“
    case laeuft(String)        // Schritt als Text
    case fertig                // installiert, wartet auf den Neustart
    case fehler(String)        // kurzer Grund, Einzelheiten im Protokoll

    public var titel: String {
        switch self {
        case .ruht: return "Neues Update verfügbar"
        case .fragt: return "Neues Update installieren?"
        case .laeuft(let schritt): return schritt
        case .fertig: return "Update installiert"
        case .fehler(let grund): return grund
        }
    }
}

// Lädt den Quelltext von main, baut die App und richtet sie ein: derselbe Weg wie von Hand (werkzeuge/einrichten.sh).
// So sind App, Mod und Statusline-Brücke immer vom selben Stand. Braucht die Command Line Tools.
public enum UpdateEinrichter {
    public static let quelle = "https://github.com/xmarzl/the-orchestrator.git"   // Zweig main
    public static func protokoll(_ heim: String = NSHomeDirectory()) -> String { heim + "/Library/Logs/The Orchestrator/update.log" }
    public static func app(_ heim: String = NSHomeDirectory()) -> String { heim + "/Applications/The Orchestrator.app" }

    // nil = installiert, sonst der Grund. heim: anderes Benutzerverzeichnis, nur zum Testen.
    public static func ausfuehren(installiert: String, heim: String = NSHomeDirectory(), melden: @escaping @Sendable (String) -> Void) async -> String? {
        let fm = FileManager.default
        let log = protokoll(heim)
        try? fm.createDirectory(atPath: (log as NSString).deletingLastPathComponent, withIntermediateDirectories: true)
        fm.createFile(atPath: log, contents: Data("Update von \(installiert), \(Date())\n".utf8))
        guard await lauf("/usr/bin/xcode-select", ["-p"], heim: heim, log: log) == 0 else { return "Command Line Tools fehlen" }

        let ordner = NSTemporaryDirectory() + "orchestrator-update-\(UUID().uuidString)"
        defer { try? fm.removeItem(atPath: ordner) }
        // Schlanker Klon ohne Verlauf und ohne die Bilder der README (gut 1 MB statt 9). Das Logo braucht der Bau für das Icon.
        // Bricht die Leitung ab, bis zu drei Versuche.
        let klon = """
        for n in 1 2 3; do
          rm -rf "$1"
          git -c http.lowSpeedLimit=1000 -c http.lowSpeedTime=30 clone -q --depth 1 --filter=blob:none --no-checkout "$2" "$1" &&
            git -C "$1" sparse-checkout set --no-cone '/*' '!/docs/bilder/*' '/docs/bilder/logo.png' &&
            git -C "$1" checkout -q && exit 0
          echo "Versuch $n gescheitert"; sleep 3
        done
        exit 1
        """
        guard await lauf("/bin/sh", ["-c", klon, "klon", ordner, quelle], heim: heim, log: log) == 0,
              let neu = (try? String(contentsOfFile: ordner + "/VERSION", encoding: .utf8))?.trimmingCharacters(in: .whitespacesAndNewlines)
        else { return "Download fehlgeschlagen" }
        guard UpdateInfo.neuer(neu, als: installiert) else { return "Keine neuere Version gefunden" }

        melden("Update wird installiert …")
        guard await lauf("/bin/zsh", [ordner + "/werkzeuge/einrichten.sh"], heim: heim, log: log) == 0,
              NSDictionary(contentsOfFile: app(heim) + "/Contents/Info.plist")?["CFBundleShortVersionString"] as? String == neu
        else { return "Update fehlgeschlagen" }
        return nil
    }

    // Umgebung für die Skripte: claude im PATH (aus dem Finder gestartete Apps haben nur einen kurzen), ohne Reste einer Session.
    public static func umgebung(_ basis: [String: String], heim: String, claude: String) -> [String: String] {
        var u = basis.filter { !$0.key.hasPrefix("LEITSTAND") && !$0.key.hasPrefix("CLAUDE") }
        var pfade = claude.hasPrefix("/") ? [(claude as NSString).deletingLastPathComponent] : []
        pfade += (basis["PATH"] ?? "").split(separator: ":").map(String.init) + ["/usr/bin", "/bin", "/usr/sbin", "/sbin"]
        var gesehen = Set<String>()
        u["PATH"] = pfade.filter { gesehen.insert($0).inserted }.joined(separator: ":")
        u["HOME"] = heim
        u["GIT_TERMINAL_PROMPT"] = "0"   // nie auf eine Eingabe warten
        return u
    }

    // Befehl im Hintergrund mit niedriger Priorität, Ausgabe ins Protokoll. -1: nicht gestartet.
    static func lauf(_ befehl: String, _ args: [String], heim: String, log: String) async -> Int32 {
        await withCheckedContinuation { weiter in
            DispatchQueue.global(qos: .utility).async {
                let p = Process()
                p.executableURL = URL(fileURLWithPath: befehl)
                p.arguments = args
                p.environment = umgebung(ProcessInfo.processInfo.environment, heim: heim, claude: ClaudeAufruf.pfad)
                p.qualityOfService = .utility
                p.standardInput = FileHandle.nullDevice
                let ziel = FileHandle(forWritingAtPath: log)
                ziel?.seekToEndOfFile()
                p.standardOutput = ziel ?? FileHandle.nullDevice
                p.standardError = ziel ?? FileHandle.nullDevice
                guard (try? p.run()) != nil else { return weiter.resume(returning: -1) }
                p.waitUntilExit()
                try? ziel?.close()
                weiter.resume(returning: p.terminationStatus)
            }
        }
    }
}

// App beenden und neu öffnen: ein Helfer wartet auf das Ende dieses Prozesses und öffnet dann die installierte App.
// Das Beenden läuft wie Cmd+Q: Entwürfe werden gesichert, Hintergrund-Sessions laufen weiter.
public enum Neustart {
    public static func helfer(pid: Int32, app: String, oeffnen: String = "/usr/bin/open") -> Process {
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/bin/sh")
        p.arguments = ["-c", "while kill -0 \"$1\" 2>/dev/null; do sleep 0.2; done; exec \"$2\" \"$3\"", "neustart", String(pid), oeffnen, app]
        p.standardInput = FileHandle.nullDevice
        p.standardOutput = FileHandle.nullDevice
        p.standardError = FileHandle.nullDevice
        return p
    }

    @MainActor static func ausfuehren() {
        guard (try? helfer(pid: getpid(), app: UpdateEinrichter.app()).run()) != nil else { NSSound.beep(); return }
        NSApp.terminate(nil)
    }
}

// Rosa Streifen: hängt unter der Liste der Glühbirne. Derselbe Streifen erscheint allein am Zeiger, wenn man unten in der
// Übersicht oder in den Einstellungen auf die neue Version klickt.
struct UpdateStreifen: View {
    @ObservedObject var u: UpdatePruefung
    static let hoehe: CGFloat = 44

    var body: some View {
        HStack(spacing: 9) {
            if case .laeuft = u.einbau {
                ProgressView().controlSize(.small).frame(width: 16)
            } else {
                Image(systemName: symbol).font(.system(size: 13, weight: .medium)).foregroundColor(Status.update).frame(width: 16)
            }
            Text(u.einbau.titel).font(Schrift.zeile).foregroundColor(Farbe.text).lineLimit(1)
            Spacer(minLength: 8)
            switch u.einbau {
            case .ruht:
                if let neu = u.neu { Text(neu).font(Schrift.zahl).foregroundColor(Farbe.text) }
            case .fragt:
                knopf("Ja", voll: true) { u.installieren() }
                knopf("Nein") { u.ablehnen() }
            case .laeuft:
                EmptyView()
            case .fertig:
                knopf("Neu starten", voll: true) { Neustart.ausfuehren() }
            case .fehler:
                knopf("Protokoll") { NSWorkspace.shared.open(URL(fileURLWithPath: UpdateEinrichter.protokoll())) }
                knopf("Nochmal", voll: true) { u.installieren() }
            }
        }
        .padding(.leading, 14).padding(.trailing, u.einbau == .ruht ? 14 : 8)
        .frame(maxWidth: .infinity).frame(height: UpdateStreifen.hoehe)
        .background(Farbe.toenung(Status.update, 1.9))
        .background(Farbe.karteHoch)
        .contentShape(Rectangle())
        .onTapGesture { u.fragen() }
    }

    var symbol: String {
        switch u.einbau {
        case .fertig: return "checkmark.circle"
        case .fehler: return "exclamationmark.triangle"
        default: return "arrow.down.circle"
        }
    }

    func knopf(_ t: String, voll: Bool = false, _ aktion: @escaping () -> Void) -> some View {
        Text(t)
            .font(.system(size: 12.5, weight: .medium))
            .foregroundColor(voll ? Farbe.akzentText : Farbe.text)
            .padding(.horizontal, 12).frame(height: 28)
            .flaeche(voll ? Status.update : Farbe.karte, rand: voll ? Status.update : Farbe.linie, radius: Radius.klein)
            .contentShape(Rectangle())
            .onTapGesture(perform: aktion)
    }

    // Allein am Zeiger, gleich mit der Frage.
    @MainActor static func zeigen(_ u: UpdatePruefung) {
        u.fragen()
        Auswahl.panelZeigen(AnyView(allein(u)), breite: 400, hoehe: hoehe, amZeiger: true)
    }

    static func allein(_ u: UpdatePruefung) -> some View {
        UpdateStreifen(u: u)
            .overlay(RoundedRectangle(cornerRadius: 10).strokeBorder(Status.update.opacity(0.5)))
            .clipShape(RoundedRectangle(cornerRadius: 10))
    }
}
