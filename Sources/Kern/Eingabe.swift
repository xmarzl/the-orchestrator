import SwiftUI
import AppKit

// Eigenes Eingabefeld von The Orchestrator (statt Claudes eigener Eingabezeile).
// Es liegt über Claudes Eingabezeile. Enter schickt den Text per Bracketed Paste + Enter an die Session.
// Claude Code verarbeitet ihn wie getippt: Slash-Befehle, @-Dateien, Bildpfade, der JSON-Anhang des Mods.

public struct Vorschlag: Equatable {
    public let titel: String
    public let beschreibung: String
    public let einsetzen: String
}

public final class EingabeZustand: ObservableObject {
    @Published public var text = ""
    // Eingefügte Bilder stehen als „[Bild 1]“ an der Schreibstelle im Text. Beim Senden wird daraus der Dateipfad.
    public var bildPfade: [Int: String] = [:]
    var bildZaehler = 0
    @Published public var vorschlaege: [Vorschlag] = []
    @Published public var wahl = 0
    // Abgehakte Punkte im Panel, die mit der nächsten Nachricht an Claude gehen.
    @Published public var panelAntworten = 0

    // Alle Slash-Befehle der Session (vom Mod aus Claude Code gelesen): Name und Beschreibung.
    public var befehle: [(name: String, beschreibung: String)] = []
    public var ordner = ""
    public var senden: ((String) -> Void)?
    public var taste: ((String) -> Void)?      // rohe Tastenfolge an das Terminal
    public var zurueck: (() -> Void)?          // Pfeil links im leeren Feld: zurück zur Projektansicht
    public var panel: (() -> String?)?         // Rückmeldungen aus dem Panel als JSON
    public var panelGesendet: (() -> Void)?
    weak var feld: EingabeText?

    var verlauf: [String] = []
    var verlaufPos: Int? = nil
    var entwurf = ""
    var ersetzVon = 0                          // Anfang des Worts, das ein Vorschlag ersetzt
    var dateien: [String] = []
    var dateienOrdner = ""          // Ordner, zu dem `dateien` gehört
    var dateienStand = Date.distantPast
    var dateienLaeuft = false

    // Probeläufe haben einen eigenen Verlauf: Pfeil hoch holt sonst echte Prompts aus der laufenden App.
    static var verlaufPfad: String {
        if let d = verlaufDatei { return d }
        return ProcessInfo.processInfo.environment["LEITSTAND_PROBE"] != nil ? NSTemporaryDirectory() + "leitstand-probe-verlauf.json" : "\(Sitzung.basis)/verlauf.json"
    }
    // Selbsttest (bilder): eigene Verlaufsdatei statt der echten.
    public static var verlaufDatei: String? = nil
    public static var bilderOrdner: String { Bilderablage.ordner }

    // Ohne sichtbares Zeichen: Leerraum, Steuer- und Formatzeichen (Nullbreite-Leerzeichen), U+FFFC (Platzhalter von Diktat
    // und Anhängen) und Funktionstasten-Zeichen. Solcher Inhalt zählt nicht als Text: kein Entwurf, Pfeil links führt zurück.
    public static func leer(_ s: String) -> Bool {
        s.unicodeScalars.allSatisfy { u in
            CharacterSet.whitespacesAndNewlines.contains(u) || CharacterSet.controlCharacters.contains(u)
                || u.value == 0xFFFC || u.properties.generalCategory == .privateUse
        }
    }

    // Unsichtbaren Inhalt mit Zeichencodes festhalten: so lässt sich klären, woher er kommt.
    static func unsichtbarMerken(_ s: String) {
        let codes = s.unicodeScalars.map { String(format: "U+%04X", $0.value) }.joined(separator: " ")
        let zeile = "\(ISO8601DateFormatter().string(from: Date())) \(codes)\n"
        let pfad = ProcessInfo.processInfo.environment["LEITSTAND_PROBE"] != nil ? NSTemporaryDirectory() + "leitstand-probe-unsichtbar.log" : "\(Sitzung.basis)/eingabe-unsichtbar.log"
        if let h = FileHandle(forWritingAtPath: pfad) { _ = try? h.seekToEnd(); h.write(Data(zeile.utf8)); try? h.close() }
        else { try? zeile.write(toFile: pfad, atomically: true, encoding: .utf8) }
    }

    public init() {
        if let d = FileManager.default.contents(atPath: EingabeZustand.verlaufPfad),
           let v = try? JSONDecoder().decode([String].self, from: d) { verlauf = v }
    }

    public func fokus() {
        guard let f = feld, let w = f.window else { return }
        w.makeFirstResponder(f)
    }

