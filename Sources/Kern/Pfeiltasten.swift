import AppKit

// Pfeiltasten in der Übersicht wie Wischen und Scrollen: links = zurück, rechts = hinein, hoch und runter bewegen die Markierung.
// Nur, solange niemand schreibt. In der Session gehören die Pfeiltasten dem Eingabefeld und Claude (Pfeil links im leeren Feld führt
// dort weiter zurück, Pfeil hoch holt frühere Eingaben, beides im Feld selbst). Mit Cmd, Option, Ctrl oder Shift bleibt die Taste, wie sie ist.
public enum Pfeiltasten {
    public static let links: UInt16 = 123, rechts: UInt16 = 124, runter: UInt16 = 125, hoch: UInt16 = 126

    public enum Weg: Equatable {
        case weiter                 // Taste geht unverändert weiter (Textfeld, Menü, Session, Claude)
        case wisch(rechts: Bool)    // wie Wischen: Fenster.wischAusloesen
        case scroll(runter: Bool)   // wie Scrollen: Projekte.scrollSchritt
    }

    public struct Lage: Equatable {
        public var inSession: Bool
        public var schreibt: Bool     // Textfeld mit Fokus, Suche oder Einstellungen offen, Name wird getippt
        public var menueOffen: Bool   // Auswahl, Rechtsklick-Menü oder Popup oben rechts: die Taste schließt es
        public var zusatz: Bool       // Cmd, Option, Ctrl oder Shift gedrückt
        public init(inSession: Bool = false, schreibt: Bool = false, menueOffen: Bool = false, zusatz: Bool = false) {
            self.inSession = inSession
            self.schreibt = schreibt
            self.menueOffen = menueOffen
            self.zusatz = zusatz
        }
    }

    public static func zusatz(_ f: NSEvent.ModifierFlags) -> Bool { !f.intersection([.command, .option, .control, .shift]).isEmpty }

    public static func istPfeil(_ code: UInt16) -> Bool { (links...hoch).contains(code) }

    public static func weg(_ code: UInt16, _ l: Lage) -> Weg {
        guard istPfeil(code), !l.inSession, !l.schreibt, !l.menueOffen, !l.zusatz else { return .weiter }
        switch code {
        case links: return .wisch(rechts: false)
        case rechts: return .wisch(rechts: true)
        case runter: return .scroll(runter: true)
        default: return .scroll(runter: false)
        }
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
}
