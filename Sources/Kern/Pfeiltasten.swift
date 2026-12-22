import AppKit

// Pfeiltasten in der Übersicht wie Wischen und Scrollen: links = zurück, rechts = hinein, hoch und runter bewegen die Markierung.
// In der Projektliste ganz oben (Kartenraster) wandert die Markierung in alle vier Richtungen, Enter öffnet die Karte.
// Nur, solange niemand schreibt. In der Session gehören die Pfeiltasten dem Eingabefeld und Claude (Pfeil links im leeren Feld führt
// dort weiter zurück, Pfeil hoch holt frühere Eingaben, beides im Feld selbst). Mit Cmd, Option, Ctrl oder Shift bleibt die Taste, wie sie ist.
public enum Pfeiltasten {
    public static let links: UInt16 = 123, rechts: UInt16 = 124, runter: UInt16 = 125, hoch: UInt16 = 126

    public enum Richtung: Equatable { case links, rechts, hoch, runter }

    public enum Weg: Equatable {
        case weiter                 // Taste geht unverändert weiter (Textfeld, Menü, Session, Claude)
        case wisch(rechts: Bool)    // wie Wischen: Fenster.wischAusloesen
        case scroll(runter: Bool)   // wie Scrollen: Projekte.scrollSchritt
        case raster(Richtung)       // Kartenraster der Projektliste: Projekte.rasterSchritt
    }

    public struct Lage: Equatable {
        public var inSession: Bool
        public var schreibt: Bool     // Textfeld mit Fokus, Suche oder Einstellungen offen, Name wird getippt
        public var menueOffen: Bool   // Auswahl, Rechtsklick-Menü oder Popup oben rechts: die Taste schließt es
        public var zusatz: Bool       // Cmd, Option, Ctrl oder Shift gedrückt
        public var projektRaster: Bool   // Projektliste ganz oben mit den Karten (kein Projekt offen, nicht Reiter Aktiv)
        public init(inSession: Bool = false, schreibt: Bool = false, menueOffen: Bool = false, zusatz: Bool = false, projektRaster: Bool = false) {
            self.inSession = inSession
            self.schreibt = schreibt
            self.menueOffen = menueOffen
            self.zusatz = zusatz
            self.projektRaster = projektRaster
        }
    }

    public static func zusatz(_ f: NSEvent.ModifierFlags) -> Bool { !f.intersection([.command, .option, .control, .shift]).isEmpty }

    public static func istPfeil(_ code: UInt16) -> Bool { (links...hoch).contains(code) }

    public static func weg(_ code: UInt16, _ l: Lage) -> Weg {
        guard istPfeil(code), !l.inSession, !l.schreibt, !l.menueOffen, !l.zusatz else { return .weiter }
        if l.projektRaster {
            switch code {
            case links: return .raster(.links)
            case rechts: return .raster(.rechts)
            case runter: return .raster(.runter)
            default: return .raster(.hoch)
            }
        }
        switch code {
        case links: return .wisch(rechts: false)
        case rechts: return .wisch(rechts: true)
        case runter: return .scroll(runter: true)
        default: return .scroll(runter: false)
        }
    }

    // Kartenraster: Ziel der Markierung von Karte `i` aus (nil = keine markiert). Links und rechts gehen zur Nachbarkarte, am
    // Zeilenende weiter in die nächste oder vorige Zeile. Hoch und runter bleiben in der Spalte, unter einer Karte ohne Karte
    // darunter (letzte, unvollständige Zeile) die letzte Karte. Am Anfang und Ende der Liste: nil, es passiert nichts.
    // Ohne Markierung wie beim Scrollen: runter und rechts zur ersten Karte, hoch und links zur letzten.
    public static func rasterZiel(_ i: Int?, anzahl n: Int, spalten: Int, _ r: Richtung) -> Int? {
        guard n > 0 else { return nil }
        let s = max(1, spalten)
        guard let i, (0..<n).contains(i) else { return r == .runter || r == .rechts ? 0 : n - 1 }
        switch r {
        case .links: return i > 0 ? i - 1 : nil
        case .rechts: return i < n - 1 ? i + 1 : nil
        case .hoch: return i - s >= 0 ? i - s : nil
        case .runter:
            if i + s < n { return i + s }
            return i / s < (n - 1) / s ? n - 1 : nil
        }
    }