    public var hatFokus: Bool { feld.map { $0.window?.firstResponder === $0 } ?? false }

    // Taste aus dem Terminal weiterreichen, sobald dort getippt wird.
    // Strg-Tasten aus dem Terminal gehen alle als Byte an Claude, auch die Emacs-Tasten des Felds.
    public func tasteWeiter(_ e: NSEvent) {
        if let folge = EingabeText.ctrlFolge(e) {
            taste?(folge)
            return
        }
        fokus()
        feld?.keyDown(with: e)
    }

    // Text, den das Terminal bekommen hätte (Tippen, Diktat), landet hier.
    public func textWeiter(_ t: String) {
        fokus()
        guard let f = feld else { return }
        f.insertText(t, replacementRange: f.selectedRange())
    }

    public func einfuegen() {
        fokus()
        feld?.paste(nil)
    }

    // Entwurf einer Session: Text und eingefügte Bilder, beim Wechsel gesichert und wieder geladen.
    public var bildZustand: (pfade: [Int: String], zaehler: Int) { (bildPfade, bildZaehler) }
    public func bilderLaden(_ pfade: [Int: String], zaehler: Int) {
        bildPfade = pfade
        bildZaehler = zaehler
    }

    public func bilderLeeren() {
        bildPfade = [:]
        bildZaehler = 0
    }

    // „[Bild 1]“ durch den Dateipfad ersetzen. Claude Code liest Bilddateien aus dem Prompt.
    func mitBildpfaden(_ t: String) -> String {
        var ergebnis = t
        for (n, pfad) in bildPfade { ergebnis = ergebnis.replacingOccurrences(of: "[Bild \(n)]", with: pfad.contains(" ") ? "\"\(pfad)\"" : pfad) }
        return ergebnis
    }

    // Verlauf neu von der Platte lesen: er ist für alle Fenster und Sessions gemeinsam. Neuere Einträge anderer Fenster
    // gehen so beim Speichern nicht verloren und Pfeil hoch findet sie.
    func verlaufNeuLaden() {
        if let d = FileManager.default.contents(atPath: EingabeZustand.verlaufPfad),
           let v = try? JSONDecoder().decode([String].self, from: d) { verlauf = v }
    }

    // Der Entwurf der Session: bei laufender Verlaufsnavigation der gesicherte Text, nicht der gerade angezeigte Verlaufseintrag.
    public var entwurfText: String { verlaufPos == nil ? text : entwurf }

    public func abschicken() {
        var t = EingabeZustand.leer(text) ? "" : text.trimmingCharacters(in: .whitespacesAndNewlines)
        // Den Stand des Panels jetzt holen: panelAntworten läuft bis zu 1 s hinterher (Klick auf einen Knopf, dann Enter).
        // Beginnt die Nachricht mit „/“ oder „!“ (/compact, /clear, !befehl), liest Claude keinen Anhang: nichts anhängen,
        // nichts als gesendet markieren. Die Rückmeldungen bleiben für die nächste normale Nachricht offen.
        let istBefehl = t.hasPrefix("/") || t.hasPrefix("!")
        let json = istBefehl ? nil : panel?()
        if t.isEmpty, json != nil { t = "Rückmeldungen aus dem Panel." }
        guard !t.isEmpty else { return }
        if !t.isEmpty {
            verlaufNeuLaden()
            verlauf.removeAll { $0 == t }
            verlauf.append(t)
            if verlauf.count > 300 { verlauf.removeFirst(verlauf.count - 300) }
            if let d = try? JSONEncoder().encode(verlauf) { try? d.write(to: URL(fileURLWithPath: EingabeZustand.verlaufPfad), options: .atomic) }
        }
        // Panel-Rückmeldungen stehen sichtbar als JSON in der Nachricht, nicht versteckt im Hintergrund.
        var nachricht = mitBildpfaden(t)
        if let json {
            nachricht += "\n\nRückmeldungen aus dem Panel (JSON):\n```json\n" + json + "\n```"
            panelGesendet?()
            panelAntworten = 0
        }
        senden?(nachricht)
        setzen("")
        bilderLeeren()
        verlaufPos = nil
    }

    // `ausVerlauf`: der Text kommt aus der Verlaufsnavigation (Pfeil hoch/runter). Jedes andere Setzen
    // (Sessionwechsel, Senden) beendet die Navigation und verwirft den gesicherten Entwurf.
    public func setzen(_ neu: String, ausVerlauf: Bool = false) {
        if !ausVerlauf {
            verlaufPos = nil
            entwurf = ""
        }
        text = neu
        if let f = feld, f.string != neu {
            f.string = neu
            f.setSelectedRange(NSRange(location: (neu as NSString).length, length: 0))
            f.invalidateIntrinsicContentSize()
        }
        vorschlaegeAktualisieren()
    }

