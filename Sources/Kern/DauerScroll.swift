import SwiftUI
import AppKit

// Senkrechte Liste mit fest stehendem Scrollbalken. Der ScrollView von SwiftUI folgt der macOS-Einstellung und blendet
// den Balken am Trackpad aus: dann ist nicht zu sehen, dass unten noch etwas kommt.
struct DauerScroll<Inhalt: View>: NSViewRepresentable {
    let inhalt: Inhalt
    init(@ViewBuilder _ inhalt: () -> Inhalt) { self.inhalt = inhalt() }

    // Von oben nach unten: eine kurze Liste steht sonst am unteren Rand.
    final class Ausschnitt: NSClipView { override var isFlipped: Bool { true } }

    // macOS setzt den Stil beim Wechsel zwischen Maus und Trackpad zurück: hier bleibt er fest.
    final class Flaeche: NSScrollView {
        override var scrollerStyle: NSScroller.Style {
            get { .legacy }
            set { super.scrollerStyle = .legacy }
        }
    }

    func makeNSView(context: Context) -> NSScrollView {
        let s = Flaeche()
        s.contentView = Ausschnitt()
        s.drawsBackground = false
        s.scrollerStyle = .legacy
        s.hasVerticalScroller = true
        s.autohidesScrollers = false
        let h = NSHostingView(rootView: inhalt)
        h.translatesAutoresizingMaskIntoConstraints = false
        s.documentView = h
        NSLayoutConstraint.activate([
            h.topAnchor.constraint(equalTo: s.contentView.topAnchor),
            h.leadingAnchor.constraint(equalTo: s.contentView.leadingAnchor),
            h.widthAnchor.constraint(equalTo: s.contentView.widthAnchor),
        ])
        return s
    }

    func updateNSView(_ s: NSScrollView, context: Context) {
        (s.documentView as? NSHostingView<Inhalt>)?.rootView = inhalt
    }
}
