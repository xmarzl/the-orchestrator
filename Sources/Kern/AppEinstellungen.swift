import SwiftUI
import AppKit

// Aussehen der App: dem hellen oder dunklen Modus von macOS folgen oder fest hell bzw. dunkel.
public enum Aussehen: String, CaseIterable {
    case automatisch, hell, dunkel

    // Erscheinung für die ganze App, nil = macOS folgen.
    public var erscheinung: NSAppearance? {
        switch self {
        case .automatisch: return nil
        case .hell: return NSAppearance(named: .aqua)
        case .dunkel: return NSAppearance(named: .darkAqua)
        }
    }
}

// Einstellungen der App selbst (nicht von Claude Code). Wert in UserDefaults, jede Änderung speichert sofort.
// Chat-Ansicht: Standard aus. LEITSTAND_CHAT=1 schaltet sie für diesen Lauf an, ohne zu speichern.
// Leere Ordner unten: Standard an. Wartende nach oben: Standard aus. Sekunden anzeigen: Standard an. Benachrichtigungen: Standard an (wertet ein anderes Paket aus).
// Aussehen: Standard automatisch. Design.folgen setzt es auf die App, der Wechsel wirkt sofort.
// Cmd+Q beendet Chats: Standard aus. Wirkt beim App-Ende (Kindprozesse.appEnde), auch bei SIGTERM/SIGHUP/SIGINT.
public final class AppEinstellungen: ObservableObject {
    public static let shared = AppEinstellungen()
    public static let gruppe = "The Orchestrator"
    public static let anzahl = 8   // Zeilen der Gruppe, für die Zahl in der Seitenleiste
    static let schluessel = "chatAnsicht"
    static let schluesselLeereOrdnerUnten = "leereOrdnerUnten"
    static let schluesselWartendeNachOben = "wartendeNachOben"
    static let schluesselSekunden = "sekundenAnzeigen"
    static let schluesselBenachrichtigungen = "benachrichtigungen"
    static let schluesselCmdQ = "cmdQBeendetChats"
    static let schluesselAussehen = "aussehen"

    let defaults: UserDefaults
    @Published public var chatAnsicht: Bool {
        didSet { defaults.set(chatAnsicht, forKey: AppEinstellungen.schluessel) }
    }
    @Published public var leereOrdnerUnten: Bool {
        didSet { defaults.set(leereOrdnerUnten, forKey: AppEinstellungen.schluesselLeereOrdnerUnten) }
    }
    @Published public var wartendeNachOben: Bool {
        didSet { defaults.set(wartendeNachOben, forKey: AppEinstellungen.schluesselWartendeNachOben) }
    }
    @Published public var sekundenAnzeigen: Bool {
        didSet { defaults.set(sekundenAnzeigen, forKey: AppEinstellungen.schluesselSekunden) }
    }
    @Published public var benachrichtigungen: Bool {
        didSet { defaults.set(benachrichtigungen, forKey: AppEinstellungen.schluesselBenachrichtigungen) }
    }
    @Published public var cmdQBeendetChats: Bool {
        didSet { defaults.set(cmdQBeendetChats, forKey: AppEinstellungen.schluesselCmdQ) }
    }
    @Published public var aussehen: Aussehen {
        didSet { defaults.set(aussehen.rawValue, forKey: AppEinstellungen.schluesselAussehen) }
    }

    public init(defaults: UserDefaults = .standard, umgebung: [String: String] = ProcessInfo.processInfo.environment) {
        self.defaults = defaults
        chatAnsicht = umgebung["LEITSTAND_CHAT"] == "1" || defaults.bool(forKey: AppEinstellungen.schluessel)
        leereOrdnerUnten = (defaults.object(forKey: AppEinstellungen.schluesselLeereOrdnerUnten) as? Bool) ?? true
        wartendeNachOben = defaults.bool(forKey: AppEinstellungen.schluesselWartendeNachOben)
        sekundenAnzeigen = (defaults.object(forKey: AppEinstellungen.schluesselSekunden) as? Bool) ?? true
        benachrichtigungen = (defaults.object(forKey: AppEinstellungen.schluesselBenachrichtigungen) as? Bool) ?? true
        cmdQBeendetChats = defaults.bool(forKey: AppEinstellungen.schluesselCmdQ)
        aussehen = defaults.string(forKey: AppEinstellungen.schluesselAussehen).flatMap(Aussehen.init) ?? .automatisch
    }
}

// Zeilen der Gruppe „The Orchestrator“ im Einstellungsmenü. Neben dem Titel steht ein Fragezeichen, sein Popup (Hinweis.swift) erklärt die Wirkung.
public struct AppEinstellungenListe: View {
    @ObservedObject var a: AppEinstellungen
    public init(_ a: AppEinstellungen = .shared) { self.a = a }