    // Bild aus der Zwischenablage als PNG ablegen und „[Bild n]“ an der Schreibstelle einsetzen.
    public func bildAblegen(_ daten: Data) {
        guard let rep = NSBitmapImageRep(data: daten), let png = rep.representation(using: .png, properties: [:]) else { return }
        guard Bilderablage.ordnerAnlegen() else { return }   // Ordner mit 0700, kein Symlink
        let pfad = "\(EingabeZustand.bilderOrdner)/\(UUID().uuidString.lowercased().prefix(12)).png"
        if (try? png.write(to: URL(fileURLWithPath: pfad))) != nil { bildEinsetzen(pfad) }
    }

    // Vorhandene Bilddatei (aus dem Finder kopiert oder hineingezogen) als „[Bild n]“ einsetzen.
    public func bildEinsetzen(_ pfad: String) {
        bildZaehler += 1
        bildPfade[bildZaehler] = pfad
        let marke = "[Bild \(bildZaehler)]"
        if let f = feld {
            let vorher = f.selectedRange().location
            let s = f.string as NSString
            let davor = vorher > 0 && vorher <= s.length && s.character(at: vorher - 1) != 32 && s.character(at: vorher - 1) != 10
            f.insertText((davor ? " " : "") + marke + " ", replacementRange: f.selectedRange())
        } else {
            setzen(text + (text.isEmpty || text.hasSuffix(" ") ? "" : " ") + marke + " ")
        }
    }

    static let bildEndungen: Set<String> = ["png", "jpg", "jpeg", "gif", "webp", "heic", "tif", "tiff", "bmp"]

