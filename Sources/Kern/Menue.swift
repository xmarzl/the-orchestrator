import SwiftUI
import AppKit

// Eigenes Rechtsklick-Menü im Design der App (keine Mac-eigenen Menüs).
// Ein Punkt mit Unterliste zeigt rechts daneben eine scrollbare Liste mit höchstens 6 sichtbaren Zeilen.
// In der unteren Bildschirmhälfte geht das Menü über dem Mauszeiger auf und wächst nach oben.

public struct MenuePunkt: Identifiable {
    public let id: String
    public let titel: String
    public let symbol: String
    public let gefahr: Bool
    public let unter: [MenuePunkt]?
    public let aktion: (() -> Void)?
    // Stern rechts in der Zeile: nil = kein Stern. Favoriten stehen in ihrer Liste oben.
    public let favorit: Bool?
    public let favoritAendern: (() -> Void)?

    public init(_ titel: String, symbol: String = "", gefahr: Bool = false, unter: [MenuePunkt]? = nil,
                favorit: Bool? = nil, favoritAendern: (() -> Void)? = nil, aktion: (() -> Void)? = nil) {
        self.id = titel + symbol
        self.titel = titel
        self.symbol = symbol
        self.gefahr = gefahr
        self.unter = unter
        self.favorit = favorit
        self.favoritAendern = favoritAendern
        self.aktion = aktion
    }
}

final class MenueZustand: ObservableObject {
    @Published var hover: String? = nil
    @Published var offen: String? = nil
    @Published var sterne: [String: Bool] = [:]   // im offenen Menü umgeschaltete Sterne
}

struct MenueAnsicht: View {
    let punkte: [MenuePunkt]
    @ObservedObject var z: MenueZustand
    var nachOben = false
    static let zeile: CGFloat = 32
    static let breite: CGFloat = 230
    static let maxHaupt = 12

    var body: some View {
        HStack(alignment: nachOben ? .bottom : .top, spacing: 6) {
            if punkte.count > MenueAnsicht.maxHaupt {
                ScrollView(.vertical) { liste(punkte, haupt: true) }
                    .frame(width: MenueAnsicht.breite, height: MenueAnsicht.hoehe(MenueAnsicht.maxHaupt))
            } else {
                liste(punkte, haupt: true)
            }
            if let o = z.offen, let p = punkte.first(where: { $0.id == o }), let unter = p.unter {
                ScrollView(.vertical) { liste(unter, haupt: false) }
                    .frame(width: MenueAnsicht.breite, height: MenueAnsicht.hoehe(min(6, unter.count)))
                    .background(Farbe.karteHoch)
                    .overlay(RoundedRectangle(cornerRadius: 10).strokeBorder(Farbe.linie))
                    .clipShape(RoundedRectangle(cornerRadius: 10))
            }
            Spacer(minLength: 0)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: nachOben ? .bottomLeading : .topLeading)
        .foregroundColor(Farbe.text)
    }

    static func hoehe(_ n: Int) -> CGFloat { CGFloat(max(1, n)) * (zeile + 2) + 10 }

    static func stern(_ p: MenuePunkt, _ z: MenueZustand) -> Bool? { z.sterne[p.id] ?? p.favorit }

    // Favoriten zuerst, sonst bleibt die Reihenfolge.
    static func sortiert(_ l: [MenuePunkt], _ z: MenueZustand) -> [MenuePunkt] {
        l.filter { stern($0, z) == true } + l.filter { stern($0, z) != true }
    }

