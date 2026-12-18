import Foundation
import Combine

// Sterne in den Dropdowns der Kopfleiste: Standard für neue Sessions.
// Modell, Effort je Modell und Modus, gespeichert in UserDefaults der App. Der Haken zeigt die offene Session, der Stern den Standard.
// Ohne Stern startet eine neue Session wie bisher mit Claudes eigenem Standard. Fortsetzen (--resume, attach) bekommt keine Sterne.
public final class StandardSterne: ObservableObject {
    public static let shared = StandardSterne()
    static let schluesselModell = "standardModell"
    static let schluesselEffort = "standardEffort"   // Modell → Effort
    static let schluesselModus = "standardModus"

    let defaults: UserDefaults
    @Published public private(set) var modell: String?
    @Published public private(set) var effort: [String: String]
    @Published public private(set) var modus: String?

    public init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        modell = defaults.string(forKey: StandardSterne.schluesselModell)
        effort = (defaults.dictionary(forKey: StandardSterne.schluesselEffort) as? [String: String]) ?? [:]
        modus = defaults.string(forKey: StandardSterne.schluesselModus)
    }

    public var stand: StandardStart.Stand { StandardStart.Stand(modell: modell, effort: effort, modus: modus) }

    // Klick auf einen Stern setzt den Standard, Klick auf den gefüllten nimmt ihn weg. Rückgabe: der Stern danach.
    @discardableResult
    public func modellUmschalten(_ w: String) -> String? {
        modell = modell == w ? nil : w
        defaults.set(modell, forKey: StandardSterne.schluesselModell)
        return modell
    }

    // Effort-Stern je Modell: das Dropdown zeigt ihn für das Modell der offenen Session.
    @discardableResult
    public func effortUmschalten(_ w: String, modell m: String) -> String? {
        effort[m] = effort[m] == w ? nil : w
        if effort.isEmpty { defaults.removeObject(forKey: StandardSterne.schluesselEffort) } else { defaults.set(effort, forKey: StandardSterne.schluesselEffort) }
        return effort[m]
    }

    @discardableResult
    public func modusUmschalten(_ w: String) -> String? {
        modus = modus == w ? nil : w
        defaults.set(modus, forKey: StandardSterne.schluesselModus)
        return modus
    }
}

// Flags für den Start einer neuen Session. Rein, ohne Zugriff auf Dateien: Selbsttest in bilder.
public enum StandardStart {
    // Sterne als Wert, auch an einen Hintergrund-Thread zu reichen.
    public struct Stand: Equatable, Sendable {
        public var modell: String?
        public var effort: [String: String]
        public var modus: String?
        public init(modell: String? = nil, effort: [String: String] = [:], modus: String? = nil) {
            self.modell = modell
            self.effort = effort
            self.modus = modus
        }
    }

    // Werte der Dropdowns. Modell und Effort gehen unverändert an --model und --effort (Aliase und Stufen laut `claude --help`).
    static var modelle: [String] { Auswahl.modelle.map(\.wert) }
    static var efforts: [String] { Auswahl.efforts.map(\.wert) }

    // Modus der App → --permission-mode. „Nachfragen“ (default) heißt in `claude --help` „manual“, default bleibt als Alias gültig.
    public static func cliModus(_ w: String) -> String? {
        switch w {
        case "default": return "manual"
        case "acceptEdits", "plan", "auto", "dontAsk", "bypassPermissions": return w
        default: return nil
        }
    }

    // Flags für eine NEUE Session. Nur gesetzte Sterne erzeugen Flags, in dieser Reihenfolge: --model, --effort, --permission-mode.
    // Effort: der Stern des Stern-Modells. Ohne Modell-Stern der Stern des Modells, mit dem Claude ohne --model startet (claudeModell),
    // nur wenn das eindeutig ist. Testschalter haben Vorrang: LEITSTAND_TESTMODELL vor Modell und Effort, LEITSTAND_TESTMODUS vor dem Modus.
    public static func flags(_ s: Stand, claudeModell: String? = nil, umgebung: [String: String] = [:]) -> [String] {
        var r: [String] = []
        if umgebung["LEITSTAND_TESTMODELL"] != nil {
            r += ["--model", "haiku", "--effort", "low"]
        } else {
            let m = s.modell.flatMap { modelle.contains($0) ? $0 : nil }
            if let m { r += ["--model", m] }
            if let e = (m ?? claudeModell).flatMap({ s.effort[$0] }), efforts.contains(e) { r += ["--effort", e] }
        }
        if let t = umgebung["LEITSTAND_TESTMODUS"] {
            r += ["--permission-mode", t]
        } else if let mo = s.modus.flatMap(cliModus) {
            r += ["--permission-mode", mo]
        }
        return r
    }

    // Modell, mit dem Claude Code ohne --model startet, als Dropdown-Wert. quellen: höchster Vorrang zuerst, der erste gesetzte zählt.
    // Alias („opus“, „opus[1m]“) oder voller Name („claude-opus-5-5“). nil: nichts gesetzt (Kontostandard je nach Konto)
    // oder nicht eindeutig („default“, „best“, „opusplan“, Namen von Anbietern und Gateways).
    public static func claudeModell(_ quellen: [String?]) -> String? {
        guard let w = quellen.compactMap({ $0?.trimmingCharacters(in: .whitespaces).lowercased() }).first(where: { !$0.isEmpty }) else { return nil }
        let treffer = modelle.filter { w == $0 || w.hasPrefix("\($0)[") || w.hasPrefix("claude-\($0)-") }
        return treffer.count == 1 ? treffer[0] : nil
    }

    // Quellen in Claudes Reihenfolge: ANTHROPIC_MODEL, Firmen-Einstellungen, lokale und geteilte Projekt-Einstellungen
    // im Session-Ordner, Nutzer-Einstellungen, ANTHROPIC_DEFAULT_MODEL. Liest nur, schreibt nie.
    public static func claudeModell(ordner: String, umgebung: [String: String] = ProcessInfo.processInfo.environment) -> String? {
        func model(_ pfad: String) -> String? {
            guard let d = FileManager.default.contents(atPath: pfad), let s = String(data: d, encoding: .utf8),
                  let w = JWert.lesen(s), case .text(let m)? = w.holen(["model"]) else { return nil }
            return m
        }
        return claudeModell([
            umgebung["ANTHROPIC_MODEL"],
            model("/Library/Application Support/ClaudeCode/managed-settings.json"),
            model("\(ordner)/.claude/settings.local.json"),
            model("\(ordner)/.claude/settings.json"),
            model(umgebung["LEITSTAND_EINSTELLUNGEN"] ?? NSHomeDirectory() + "/.claude/settings.json"),
            umgebung["ANTHROPIC_DEFAULT_MODEL"],
        ])
    }

    // Für eine neue Session im Ordner: Sterne, Claudes Standardmodell und Testschalter. Fortsetzen: Stand() übergeben.
    public static func neu(_ s: Stand, ordner: String, umgebung: [String: String] = ProcessInfo.processInfo.environment) -> [String] {
        let effortOhneModell = s.modell == nil && !s.effort.isEmpty
        return flags(s, claudeModell: effortOhneModell ? claudeModell(ordner: ordner, umgebung: umgebung) : nil, umgebung: umgebung)
    }
}