    // Dateien oder ein Bild aus einer Zwischenablage oder einem Ziehen übernehmen. false = nichts Passendes darin.
    @discardableResult
    public func ablegen(_ pb: NSPasteboard) -> Bool {
        if let urls = pb.readObjects(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true]) as? [URL], !urls.isEmpty {
            fokus()
            for u in urls {
                if EingabeZustand.bildEndungen.contains(u.pathExtension.lowercased()) {
                    bildEinsetzen(u.path)
                } else if let f = feld {
                    f.insertText((u.path.contains(" ") ? "\"\(u.path)\"" : u.path) + " ", replacementRange: f.selectedRange())
                }
            }
            return true
        }
        if let d = pb.data(forType: .png) ?? pb.data(forType: .tiff) ?? NSImage(pasteboard: pb)?.tiffRepresentation {
            fokus()
            bildAblegen(d)
            return true
        }
        return false
    }

    public static func hatAblage(_ pb: NSPasteboard) -> Bool {
        pb.canReadObject(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true]) || NSImage.canInit(with: pb)
    }

    // Vorschläge für das Wort am Cursor: „/befehl“ am Textanfang oder „@datei“ irgendwo.
    func vorschlaegeAktualisieren() {
        let s = text as NSString
        let cursor = min(feld?.selectedRange().location ?? s.length, s.length)
        var anfang = cursor
        while anfang > 0 {
            let c = s.character(at: anfang - 1)
            if c == 32 || c == 10 || c == 9 { break }
            anfang -= 1
        }
        let wort = s.substring(with: NSRange(location: anfang, length: cursor - anfang))
        var neu: [Vorschlag] = []
        if verlaufPos != nil {
            // Verlaufseintrag im Feld (auch „/befehl“): keine Vorschläge, sonst hielten sie Pfeil hoch und Enter fest.
        } else if wort.hasPrefix("/") {   // an jedem Wortanfang, nicht nur am Textanfang
            let such = wort.dropFirst().lowercased()
            // Plugin-Skills heißen „plugin:skill“: der Teil nach dem Doppelpunkt zählt wie ein Anfang („/finish“ findet „meinplugin:finish“).
            func anfang(_ n: String) -> Bool { n.lowercased().hasPrefix(such) || (n.split(separator: ":").last.map { $0.lowercased().hasPrefix(such) } ?? false) }
            let vorne = befehle.filter { anfang($0.name) }
            let mitte = befehle.filter { !anfang($0.name) && $0.name.lowercased().contains(such) }
            neu = (vorne + mitte).map { Vorschlag(titel: "/" + $0.name, beschreibung: $0.beschreibung, einsetzen: "/" + $0.name + " ") }
        } else if wort.hasPrefix("@"), wort.count >= 2 {
            let such = wort.dropFirst().lowercased()
            let alle = dateienLaden()
            let name = alle.filter { ($0 as NSString).lastPathComponent.lowercased().hasPrefix(such) }
            let rest = alle.filter { !($0 as NSString).lastPathComponent.lowercased().hasPrefix(such) && $0.lowercased().contains(such) }
            neu = (name + rest).prefix(60).map { Vorschlag(titel: "@" + $0, beschreibung: "", einsetzen: "@" + $0 + " ") }
        }
        ersetzVon = anfang
        if neu != vorschlaege {
            vorschlaege = neu
            wahl = 0
        }
    }

    // Dateien des Projektordners. Liefert sofort den Zwischenspeicher und holt die Liste im Hintergrund:
    // beim ersten Mal für den Ordner und danach alle 30 Sekunden neu, damit neue Dateien erscheinen.
    func dateienLaden() -> [String] {
        let o = ordner
        if !o.isEmpty, !dateienLaeuft, dateienOrdner != o || Date().timeIntervalSince(dateienStand) > 30 { dateienHolen(o) }
        return dateienOrdner == o ? dateien : []
    }

    func dateienHolen(_ o: String) {
        dateienLaeuft = true
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            let liste = EingabeZustand.dateienListe(o)
            DispatchQueue.main.async {
                guard let self else { return }
                self.dateienLaeuft = false
                self.dateien = liste
                self.dateienOrdner = o
                self.dateienStand = Date()
                if self.text.contains("@") { self.vorschlaegeAktualisieren() }
            }
        }
    }

    // Per git (Umlaute unmaskiert), sonst die ersten Ebenen ohne versteckte Ordner. Läuft nie auf dem Main-Thread.
    static func dateienListe(_ ordner: String) -> [String] {
        var liste: [String] = []
        let fm = FileManager.default
        if fm.fileExists(atPath: ordner + "/.git") {
            let p = Process()
            p.executableURL = URL(fileURLWithPath: "/usr/bin/git")
            p.arguments = ["-c", "core.quotepath=false", "-C", ordner, "ls-files", "--cached", "--others", "--exclude-standard"]
            let rohr = Pipe()
            p.standardOutput = rohr
            p.standardError = FileHandle.nullDevice
            if (try? p.run()) != nil {
                let d = rohr.fileHandleForReading.readDataToEndOfFile()
                p.waitUntilExit()
                liste = String(decoding: d, as: UTF8.self).split(separator: "\n").map(String.init)
            }
        }
        if liste.isEmpty, let e = fm.enumerator(at: URL(fileURLWithPath: ordner), includingPropertiesForKeys: [.isDirectoryKey],
                                                options: [.skipsHiddenFiles, .skipsPackageDescendants]) {
            for case let u as URL in e {
                if e.level > 4 || u.lastPathComponent == "node_modules" { e.skipDescendants(); continue }
                if (try? u.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) == true { continue }
                liste.append(String(u.path.dropFirst(ordner.count + 1)))
                if liste.count >= 4000 { break }
            }
        }
        return Array(liste.prefix(20000))
    }

    // Leerzeichen nach einem Befehl im Vorschlag: Autofill wie Tab. Ein Vorschlag mit genau dem getippten Namen geht vor,
    // sonst gilt der markierte. nil = ganz normales Leerzeichen (kein Befehl, keine Vorschläge).
    public static func leerzeichenZiel(wort: String, titel: [String], wahl: Int) -> Int? {
        guard titel.indices.contains(wahl), wort.hasPrefix("/"), titel[wahl].hasPrefix("/") else { return nil }
        if let genau = titel.firstIndex(where: { $0.lowercased() == wort.lowercased() }) { return genau }
        return wahl
    }

    func leerzeichenUebernimmt() -> Bool {
        guard let f = feld, f.selectedRange().length == 0 else { return false }
        let cursor = f.selectedRange().location
        let von = min(ersetzVon, cursor)
        let s = f.string as NSString
        guard cursor <= s.length, von <= cursor else { return false }
        let wort = s.substring(with: NSRange(location: von, length: cursor - von))
        guard let i = EingabeZustand.leerzeichenZiel(wort: wort, titel: vorschlaege.map(\.titel), wahl: wahl) else { return false }
        vorschlagNehmen(i)
        return true
    }

    func vorschlagNehmen(_ i: Int? = nil) {
        let n = i ?? wahl
        guard vorschlaege.indices.contains(n), let f = feld else { return }
        let cursor = f.selectedRange().location
        let von = min(ersetzVon, cursor)
        f.insertText(vorschlaege[n].einsetzen, replacementRange: NSRange(location: von, length: cursor - von))
        vorschlaege = []
    }

    func verlaufZurueck() -> Bool {
        if verlaufPos == nil { verlaufNeuLaden() }   // Einträge anderer Fenster mitnehmen
        guard !verlauf.isEmpty else { return false }
        if verlaufPos == nil { entwurf = text }
        let pos = max(0, (verlaufPos ?? verlauf.count) - 1)
        verlaufPos = pos
        setzen(verlauf[pos], ausVerlauf: true)
        return true
    }

    func verlaufVor() -> Bool {
        guard let pos = verlaufPos else { return false }
        if pos + 1 >= verlauf.count {
            verlaufPos = nil
            setzen(entwurf, ausVerlauf: true)
        } else {
            verlaufPos = pos + 1
            setzen(verlauf[pos + 1], ausVerlauf: true)
        }
        return true
    }
}