    func liste(_ l: [MenuePunkt], haupt: Bool) -> some View {
        VStack(spacing: 2) {
            ForEach(haupt ? l : MenueAnsicht.sortiert(l, z)) { p in
                HStack(spacing: 9) {
                    if !p.symbol.isEmpty {
                        Image(systemName: p.symbol).font(.system(size: 12, weight: .regular))
                            .foregroundColor(p.gefahr ? Farbe.warn : Farbe.leise).frame(width: 16)
                    }
                    Text(p.titel).font(.system(size: 13)).lineLimit(1)
                    Spacer(minLength: 8)
                    if p.unter != nil { Image(systemName: "chevron.right").font(.system(size: 9, weight: .medium)).foregroundColor(Farbe.dezent) }
                    if let st = MenueAnsicht.stern(p, z) {
                        Image(systemName: st ? "star.fill" : "star")
                            .font(.system(size: 11, weight: .regular))
                            .foregroundColor(st ? Farbe.balkenGelb : Farbe.dezent)
                            .frame(width: 24, height: 24)
                            .contentShape(Rectangle())
                            .onTapGesture {
                                z.sterne[p.id] = !st
                                p.favoritAendern?()
                            }
                    }
                }
                .foregroundColor(p.gefahr ? Farbe.warn : Farbe.text)
                .padding(.horizontal, 10).frame(height: MenueAnsicht.zeile)
                .background(z.hover == p.id || (haupt && z.offen == p.id) ? (p.gefahr ? Farbe.toenung(Farbe.warn) : Farbe.hover) : Color.clear)
                .clipShape(RoundedRectangle(cornerRadius: Radius.klein))
                .contentShape(Rectangle())
                .onHover { drin in
                    if drin {
                        z.hover = p.id
                        if haupt { oeffnen(p) }
                    } else if z.hover == p.id { z.hover = nil }
                }
                .onTapGesture {
                    if p.unter != nil { oeffnen(p) } else {
                        Auswahl.schliessen()
                        p.aktion?()
                    }
                }
            }
        }
        .padding(5)
        .frame(width: MenueAnsicht.breite)
        .background(haupt ? Farbe.karteHoch : Color.clear)
        .overlay(haupt ? RoundedRectangle(cornerRadius: 10).strokeBorder(Farbe.linie) : nil)
        .clipShape(RoundedRectangle(cornerRadius: 10))
    }

    // Unterliste öffnen: das Fenster wächst nach rechts, die Hauptliste bleibt stehen.
    func oeffnen(_ p: MenuePunkt) {
        guard z.offen != p.id || p.unter == nil else { return }
        z.offen = p.unter == nil ? nil : p.id
        let n = p.unter.map { min(6, $0.count) } ?? 0
        Auswahl.groesse(
            breite: p.unter == nil ? MenueAnsicht.breite : 2 * MenueAnsicht.breite + 6,
            hoehe: max(MenueAnsicht.hauptHoehe(punkte.count), p.unter == nil ? 0 : MenueAnsicht.hoehe(n)))
    }

    static func hauptHoehe(_ n: Int) -> CGFloat { hoehe(min(n, maxHaupt)) }
}

public enum Menue {
    // Reihenfolge einer Unterliste mit Sternen, wie das Menü sie zeigt (für den Selbsttest).
    public static func reihenfolge(_ l: [MenuePunkt], sterne: [String: Bool] = [:]) -> [String] {
        let z = MenueZustand()
        z.sterne = sterne
        return MenueAnsicht.sortiert(l, z).map(\.titel)
    }

    public static func zeigen(_ punkte: [MenuePunkt]) {
        Auswahl.panelZeigen(
            AnyView(MenueAnsicht(punkte: punkte, z: MenueZustand(), nachOben: Auswahl.zeigerUnten())),
            breite: MenueAnsicht.breite, hoehe: MenueAnsicht.hauptHoehe(punkte.count), amZeiger: true)
    }

    // Nur für die Bildprüfung.
    public static func vorschau(_ punkte: [MenuePunkt], offen: String?, nachOben: Bool = false) -> AnyView {
        vorschau(punkte, offen: offen, nachOben: nachOben, sterne: [:])
    }

    public static func vorschau(_ punkte: [MenuePunkt], offen: String?, nachOben: Bool, sterne: [String: Bool]) -> AnyView {
        let z = MenueZustand()
        z.offen = offen
        z.sterne = sterne
        return AnyView(MenueAnsicht(punkte: punkte, z: z, nachOben: nachOben))
    }
}

// Rechtsklick (oder Ctrl+Klick) auf eine SwiftUI-Fläche abfangen, ohne Linksklick und Ziehen zu stören.
struct RechtsKlick: NSViewRepresentable {
    let aktion: () -> Void

