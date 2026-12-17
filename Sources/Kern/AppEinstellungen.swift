import SwiftUI

// Einstellungen der App selbst (nicht von Claude Code). Wert in UserDefaults, jede Änderung speichert sofort.
// Chat-Ansicht: Standard aus. LEITSTAND_CHAT=1 schaltet sie für diesen Lauf an, ohne zu speichern.
// Leere Ordner unten: Standard an. Wartende nach oben: Standard aus. Benachrichtigungen: Standard an (wertet ein anderes Paket aus).
public final class AppEinstellungen: ObservableObject {
    public static let shared = AppEinstellungen()
    public static let gruppe = "The Orchestrator"
    public static let anzahl = 4   // Zeilen der Gruppe, für die Zahl in der Seitenleiste
    static let schluessel = "chatAnsicht"
    static let schluesselLeereOrdnerUnten = "leereOrdnerUnten"
    static let schluesselWartendeNachOben = "wartendeNachOben"
    static let schluesselBenachrichtigungen = "benachrichtigungen"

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
    @Published public var benachrichtigungen: Bool {
        didSet { defaults.set(benachrichtigungen, forKey: AppEinstellungen.schluesselBenachrichtigungen) }
    }

    public init(defaults: UserDefaults = .standard, umgebung: [String: String] = ProcessInfo.processInfo.environment) {
        self.defaults = defaults
        chatAnsicht = umgebung["LEITSTAND_CHAT"] == "1" || defaults.bool(forKey: AppEinstellungen.schluessel)
        leereOrdnerUnten = (defaults.object(forKey: AppEinstellungen.schluesselLeereOrdnerUnten) as? Bool) ?? true
        wartendeNachOben = defaults.bool(forKey: AppEinstellungen.schluesselWartendeNachOben)
        benachrichtigungen = (defaults.object(forKey: AppEinstellungen.schluesselBenachrichtigungen) as? Bool) ?? true
    }
}

// Zeilen der Gruppe „The Orchestrator“ im Einstellungsmenü. Neben dem Titel steht ein Fragezeichen, sein Tooltip erklärt die Wirkung.
public struct AppEinstellungenListe: View {
    @ObservedObject var a: AppEinstellungen
    public init(_ a: AppEinstellungen = .shared) { self.a = a }

    static let chatText = "Zeigt in der Kopfleiste zu jeder Session einen Umschalter Terminal | Chat. Im Chat läuft Claude als eigener Prozess ohne Terminal, du schreibst im Chat. Neue Sessions starten dann direkt im Chat. Aus: kein Umschalter, neue Sessions starten im Terminal."
    static let leereText = "Ordner ohne Session rutschen ans Ende der Liste, alphabetisch. Angepinnte Ordner bleiben oben."
    static let wartendeText = "Ordner und Sessions, in denen etwas auf deine Eingabe wartet, rutschen nach oben, sofern sie nicht angepinnt sind. Aus: Die Reihenfolge bleibt, wie du sie gelegt hast."
    static let meldungText = "macOS meldet sich, wenn eine Session auf dich wartet oder fertig ist."

    public var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            zeile("Chat-Ansicht", AppEinstellungenListe.chatText, a.chatAnsicht) { a.chatAnsicht = $0 }
            Rectangle().fill(Farbe.linie.opacity(0.6)).frame(height: 1)
            zeile("Leere Ordner unten", AppEinstellungenListe.leereText, a.leereOrdnerUnten) { a.leereOrdnerUnten = $0 }
            Rectangle().fill(Farbe.linie.opacity(0.6)).frame(height: 1)
            zeile("Wartende nach oben", AppEinstellungenListe.wartendeText, a.wartendeNachOben) { a.wartendeNachOben = $0 }
            Rectangle().fill(Farbe.linie.opacity(0.6)).frame(height: 1)
            zeile("Benachrichtigungen", AppEinstellungenListe.meldungText, a.benachrichtigungen) { a.benachrichtigungen = $0 }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    // Titel mit kleinem Fragezeichen. Beim Daraufzeigen steht die ganze Erklärung im Tooltip, sonst nichts unter der Zeile.
    func zeile(_ titel: String, _ text: String, _ wert: Bool, _ setzen: @escaping (Bool) -> Void) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 6) {
                Text(titel).font(.system(size: 13, weight: .semibold))
                Image(systemName: "questionmark.circle")
                    .font(.system(size: 12, weight: .medium))
                    .foregroundColor(Farbe.leise)
                    .contentShape(Rectangle())
                    .help(text)
            }
            HStack(spacing: 6) {
                knopf("an", wert) { setzen(true) }
                knopf("aus", !wert) { setzen(false) }
            }
        }
        .padding(.vertical, 12)
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    // Optik wie EinstellZeile.knopf: gesetzter Wert dunkel.
    func knopf(_ t: String, _ gesetzt: Bool, _ aktion: @escaping () -> Void) -> some View {
        Text(t)
            .font(.system(size: 12.5, weight: gesetzt ? .semibold : .medium))
            .foregroundColor(gesetzt ? .white : Farbe.text)
            .padding(.horizontal, 11).frame(height: 26)
            .background(gesetzt ? Farbe.text : Farbe.karte)
            .overlay(RoundedRectangle(cornerRadius: 7).stroke(gesetzt ? Farbe.text : Farbe.linie))
            .clipShape(RoundedRectangle(cornerRadius: 7))
            .contentShape(Rectangle())
            .onTapGesture(perform: aktion)
    }
}

// Umschalter „Terminal | Chat“ in der Kopfleiste. Sichtbar bei Einstellung an oder solange die Session im Chat läuft (E4).
public struct AnsichtUmschalter: View {
    @ObservedObject var s: Sitzung
    @ObservedObject var a: AppEinstellungen
    public init(_ s: Sitzung, _ a: AppEinstellungen = .shared) { self.s = s; self.a = a }

    public var body: some View {
        if a.chatAnsicht || s.ansicht == "chat" {
            HStack(spacing: 4) {
                chip("Terminal", s.ansicht != "chat") { s.aktion?("ansicht:terminal") }
                chip("Chat", s.ansicht == "chat") { s.aktion?("ansicht:chat") }
            }
        }
    }

    // Optik wie KopfLeiste.chip, ohne Pfeil. Aktive Ansicht dunkel.
    func chip(_ t: String, _ aktiv: Bool, _ aktion: @escaping () -> Void) -> some View {
        Text(t).font(.system(size: 13, weight: .semibold))
            .foregroundColor(aktiv ? .white : Farbe.text)
            .padding(.horizontal, 12).frame(height: 32)
            .background(aktiv ? Farbe.text : Farbe.karte)
            .overlay(RoundedRectangle(cornerRadius: 8).stroke(Farbe.linie.opacity(aktiv ? 0 : 1)))
            .clipShape(RoundedRectangle(cornerRadius: 8))
            .contentShape(Rectangle())
            .onTapGesture(perform: aktion)
    }
}