    // MARK: Pfeil links in der Session

    // Claude Code öffnet bei Pfeil links in seiner leeren Eingabezeile die Agents-Ansicht, abschalten lässt sich das nicht.
    // Deshalb geht Pfeil links (ohne Cmd, Option, Ctrl, Shift) nur an Claude, wenn sicher erkannt ist, dass die Taste dort etwas
    // anderes tut. Sonst nimmt die App sie: eine Ebene zurück.
    public enum LinksGrund: Equatable {
        case dialog          // Claudes Auswahldialog oder Menü (Freigabe, Modellwahl mit Effort-Regler, Reiter im Dialog)
        case agentsAnsicht   // die Agents-Ansicht ist schon offen (von Hand über Claudes eigenen Weg)
        case textLinks       // in Claudes Eingabezeile steht Text links von der Schreibstelle (Reiter Terminal): Cursor wandert
    }

    // Was das Terminal zeigt: Zeilen, je Zeile die erste invertierte Zelle (Claude zeichnet seine Schreibstelle invertiert)
    // und der Terminal-Cursor, nur wenn er sichtbar ist. Spalten zählen Zellen.
    public struct Bild {
        public var zeilen: [String]
        public var invers: [Int: Int]
        public var cursor: (zeile: Int, spalte: Int)?
        public init(zeilen: [String], invers: [Int: Int] = [:], cursor: (zeile: Int, spalte: Int)? = nil) {
            self.zeilen = zeilen
            self.invers = invers
            self.cursor = cursor
        }
    }

    // nil = Pfeil links nicht an Claude schicken. Im Zweifel nil: unlesbar, beim Neuzeichnen, Claude arbeitet, Platzhalter
    // oder Vorschlag in der leeren Zeile, Fußzeile „← 2 agents“.
    public static func linksAnClaude(_ b: Bild) -> LinksGrund? {
        let z = b.zeilen.map { $0.replacingOccurrences(of: "\u{0}", with: " ").replacingOccurrences(of: "\u{00A0}", with: " ") }
        guard z.count > 2 else { return nil }
        let rahmen = TerminalStatus.eingabeRahmen(z)
        // Agents-Ansicht: ihre Marke steht im eigenen Eingabebereich oder darunter. Steht sie über Claudes Eingabebereich,
        // ist sie nur Text in Claudes Ausgabe.
        if let m = TerminalStatus.agentsMarke(z), !(rahmen.map { $0.oben > m } ?? false) { return .agentsAnsicht }
        if let r = rahmen { return textLinks(z, r, b) ? .textLinks : nil }
        // Ohne Claudes Eingabebereich: Dialog nur, wenn eine Option mit „❯“ markiert ist (Claudes Auswahl). Eine nummerierte
        // Liste in Claudes Ausgabe, halb neu gezeichnet, hat keine.
        let unten = z.suffix(30)
        if TerminalDialog.lesen(z) != nil, unten.contains(where: { $0.trimmingCharacters(in: .whitespaces).hasPrefix("❯") }) { return .dialog }
        // Regler oder Reiter im Dialog: Claude nennt Pfeil links und rechts in seiner Fußzeile (z. B. „← → to adjust“).
        if z.suffix(8).contains(where: linksRechtsHinweis) { return .dialog }
        return nil
    }

    static func linksRechtsHinweis(_ s: String) -> Bool {
        let t = s.lowercased()
        guard (t.contains("←") && t.contains("→")) || t.contains("left/right") else { return false }
        return ["adjust", "switch", "change", "navigate", "select", "cycle"].contains { t.contains($0) }
    }