    static let aussehenText = "Automatisch: Die App folgt dem hellen oder dunklen Modus von macOS. Hell und Dunkel gelten immer, egal was in macOS eingestellt ist."
    static let chatText = "Neue Sessions starten direkt im Chat. Im Chat läuft Claude als eigener Prozess ohne Terminal, du schreibst im Chat. Aus: Neue Sessions starten im Terminal."
    static let leereText = "Ordner ohne Session rutschen ans Ende der Liste, alphabetisch. Angepinnte Ordner bleiben oben."
    static let wartendeText = "Ordner und Sessions, in denen etwas auf deine Eingabe wartet, rutschen nach oben, sofern sie nicht angepinnt sind. Aus: Die Reihenfolge bleibt, wie du sie gelegt hast."
    static let sekundenText = "Aktiv und Claude unten rechts zeigen Sekunden (dd:hh:mm:ss) und zählen sichtbar jede Sekunde weiter. Aus: nur Tage, Stunden und Minuten (dd:hh:mm)."
    static let meldungText = "macOS meldet sich, wenn eine Session auf dich wartet oder fertig ist."
    static let cmdQText = "An: Cmd+Q beendet alle Chats sofort. Eine laufende Antwort bricht dabei ab. Aus: Ein Chat schreibt seine laufende Antwort zu Ende und endet dann von selbst. Ein ruhender Chat endet sofort. Öffnest du ihn vorher wieder, geht er weiter, sobald die Antwort fertig ist. Sessions im Terminal laufen im Hintergrund und bleiben immer erhalten."

    public var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            zeile("Aussehen", AppEinstellungenListe.aussehenText) {
                ForEach(Aussehen.allCases, id: \.self) { w in knopf(w.rawValue, a.aussehen == w) { a.aussehen = w } }
            }
            Rectangle().fill(Farbe.linie).frame(height: 1)
            zeile("Chat-Ansicht", AppEinstellungenListe.chatText, a.chatAnsicht) { a.chatAnsicht = $0 }
            Rectangle().fill(Farbe.linie).frame(height: 1)
            zeile("Cmd+Q beendet Chats", AppEinstellungenListe.cmdQText, a.cmdQBeendetChats) { a.cmdQBeendetChats = $0 }
            Rectangle().fill(Farbe.linie).frame(height: 1)
            zeile("Leere Ordner unten", AppEinstellungenListe.leereText, a.leereOrdnerUnten) { a.leereOrdnerUnten = $0 }
            Rectangle().fill(Farbe.linie).frame(height: 1)
            zeile("Wartende nach oben", AppEinstellungenListe.wartendeText, a.wartendeNachOben) { a.wartendeNachOben = $0 }
            Rectangle().fill(Farbe.linie).frame(height: 1)
            zeile("Sekunden anzeigen", AppEinstellungenListe.sekundenText, a.sekundenAnzeigen) { a.sekundenAnzeigen = $0 }
            Rectangle().fill(Farbe.linie).frame(height: 1)
            zeile("Benachrichtigungen", AppEinstellungenListe.meldungText, a.benachrichtigungen) { a.benachrichtigungen = $0 }
            Rectangle().fill(Farbe.linie).frame(height: 1)
            UpdateSucheZeile()   // Nach Updates suchen (Update.swift)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    // Zeile mit an und aus.
    func zeile(_ titel: String, _ text: String, _ wert: Bool, _ setzen: @escaping (Bool) -> Void) -> some View {
        zeile(titel, text) {
            knopf("an", wert) { setzen(true) }
            knopf("aus", !wert) { setzen(false) }
        }
    }

    // Titel mit kleinem Fragezeichen. Beim Daraufzeigen steht die ganze Erklärung im Popup, sonst nichts unter der Zeile.
    func zeile<Knoepfe: View>(_ titel: String, _ text: String, @ViewBuilder _ knoepfe: () -> Knoepfe) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 6) {
                Text(titel).font(Schrift.kopf)
                FrageZeichen(text)
            }
            HStack(spacing: 6) { knoepfe() }
        }
        .padding(.vertical, 12)
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    // Optik wie EinstellZeile.knopf: gesetzter Wert mit Akzentkontur und zarter Tönung.
    func knopf(_ t: String, _ gesetzt: Bool, _ aktion: @escaping () -> Void) -> some View {
        Text(t)
            .font(.system(size: 12.5, weight: .medium))
            .foregroundColor(gesetzt ? Farbe.akzent : Farbe.leise)
            .padding(.horizontal, 11).frame(height: 26)
            .flaeche(gesetzt ? Farbe.toenung(Farbe.akzent) : Farbe.karte, rand: gesetzt ? Farbe.akzent.opacity(0.7) : Farbe.linie, radius: Radius.klein)
            .contentShape(Rectangle())
            .onTapGesture(perform: aktion)
    }
}