public final class EingabeText: NSTextView {
    weak var z: EingabeZustand?
    static let maxHoehe: CGFloat = 230

    // Wie ListenText: kein Scrollen im Hintergrund, damit Wischen auch über dem Eingabefeld beim Wisch-Wächter ankommt.
    public override class var isCompatibleWithResponsiveScrolling: Bool { false }

    override public var intrinsicContentSize: NSSize { NSSize(width: NSView.noIntrinsicMetric, height: hoehe(fuer: bounds.width)) }

    func hoehe(fuer breite: CGFloat) -> CGFloat {
        let innen = breite - 2 * textContainerInset.width - 2 * (textContainer?.lineFragmentPadding ?? 0)
        guard innen > 20 else { return 34 }
        let f = font ?? .systemFont(ofSize: 14)
        let probe = string.isEmpty || string.hasSuffix("\n") ? string + " " : string
        let r = (probe as NSString).boundingRect(
            with: NSSize(width: innen, height: .greatestFiniteMagnitude),
            options: [.usesLineFragmentOrigin, .usesFontLeading], attributes: [.font: f])
        return max(34, ceil(r.height) + 2 * textContainerInset.height + 2)
    }

    var aufErsterZeile: Bool {
        let s = string as NSString
        return s.range(of: "\n", options: [], range: NSRange(location: 0, length: min(selectedRange().location, s.length))).location == NSNotFound
    }

    var aufLetzterZeile: Bool {
        let s = string as NSString
        let ab = min(selectedRange().location + selectedRange().length, s.length)
        return s.range(of: "\n", options: [], range: NSRange(location: ab, length: s.length - ab)).location == NSNotFound
    }

    // Strg gehört Claude Code: Strg+Buchstabe und Strg+@ [ \ ] ^ _ gehen als Steuerbyte ans Terminal,
    // auch Chords wie Strg+X Strg+S (0x18 0x13). App-Kürzel laufen nur über Cmd.
    public static func ctrlFolge(_ e: NSEvent) -> String? {
        guard e.modifierFlags.intersection([.control, .command, .option]) == .control,
              let s = e.charactersIgnoringModifiers?.unicodeScalars, s.count == 1, let v = s.first?.value else { return nil }
        switch v {
        case 0x61...0x7A: return String(UnicodeScalar(UInt8(v - 0x60)))   // a … z
        case 0x40...0x5F: return String(UnicodeScalar(UInt8(v - 0x40)))   // @ A … Z [ \ ] ^ _
        default: return nil
        }
    }

    // Emacs-Tasten bearbeiten im Feld weiter das Feld: Strg+A/E Zeilenanfang/-ende, K Rest löschen,
    // P/N Zeile hoch/runter, F/B Zeichen vor/zurück, H/D Zeichen löschen. Alle anderen Strg-Tasten gehen als Byte an Claude.
    static let emacsImFeld: Set<String> = ["a", "e", "k", "p", "n", "f", "b", "h", "d"]

    // Leerzeichen nach einem Befehl mit Vorschlägen übernimmt den Vorschlag („/ki“ + Leertaste = „/skills “).
    override public func insertText(_ string: Any, replacementRange: NSRange) {
        let t = (string as? String) ?? (string as? NSAttributedString)?.string
        if t == " ", z?.leerzeichenUebernimmt() == true { return }
        super.insertText(string, replacementRange: replacementRange)
    }

    override public func keyDown(with e: NSEvent) {
        // Strg+J = neue Zeile im Feld wie Shift+Enter. Als Byte ans Terminal ließe es Claudes eigenes Eingabefeld wachsen und schöbe dieses Feld aus dem Fenster.
        if e.modifierFlags.intersection([.control, .command, .option]) == .control, e.charactersIgnoringModifiers?.lowercased() == "j" {
            insertNewlineIgnoringFieldEditor(nil)
            return
        }
        if let folge = EingabeText.ctrlFolge(e), !EingabeText.emacsImFeld.contains(e.charactersIgnoringModifiers?.lowercased() ?? "") {
            z?.taste?(folge)
            return
        }
        super.keyDown(with: e)
    }