    // Schreibstelle in Claudes Eingabebereich: erste invertierte Zelle zwischen den Randlinien, sonst der sichtbare Terminal-Cursor.
    // Text links davon: in der Zeile mit „❯“ ein Zeichen zwischen Textanfang und Schreibstelle, oder die Schreibstelle steht in
    // einer Folgezeile. Platzhalter und Vorschläge beginnen an der Schreibstelle, zählen also nicht.
    static func textLinks(_ z: [String], _ r: (oben: Int, unten: Int), _ b: Bild) -> Bool {
        let erste = r.oben + 1
        guard erste < r.unten else { return false }
        var stelle: (zeile: Int, spalte: Int)? = nil
        for zeile in erste..<r.unten { if let s = b.invers[zeile] { stelle = (zeile, s); break } }
        if stelle == nil, let c = b.cursor, c.zeile >= erste, c.zeile < r.unten { stelle = c }
        guard let s = stelle else { return false }
        if s.zeile > erste { return true }
        let zeichen = Array(z[erste])
        guard let pfeil = zeichen.firstIndex(where: { $0 == "❯" || $0 == ">" }) else { return false }
        let anfang = pfeil + 2
        guard s.spalte > anfang, anfang < zeichen.count else { return false }
        return zeichen[anfang..<min(s.spalte, zeichen.count)].contains { !$0.isWhitespace }
    }
}

extension Auswahl {
    // Ein eigenes Popup ist offen (Auswahl, Rechtsklick-Menü, Listen oben rechts). Jede Taste schließt es zuerst.
    public static var offen: Bool { panel != nil }
}

extension Projekte {
    // Seitwärts in der Übersicht, für Wischen und Pfeil links/rechts. Links = zurück, rechts = hinein.
    // Projekt (auch Reiter Aktiv und Resume) -> links -> Projektliste, die Karte bleibt markiert. -> rechts -> markierte Session (wieder).
    // Projektliste -> rechts -> markierte Karte (hineingehen). Reiter „Aktiv“ oben -> rechts -> markierte Session, links nichts.
    // vorgabe: Projekt der zuletzt offenen Session. wieder: in die markierte Session, im Fenster sessionWieder.
    public func seitwaerts(rechts: Bool, vorgabe: String?, wieder: () -> Bool) -> Bool {
        if offen != nil { return rechts ? wieder() : rausgehen() }
        guard rechts else { return false }
        if ansicht == .projekte { return hineingehen(vorgabe: vorgabe) }
        return wieder()
    }

    // Kartenraster der Projektliste: dieselben Maße wie im LazyVGrid der KartenAnsicht.
    public static let kartenMin: CGFloat = 240, kartenMax: CGFloat = 340, kartenAbstand: CGFloat = 16

    // Spalten, die ein LazyVGrid mit GridItem(.adaptive(minimum: kartenMin), spacing: kartenAbstand) bei dieser Breite bildet.
    public static func spalten(breite: CGFloat) -> Int {
        max(1, Int(((breite + kartenAbstand) / (kartenMin + kartenAbstand)).rounded(.down)))
    }

    // Pfeiltaste im Kartenraster: Markierung zur Nachbarkarte (Pfeiltasten.rasterZiel). Am Rand passiert nichts,
    // die Taste ist trotzdem verbraucht.
    public func rasterSchritt(_ r: Pfeiltasten.Richtung) -> Bool {
        guard offen == nil, ansicht == .projekte, !reihenfolge.isEmpty else { return false }
        let i = markiertProjekt.flatMap { reihenfolge.firstIndex(of: $0) }
        if let z = Pfeiltasten.rasterZiel(i, anzahl: reihenfolge.count, spalten: kartenSpalten, r) { markiertProjekt = reihenfolge[z] }
        return true
    }

    // Enter in der Projektliste: die markierte Karte öffnen, wie ein Klick auf sie. Ohne Markierung nichts.
    public func karteOeffnen() -> Bool {
        guard offen == nil, ansicht == .projekte, let m = markiertProjekt, reihenfolge.contains(m) else { return false }
        auswahl = []
        offen = m
        return true
    }
}
