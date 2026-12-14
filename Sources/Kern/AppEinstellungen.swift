import SwiftUI

// Einstellungen der App selbst (nicht von Claude Code). Wert in UserDefaults, jede Änderung speichert sofort.
// Chat-Ansicht: Standard aus. LEITSTAND_CHAT=1 schaltet sie für diesen Lauf an, ohne zu speichern.
public final class AppEinstellungen: ObservableObject {
    public static let shared = AppEinstellungen()
    public static let gruppe = "The Orchestrator"
    static let schluessel = "chatAnsicht"

    let defaults: UserDefaults
    @Published public var chatAnsicht: Bool {
        didSet { defaults.set(chatAnsicht, forKey: AppEinstellungen.schluessel) }
    }

    public init(defaults: UserDefaults = .standard, umgebung: [String: String] = ProcessInfo.processInfo.environment) {
        self.defaults = defaults
        chatAnsicht = umgebung["LEITSTAND_CHAT"] == "1" || defaults.bool(forKey: AppEinstellungen.schluessel)
    }
}

// Zeilen der Gruppe „The Orchestrator“ im Einstellungsmenü.
public struct AppEinstellungenListe: View {
    @ObservedObject var a: AppEinstellungen
    public init(_ a: AppEinstellungen = .shared) { self.a = a }

    public var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("Chat-Ansicht").font(.system(size: 13, weight: .semibold))
            HStack(spacing: 6) {
                knopf("an", a.chatAnsicht) { a.chatAnsicht = true }
                knopf("aus", !a.chatAnsicht) { a.chatAnsicht = false }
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