    override public func doCommand(by sel: Selector) {
        guard let z else { return super.doCommand(by: sel) }
        let shift = NSApp.currentEvent?.modifierFlags.contains(.shift) == true
        switch sel {
        case #selector(insertNewline(_:)):
            if shift { insertNewlineIgnoringFieldEditor(nil) } else if !z.vorschlaege.isEmpty { z.vorschlagNehmen() } else { z.abschicken() }
        case #selector(insertTab(_:)):
            if !z.vorschlaege.isEmpty { z.vorschlagNehmen() }
        case #selector(insertBacktab(_:)):
            z.taste?("\u{1b}[Z")   // Shift+Tab: Berechtigungsmodus weiterschalten
        case #selector(cancelOperation(_:)):
            if !z.vorschlaege.isEmpty { z.vorschlaege = [] } else { z.taste?("\u{1b}") }   // Esc: Claude unterbrechen, zweimal = zurückspulen
        case #selector(moveLeft(_:)):
            if EingabeZustand.leer(string) {
                if !string.isEmpty { EingabeZustand.unsichtbarMerken(string); z.setzen("") }
                z.zurueck?()
            } else { super.doCommand(by: sel) }
        case #selector(moveUp(_:)):
            if !z.vorschlaege.isEmpty { z.wahl = max(0, z.wahl - 1) } else if !(aufErsterZeile && z.verlaufZurueck()) { super.doCommand(by: sel) }
        case #selector(moveDown(_:)):
            if !z.vorschlaege.isEmpty { z.wahl = min(z.vorschlaege.count - 1, z.wahl + 1) } else if !(aufLetzterZeile && z.verlaufVor()) { super.doCommand(by: sel) }
        default:
            super.doCommand(by: sel)
        }
    }

    // Cmd+V wie in Claude Code: Text, wenn die Zwischenablage Text hat. Sonst das Bild als „[Bild n]“ an der Schreibstelle.
    // Dateien aus dem Finder: Bilddateien als „[Bild n]“, andere als Pfad.
    override public func paste(_ sender: Any?) {
        let pb = NSPasteboard.general
        let text = pb.string(forType: .string) ?? ""
        let hatDateien = pb.canReadObject(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true])
        if hatDateien || text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty, z?.ablegen(pb) == true { return }
        pasteAsPlainText(sender)
    }

    // Ein reines Textfeld sperrt „Einfügen“, wenn nur ein Bild in der Zwischenablage liegt. Cmd+V deshalb selbst behandeln.
    override public func performKeyEquivalent(with e: NSEvent) -> Bool {
        let mods = e.modifierFlags.intersection([.command, .shift, .option, .control])
        if mods == .command, e.charactersIgnoringModifiers?.lowercased() == "v", window?.firstResponder === self {
            paste(nil)
            return true
        }
        return super.performKeyEquivalent(with: e)
    }

    override public func validateUserInterfaceItem(_ item: NSValidatedUserInterfaceItem) -> Bool {
        if item.action == #selector(paste(_:)) { return true }
        return super.validateUserInterfaceItem(item)
    }

    // Dateien und Bilder ins Eingabefeld ziehen. Text zieht das Textfeld wie gewohnt.
    override public func draggingEntered(_ s: NSDraggingInfo) -> NSDragOperation {
        EingabeZustand.hatAblage(s.draggingPasteboard) ? .copy : super.draggingEntered(s)
    }

    override public func draggingUpdated(_ s: NSDraggingInfo) -> NSDragOperation {
        EingabeZustand.hatAblage(s.draggingPasteboard) ? .copy : super.draggingUpdated(s)
    }

    override public func performDragOperation(_ s: NSDraggingInfo) -> Bool {
        if EingabeZustand.hatAblage(s.draggingPasteboard), z?.ablegen(s.draggingPasteboard) == true { return true }
        return super.performDragOperation(s)
    }
}

// Scrollbereich, der das Textfeld immer genau so breit hält wie sichtbar (sonst lief der Text links aus dem Bild).
final class EingabeScroll: NSScrollView {
    override func layout() {
        super.layout()
        guard let t = documentView else { return }
        let b = contentSize.width
        if abs(t.frame.width - b) > 0.5 {
            t.setFrameSize(NSSize(width: b, height: t.frame.height))
            (t as? NSTextView)?.textContainer?.containerSize = NSSize(width: b, height: .greatestFiniteMagnitude)
        }
    }
}

struct EingabeFeld: NSViewRepresentable {
    @ObservedObject var z: EingabeZustand

    func makeCoordinator() -> Koordinator { Koordinator(z) }

