import SwiftUI
import AppKit

// Fragezeichen neben einem Titel im Einstellungsmenü. Beim Daraufzeigen erscheint die Erklärung sofort als eigenes Popup
// im Aussehen der App. Der Tooltip von macOS (.help) hat eigene Farben und passt nicht dazu.
struct FrageZeichen: View {
    let text: String
    init(_ text: String) { self.text = text }

    var body: some View {
        Image(systemName: "questionmark.circle")
            .font(.system(size: 12, weight: .regular))
            .foregroundColor(Farbe.dezent)
            .overlay(HinweisAnker(text: text).padding(-4))   // Zeigefläche etwas größer als das Zeichen
            .accessibilityLabel(text)
    }
}

// Inhalt des Popups: schwebende Fläche wie die Dropdowns, feste Breite, Höhe nach dem Text.
struct HinweisAnsicht: View {
    let text: String
    static let breite: CGFloat = 320

    var body: some View {
        Text(text)
            .font(Schrift.klein)
            .lineSpacing(2)
            .foregroundColor(Farbe.text)
            .fixedSize(horizontal: false, vertical: true)
            .frame(width: HinweisAnsicht.breite - 24, alignment: .leading)
            .padding(.horizontal, 12).padding(.vertical, 10)
            .background(Farbe.karteHoch)
            .overlay(RoundedRectangle(cornerRadius: 10).strokeBorder(Farbe.linieStark))
            .clipShape(RoundedRectangle(cornerRadius: 10))
    }
}

public enum Hinweis {
    static var panel: NSPanel?
    static var waechter: Any?
    static var beobachter: NSObjectProtocol?

    // Randloses Fenster unter dem Anker, in der Erscheinung des Ankers. Nimmt keine Mausereignisse an.
    // Scrollen, Klick, Taste oder Wechsel in eine andere App schließen es.
    static func zeigen(_ text: String, an anker: NSView) {
        schliessen()
        guard let w = anker.window else { return }
        let h = NSHostingView(rootView: HinweisAnsicht(text: text))
        h.appearance = anker.effectiveAppearance
        let g = h.fittingSize
        let a = w.convertToScreen(anker.convert(anker.bounds, to: nil))
        let p = NSPanel(contentRect: NSRect(origin: .zero, size: g), styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        p.isOpaque = false
        p.backgroundColor = .clear
        p.hasShadow = true
        p.level = .popUpMenu
        p.ignoresMouseEvents = true
        p.appearance = anker.effectiveAppearance
        p.contentView = h
        p.setFrame(ort(anker: a, groesse: g, in: w.screen?.visibleFrame ?? .infinite), display: false)
        p.orderFront(nil)
        panel = p
        waechter = NSEvent.addLocalMonitorForEvents(matching: [.scrollWheel, .leftMouseDown, .rightMouseDown, .keyDown]) { e in
            schliessen()
            return e
        }
        beobachter = NotificationCenter.default.addObserver(
            forName: NSApplication.didResignActiveNotification, object: nil, queue: .main) { _ in schliessen() }
    }

    static func schliessen() {
        if let w = waechter { NSEvent.removeMonitor(w) }
        if let b = beobachter { NotificationCenter.default.removeObserver(b) }
        waechter = nil
        beobachter = nil
        panel?.orderOut(nil)
        panel = nil
    }

    // Unter dem Anker, linksbündig mit dem Zeichen. Ohne Platz darunter: darüber. Immer ganz auf dem Bildschirm.
    public static func ort(anker a: NSRect, groesse g: NSSize, in s: NSRect) -> NSRect {
        let unten = a.minY - 4 - g.height
        return Auswahl.einpassen(NSRect(x: a.minX - 8, y: unten >= s.minY ? unten : a.maxY + 4, width: g.width, height: g.height), in: s)
    }

    // Das offene Popup, nur für den Selbsttest.
    public static var offen: NSPanel? { panel }
}

// Unsichtbare Fläche über dem Fragezeichen: meldet den Mauszeiger und kennt ihren Ort auf dem Bildschirm.
struct HinweisAnker: NSViewRepresentable {
    let text: String

    final class Flaeche: NSView {
        var text = ""
        private var drin = false

        override func hitTest(_ p: NSPoint) -> NSView? { nil }   // Klicks und Scrollen gehen durch

        override func updateTrackingAreas() {
            super.updateTrackingAreas()
            trackingAreas.forEach(removeTrackingArea)
            addTrackingArea(NSTrackingArea(rect: .zero, options: [.mouseEnteredAndExited, .activeInActiveApp, .inVisibleRect], owner: self))
        }

        override func mouseEntered(with e: NSEvent) {
            drin = true
            Hinweis.zeigen(text, an: self)
        }

        override func mouseExited(with e: NSEvent) { ende() }

        // Menü geschlossen oder Gruppe gewechselt, während das Popup offen ist.
        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            if window == nil { ende() }
        }

        func ende() {
            guard drin else { return }
            drin = false
            Hinweis.schliessen()
        }
    }

    func makeNSView(context: Context) -> Flaeche { Flaeche() }

    func updateNSView(_ v: Flaeche, context: Context) { v.text = text }

    static func dismantleNSView(_ v: Flaeche, coordinator: ()) { v.ende() }
}