    final class Flaeche: NSView {
        var aktion: (() -> Void)?
        override func hitTest(_ p: NSPoint) -> NSView? {
            guard let e = NSApp.currentEvent else { return nil }
            let rechts = e.type == .rightMouseDown || (e.type == .leftMouseDown && e.modifierFlags.contains(.control))
            return rechts ? super.hitTest(p) : nil
        }
        override func rightMouseDown(with e: NSEvent) { aktion?() }
        override func mouseDown(with e: NSEvent) { aktion?() }
    }

    func makeNSView(context: Context) -> Flaeche {
        let v = Flaeche()
        v.aktion = aktion
        return v
    }

    func updateNSView(_ v: Flaeche, context: Context) { v.aktion = aktion }
}

public extension View {
    func rechtsKlick(_ aktion: @escaping () -> Void) -> some View { overlay(RechtsKlick(aktion: aktion)) }
}

// Textfeld, das beim Erscheinen sofort den Cursor hat (Umbenennen, neue Session benennen).
// Enter = fertig, Esc = abbrechen. Optional ist der ganze Text markiert, sonst steht der Cursor am Ende.
struct FokusFeld: NSViewRepresentable {
    let text: String
    let platzhalter: String
    var allesMarkieren = false
    let aendern: (String) -> Void
    let fertig: () -> Void
    let abbrechen: () -> Void
    // Optional: Feld verliert den Fokus oder ein Klick landet außerhalb des Feldes (Neue Session: Entwurf verwerfen).
    var verloren: (() -> Void)? = nil

    final class Feld: NSTextField {
        var allesMarkieren = false
        var gefokusst = false
        var verloren: (() -> Void)?
        private var klickMonitor: Any?
        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            if let m = klickMonitor { NSEvent.removeMonitor(m); klickMonitor = nil }
            if window != nil, verloren != nil {
                klickMonitor = NSEvent.addLocalMonitorForEvents(matching: .leftMouseDown) { [weak self] e in
                    if let self, let w = self.window, e.window === w, !self.bounds.contains(self.convert(e.locationInWindow, from: nil)) { self.verloren?() }
                    return e
                }
            }
            guard window != nil, !gefokusst else { return }
            gefokusst = true
            DispatchQueue.main.async { [weak self] in
                guard let self, let w = self.window else { return }
                w.makeFirstResponder(self)
                let n = (self.stringValue as NSString).length
                self.currentEditor()?.selectedRange = self.allesMarkieren ? NSRange(location: 0, length: n) : NSRange(location: n, length: 0)
            }
        }
    }

    func makeCoordinator() -> Koordinator { Koordinator() }

    func makeNSView(context: Context) -> Feld {
        let t = Feld(frame: .zero)
        t.allesMarkieren = allesMarkieren
        t.verloren = verloren
        t.font = .systemFont(ofSize: 13, weight: .medium)
        t.textColor = Design.ns(Design.t.text)
        t.isBordered = false
        t.isBezeled = false
        t.drawsBackground = false
        t.focusRingType = .none
        t.cell?.usesSingleLineMode = true
        t.cell?.isScrollable = true
        t.stringValue = text
        t.delegate = context.coordinator
        return t
    }

    func updateNSView(_ t: Feld, context: Context) {
        context.coordinator.aendern = aendern
        context.coordinator.fertig = fertig
        context.coordinator.abbrechen = abbrechen
        context.coordinator.verloren = verloren
        t.verloren = verloren
        t.placeholderString = platzhalter
        if t.currentEditor() == nil, t.stringValue != text { t.stringValue = text }
    }

    @MainActor
    final class Koordinator: NSObject, NSTextFieldDelegate {
        var aendern: (String) -> Void = { _ in }
        var fertig: () -> Void = {}
        var abbrechen: () -> Void = {}
        var verloren: (() -> Void)?
        func controlTextDidChange(_ n: Notification) {
            if let t = n.object as? NSTextField { aendern(t.stringValue) }
        }
        // Enter und Esc behandelt doCommandBy selbst. Hier kommt nur der Fokusverlust an (Tab, Klick auf ein anderes Feld).
        func controlTextDidEndEditing(_ n: Notification) { verloren?() }
        func control(_ c: NSControl, textView: NSTextView, doCommandBy sel: Selector) -> Bool {
            if sel == #selector(NSResponder.insertNewline(_:)) { fertig(); return true }
            if sel == #selector(NSResponder.cancelOperation(_:)) { abbrechen(); return true }
            return false
        }
    }
}