    func makeNSView(context: Context) -> NSScrollView {
        let scroll = EingabeScroll()
        scroll.drawsBackground = false
        scroll.hasVerticalScroller = true
        scroll.autohidesScrollers = true
        scroll.borderType = .noBorder
        let t = EingabeText(frame: .zero)
        t.minSize = NSSize(width: 0, height: 34)
        t.maxSize = NSSize(width: CGFloat.greatestFiniteMagnitude, height: CGFloat.greatestFiniteMagnitude)
        t.z = z
        z.feld = t
        t.string = z.text
        t.isRichText = false
        t.allowsUndo = true
        t.font = .systemFont(ofSize: 14)
        t.textColor = NSColor(Farbe.text)
        t.insertionPointColor = NSColor(Farbe.akzent)
        t.drawsBackground = false
        t.textContainerInset = NSSize(width: 4, height: 8)
        t.textContainer?.widthTracksTextView = true
        t.isVerticallyResizable = true
        t.isHorizontallyResizable = false
        t.autoresizingMask = [.width]
        t.isAutomaticQuoteSubstitutionEnabled = false
        t.isAutomaticDashSubstitutionEnabled = false
        t.isAutomaticTextReplacementEnabled = false
        t.delegate = context.coordinator
        t.registerForDraggedTypes([.fileURL, .png, .tiff, .string])
        scroll.documentView = t
        return scroll
    }

    func updateNSView(_ scroll: NSScrollView, context: Context) {
        guard let t = scroll.documentView as? EingabeText else { return }
        if t.string != z.text, t.window?.firstResponder !== t { t.string = z.text }
    }

    func sizeThatFits(_ vorschlag: ProposedViewSize, nsView scroll: NSScrollView, context: Context) -> CGSize? {
        let b = vorschlag.width ?? 400
        let h = (scroll.documentView as? EingabeText)?.hoehe(fuer: b) ?? 34
        return CGSize(width: b, height: min(EingabeText.maxHoehe, h))
    }

    final class Koordinator: NSObject, NSTextViewDelegate {
        let z: EingabeZustand
        init(_ z: EingabeZustand) { self.z = z }
        func textDidChange(_ n: Notification) {
            guard let t = n.object as? EingabeText else { return }
            z.text = t.string
            z.verlaufPos = nil
            z.vorschlaegeAktualisieren()
            t.invalidateIntrinsicContentSize()
        }
        func textViewDidChangeSelection(_ n: Notification) { z.vorschlaegeAktualisieren() }
    }
}

public struct EingabeAnsicht: View {
    @ObservedObject var z: EingabeZustand
    public init(_ z: EingabeZustand) { self.z = z }

    public var body: some View {
        VStack(spacing: 6) {
            Spacer(minLength: 0)
            if !z.vorschlaege.isEmpty {
                ScrollViewReader { leser in
                    ScrollView(.vertical) {
                        VStack(spacing: 2) {
                            ForEach(Array(z.vorschlaege.enumerated()), id: \.offset) { i, v in
                                HStack(spacing: 12) {
                                    Text(v.titel).font(.system(size: 12.5, weight: .medium, design: .monospaced)).foregroundColor(Farbe.text).lineLimit(1)
                                    Text(v.beschreibung).font(Schrift.klein).foregroundColor(Farbe.leise).lineLimit(1)
                                    Spacer(minLength: 0)
                                }
                                .padding(.horizontal, 10).frame(height: 28)
                                .background(i == z.wahl ? Farbe.toenung(Farbe.akzent, 1.2) : Color.clear)
                                .clipShape(RoundedRectangle(cornerRadius: Radius.klein))
                                .contentShape(Rectangle())
                                .onTapGesture { z.vorschlagNehmen(i) }
                                .id(i)
                            }
                        }
                        .padding(5)
                    }
                    .frame(height: min(6, CGFloat(z.vorschlaege.count)) * 30 + 10)
                    .onChange(of: z.wahl) { w in leser.scrollTo(w) }
                }
                .flaeche(Farbe.karteHoch, radius: 10)
            }
            HStack(alignment: .bottom, spacing: 8) {
                Image(systemName: "chevron.right")
                    .font(.system(size: 12, weight: .medium))
                    .foregroundColor(z.hatFokus ? Farbe.akzent : Farbe.dezent)
                    .frame(height: 34)
                ZStack(alignment: .topLeading) {
                    if z.text.isEmpty {
                        Text("Nachricht an Claude").font(.system(size: 14)).foregroundColor(Farbe.dezent)
                            .padding(.leading, 9).padding(.top, 8)
                            .allowsHitTesting(false)
                    }
                    EingabeFeld(z: z)
                }
                if z.panelAntworten > 0 {
                    // Sichtbar vor dem Senden: so viele Rückmeldungen aus dem Panel gehen mit.
                    HStack(spacing: 6) {
                        Image(systemName: "checklist").font(.system(size: 11, weight: .regular))
                        Text("\(z.panelAntworten) aus dem Panel").font(Schrift.kleinMittel)
                    }
                    .foregroundColor(Farbe.akzent)
                    .padding(.horizontal, 10).frame(height: 24)
                    .background(Farbe.toenung(Farbe.akzent, 1.2))
                    .overlay(Capsule().strokeBorder(Farbe.akzent.opacity(0.35)))
                    .clipShape(Capsule())
                    .padding(.bottom, 5)
                    .help("Diese Rückmeldungen gehen mit der nächsten Nachricht an Claude")
                }
                // Primärknopf: volle Akzentfläche, sobald es etwas zu senden gibt.
                let leer = z.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && z.panelAntworten == 0
                Image(systemName: "arrow.up")
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundColor(leer ? Farbe.dezent : Farbe.akzentText)
                    .frame(width: 30, height: 30)
                    .background(leer ? Farbe.flaecheTief : Farbe.akzent)
                    .clipShape(Circle())
                    .padding(.bottom, 2)
                    .contentShape(Circle())
                    .onTapGesture { z.abschicken() }
            }
            .padding(.horizontal, 10).padding(.vertical, 4)
            .flaeche(Farbe.karte, rand: z.hatFokus ? Farbe.akzent.opacity(0.8) : Farbe.linieStark, radius: Radius.gross)
            .kartenSchatten()
            .contentShape(Rectangle())
            .onTapGesture { z.fokus() }
        }
        .padding(.horizontal, 12).padding(.top, 6).padding(.bottom, 10)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottom)
        .background(Farbe.inhalt)
    }
}

public enum Befehle {
    // Mehrere Befehle in einer Zeile („/finish /kimai 5 min“): Claude nähme den zweiten als Argument des ersten.
    // Einzeilige Nachricht, die mit einem bekannten Befehl beginnt: vor jedem weiteren bekannten Befehl wird getrennt.
    public static func trennen(_ text: String, bekannt: [String]) -> [String] {
        let t = text.trimmingCharacters(in: .whitespaces)
        guard t.hasPrefix("/"), !t.contains("\n"), !bekannt.isEmpty else { return [text] }
        let namen = Set(bekannt.map { $0.lowercased() })
        func istBefehl(_ wort: Substring) -> Bool { wort.hasPrefix("/") && namen.contains(wort.dropFirst().lowercased()) }
        let woerter = t.split(separator: " ", omittingEmptySubsequences: true)
        guard let erstes = woerter.first, istBefehl(erstes) else { return [text] }
        var teile: [[Substring]] = [[]]
        for (i, w) in woerter.enumerated() {
            if i > 0, istBefehl(w) { teile.append([]) }
            teile[teile.count - 1].append(w)
        }
        guard teile.count > 1 else { return [text] }
        return teile.map { $0.joined(separator: " ") }
    }

    // Rückfall, solange der Mod noch keine Liste geliefert hat: eingebaute Befehle, Skills und Commands aus ~/.claude und dem Projekt.
    static let eingebaut = [
        "add-dir", "agents", "clear", "compact", "config", "context", "cost", "doctor", "effort", "exit", "export",
        "help", "hooks", "ide", "init", "login", "logout", "mcp", "memory", "model", "permissions", "plugin",
        "release-notes", "rename", "resume", "review", "rewind", "status", "statusline", "terminal-setup", "todos", "usage", "vim",
    ]

    public static func fuer(_ ordner: String) -> [(name: String, beschreibung: String)] {
        var namen = Set(eingebaut)
        let fm = FileManager.default
        for basis in [NSHomeDirectory() + "/.claude", ordner + "/.claude"] {
            for d in (try? fm.contentsOfDirectory(atPath: basis + "/skills")) ?? [] where !d.hasPrefix(".") { namen.insert(d) }
            for d in (try? fm.contentsOfDirectory(atPath: basis + "/commands")) ?? [] where d.hasSuffix(".md") { namen.insert(String(d.dropLast(3))) }
        }
        return namen.sorted().map { ($0, "") }
    }

    // Liste aus <session-id>.befehle.json, geschrieben vom Mod aus `$.command.list()`.
    public static func ausDatei(_ pfad: String) -> [(name: String, beschreibung: String)]? {
        guard let d = FileManager.default.contents(atPath: pfad),
              let l = (try? JSONSerialization.jsonObject(with: d)) as? [[String: Any]], !l.isEmpty else { return nil }
        return l.compactMap { e in (e["name"] as? String).map { ($0, (e["beschreibung"] as? String) ?? "") } }
    }
}
