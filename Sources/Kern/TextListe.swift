import AppKit
import SwiftUI

// Durchgehende Textfläche für die Reiter Chat, Log und Befehle: ein nicht editierbares NSTextView (TextKit 1) in einem NSScrollView.
// Markieren geht frei über Zeilen, Absätze und Einträge hinweg, Cmd+C kopiert Klartext, Cmd+A markiert alles.
// Inhalt: je Eintrag ein Stück (ListenStueck) mit fester ID. Bei Änderungen baut die Fläche nur die Stücke zwischen
// gleichem Anfang und gleichem Ende neu. Karten, Blasen und Codeblöcke sind Textblöcke (Kasten), Symbole Anhänge oder Dekos.

extension NSAttributedString.Key {
    static let listenAktion = NSAttributedString.Key("orchestrator.aktion")   // String: Klick löst die Aktion aus
    static let listenErsatz = NSAttributedString.Key("orchestrator.ersatz")   // Ersatz: so wird der Lauf kopiert
    static let listenPille = NSAttributedString.Key("orchestrator.pille")     // Pille: runder Hintergrund hinter dem Lauf
}

// Klartext beim Kopieren statt des Angezeigten (Symbole: nichts, Tab nach Aufzählungszeichen: Leerzeichen).
// Eigene Instanz je Stelle: gleiche Werte nebeneinander verschmelzen nicht zu einem Lauf.
final class Ersatz: NSObject {
    let text: String
    init(_ t: String) { text = t }
}

final class Pille: NSObject {
    let farbe: NSColor
    let dx: CGFloat
    let dy: CGFloat
    let radius: CGFloat
    init(_ farbe: NSColor, dx: CGFloat, dy: CGFloat, radius: CGFloat) {
        self.farbe = farbe
        self.dx = dx
        self.dy = dy
        self.radius = radius
    }
}

// Ein Eintrag der Liste. `stand` ändert sich mit allem, was die Darstellung ändert (aufgeklappt, Ergebnis, kopiert).
public struct ListenStueck {
    public let id: String
    public let stand: Int
    let bauen: () -> NSAttributedString

    init(id: String, stand: Int, bauen: @escaping () -> NSAttributedString) {
        self.id = id
        self.stand = stand
        self.bauen = bauen
    }
}

// Zeichnung im Rand eines Kastens: Uhrzeit, Status, Pfeil. Nicht markierbar, nicht kopiert.
struct Deko {
    enum Seite { case links, rechts }
    var seite: Seite
    var x: CGFloat           // Abstand vom linken bzw. rechten Rand des Kastens
    var y: CGFloat           // Abstand von oben
    var groesse: NSSize
    var bild: NSImage? = nil
    var text: NSAttributedString? = nil
    var aktion: String? = nil
}

// Textblock mit eigener Zeichnung: Fläche mit runden Ecken, Rand, Strich links, Linie, Dekos.
// `natuerlich`: Blase, so breit wie ihr Text (höchstens die verfügbare Breite), rechtsbündig.
final class Kasten: NSTextBlock {
    var fuellung: NSColor?
    var rand: NSColor?
    var radius: CGFloat = 0
    var streifen: NSColor?
    var streifenBreite: CGFloat = 3
    var streifenRadius: CGFloat = 0
    var waagerecht: NSColor?
    var natuerlich: CGFloat?
    var dekos: [Deko] = []

    // innen = Abstand des Texts zum Rand, aussen = Abstand zum Nachbarn. (links, rechts, oben, unten)
    init(innen: (CGFloat, CGFloat, CGFloat, CGFloat) = (0, 0, 0, 0), aussen: (CGFloat, CGFloat, CGFloat, CGFloat) = (0, 0, 0, 0)) {
        super.init()
        setContentWidth(100, type: .percentageValueType)   // ohne Breite fallen folgende Absätze aus dem Block
        setzen(.padding, innen)
        setzen(.margin, aussen)
    }

    required init?(coder: NSCoder) { fatalError() }

    func setzen(_ ebene: NSTextBlock.Layer, _ w: (CGFloat, CGFloat, CGFloat, CGFloat)) {
        setWidth(w.0, type: .absoluteValueType, for: ebene, edge: .minX)
        setWidth(w.1, type: .absoluteValueType, for: ebene, edge: .maxX)
        setWidth(w.2, type: .absoluteValueType, for: ebene, edge: .minY)
        setWidth(w.3, type: .absoluteValueType, for: ebene, edge: .maxY)
    }

    func untenAussen(_ w: CGFloat) { setWidth(w, type: .absoluteValueType, for: .margin, edge: .maxY) }

    // Gleich ist nur derselbe Kasten: zwei gleich aussehende Karten nebeneinander bleiben zwei Karten.
    override func isEqual(_ object: Any?) -> Bool { (object as AnyObject?) === self }
    override var hash: Int { ObjectIdentifier(self).hashValue }

    override func rectForLayout(at p: NSPoint, in rect: NSRect, textContainer: NSTextContainer, characterRange: NSRange) -> NSRect {
        var r = super.rectForLayout(at: p, in: rect, textContainer: textContainer, characterRange: characterRange)
        if let n = natuerlich, n < r.width {
            r.origin.x = r.maxX - n
            r.size.width = n
        }
        return r
    }

    // Sichtbarer Rahmen: der gezeichnete Bereich ohne Außenabstand.
    func rahmen(_ f: NSRect) -> NSRect {
        let l = width(for: .margin, edge: .minX), r = width(for: .margin, edge: .maxX)
        let o = width(for: .margin, edge: .minY), u = width(for: .margin, edge: .maxY)
        return NSRect(x: f.minX + l, y: f.minY + o, width: max(0, f.width - l - r), height: max(0, f.height - o - u))
    }

    func dekoRahmen(_ d: Deko, in r: NSRect) -> NSRect {
        let x = d.seite == .links ? r.minX + d.x : r.maxX - d.x - d.groesse.width
        return NSRect(x: x, y: r.minY + d.y, width: d.groesse.width, height: d.groesse.height)
    }

    override func drawBackground(withFrame f: NSRect, in v: NSView?, characterRange: NSRange, layoutManager: NSLayoutManager) {
        let r = rahmen(f)
        if let c = fuellung {
            c.setFill()
            NSBezierPath(roundedRect: r, xRadius: radius, yRadius: radius).fill()
        }
        if let c = streifen {
            c.setFill()
            NSBezierPath(roundedRect: NSRect(x: r.minX, y: r.minY, width: streifenBreite, height: r.height), xRadius: streifenRadius, yRadius: streifenRadius).fill()
        }
        if let c = waagerecht {
            c.setFill()
            NSRect(x: r.minX, y: floor(r.midY), width: r.width, height: 1).fill()
        }
        if let c = rand {
            c.setStroke()
            let p = NSBezierPath(roundedRect: r.insetBy(dx: 0.5, dy: 0.5), xRadius: radius, yRadius: radius)
            p.lineWidth = 1
            p.stroke()
        }
        for d in dekos {
            let q = dekoRahmen(d, in: r)
            if let b = d.bild { b.draw(in: q, from: .zero, operation: .sourceOver, fraction: 1, respectFlipped: true, hints: nil) }
            if let t = d.text { t.draw(with: q, options: [.usesLineFragmentOrigin]) }
        }
    }
}

// Tabelle mit runder Fläche.
final class RundTabelle: NSTextTable {
    var fuellung: NSColor?
    var radius: CGFloat = 6

    override func isEqual(_ object: Any?) -> Bool { (object as AnyObject?) === self }
    override var hash: Int { ObjectIdentifier(self).hashValue }

    override func drawBackground(withFrame f: NSRect, in v: NSView?, characterRange: NSRange, layoutManager: NSLayoutManager) {
        let l = width(for: .margin, edge: .minX), r = width(for: .margin, edge: .maxX)
        let o = width(for: .margin, edge: .minY), u = width(for: .margin, edge: .maxY)
        let q = NSRect(x: f.minX + l, y: f.minY + o, width: max(0, f.width - l - r), height: max(0, f.height - o - u))
        fuellung?.setFill()
        NSBezierPath(roundedRect: q, xRadius: radius, yRadius: radius).fill()
    }
}

// Zeichnet Pillen (Inline-Code, Werkzeugname) und erweitert den Hintergrund um je einen Absatz davor und danach:
// so erscheinen Karten auch dann ganz, wenn nur ihr Rand neu gezeichnet wird.
final class ListenLayout: NSLayoutManager {
    override func drawBackground(forGlyphRange r: NSRange, at origin: NSPoint) {
        super.drawBackground(forGlyphRange: erweitert(r), at: origin)
    }

    override func drawGlyphs(forGlyphRange r: NSRange, at origin: NSPoint) {
        pillen(r, origin)
        super.drawGlyphs(forGlyphRange: r, at: origin)
    }

    func erweitert(_ r: NSRange) -> NSRange {
        guard let ts = textStorage, ts.length > 0 else { return r }
        let s = ts.string as NSString
        let z = characterRange(forGlyphRange: r, actualGlyphRange: nil)
        let a = s.paragraphRange(for: NSRange(location: max(0, min(s.length - 1, z.location) - 1), length: 0))
        let e = s.paragraphRange(for: NSRange(location: min(s.length - 1, NSMaxRange(z) + 1), length: 0))
        return glyphRange(forCharacterRange: NSUnionRange(NSUnionRange(a, e), z), actualCharacterRange: nil)
    }

    // Markierte Teile bekommen keine Pille: die Markierung bleibt sichtbar.
    func pillen(_ r: NSRange, _ origin: NSPoint) {
        guard let ts = textStorage, let tc = textContainers.first, ts.length > 0 else { return }
        let z = characterRange(forGlyphRange: r, actualGlyphRange: nil)
        let auswahl = (firstTextView?.selectedRanges ?? []).map(\.rangeValue).filter { $0.length > 0 }
        ts.enumerateAttribute(.listenPille, in: z) { wert, lauf, _ in
            guard let p = wert as? Pille else { return }
            for teil in ListenLayout.ohne(lauf, auswahl) {
                let gr = glyphRange(forCharacterRange: teil, actualCharacterRange: nil)
                enumerateEnclosingRects(forGlyphRange: gr, withinSelectedGlyphRange: NSRange(location: NSNotFound, length: 0), in: tc) { rect, _ in
                    let q = rect.offsetBy(dx: origin.x, dy: origin.y).insetBy(dx: -p.dx, dy: -p.dy)
                    p.farbe.setFill()
                    NSBezierPath(roundedRect: q, xRadius: p.radius, yRadius: p.radius).fill()
                }
            }
        }
    }

    static func ohne(_ r: NSRange, _ weg: [NSRange]) -> [NSRange] {
        var teile = [r]
        for w in weg {
            teile = teile.flatMap { t -> [NSRange] in
                guard let i = t.intersection(w) else { return [t] }
                var aus: [NSRange] = []
                if i.location > t.location { aus.append(NSRange(location: t.location, length: i.location - t.location)) }
                if NSMaxRange(i) < NSMaxRange(t) { aus.append(NSRange(location: NSMaxRange(i), length: NSMaxRange(t) - NSMaxRange(i))) }
                return aus
            }
        }
        return teile
    }
}

// MARK: - Textansicht

public final class ListenText: NSTextView {
    weak var flaeche: ListenFlaeche?
    var ziehtGerade = false
    var verfolgung: NSTrackingArea?

    // Kein Kontextmenü des Systems.
    public override func menu(for event: NSEvent) -> NSMenu? { nil }

    // Kein Scrollen im Hintergrund (Responsive Scrolling): sonst verfolgt das NSScrollView die Geste in einer eigenen Schleife,
    // die Ereignisse laufen nicht mehr über NSApp.sendEvent und der Wisch-Wächter im Fenster sieht nur den Anfang.
    // Wischen zur Seite ging über Chat, Log und Befehle deshalb nicht.
    public override class var isCompatibleWithResponsiveScrolling: Bool { false }

    // Alles markieren: vorher alle Einträge bauen, auch die oberhalb des Fensters.
    public override func selectAll(_ sender: Any?) {
        flaeche?.allesZeigen()
        super.selectAll(sender)
    }

    // Kein Ziel für Drag & Drop: Bilder und Dateien, die auf die Liste gezogen werden, gehen weiter ans Fenster (ins Eingabefeld).
    public override func updateDragTypeRegistration() { unregisterDraggedTypes() }

    // Kopieren nur als Klartext: Symbole fallen weg, Tabellenzellen mit Tab getrennt.
    public override var writablePasteboardTypes: [NSPasteboard.PasteboardType] { [.string] }

    public override func writeSelection(to pb: NSPasteboard, type: NSPasteboard.PasteboardType) -> Bool {
        guard type == .string else { return false }
        return pb.setString(markierterText, forType: .string)
    }

    public override func writeSelection(to pb: NSPasteboard, types: [NSPasteboard.PasteboardType]) -> Bool {
        guard types.contains(.string) else { return false }
        pb.declareTypes([.string], owner: nil)
        return pb.setString(markierterText, forType: .string)
    }

    public var markierterText: String {
        guard let ts = textStorage else { return "" }
        return selectedRanges.map(\.rangeValue).filter { $0.length > 0 && NSMaxRange($0) <= ts.length }
            .map { ListenText.klartext(ts.attributedSubstring(from: $0)) }
            .filter { !$0.isEmpty }
            .joined(separator: "\n")
    }

    static func klartext(_ s: NSAttributedString) -> String {
        var aus = ""
        let ns = s.string as NSString
        s.enumerateAttribute(.listenErsatz, in: NSRange(location: 0, length: s.length)) { w, r, _ in
            if let e = w as? Ersatz { aus += e.text } else { aus += ns.substring(with: r) }
        }
        aus = aus.replacingOccurrences(of: "\u{FFFC}", with: "")
        let zeilen = aus.components(separatedBy: "\n").map { z -> String in
            var t = Substring(z)
            while let l = t.last, l == " " || l == "\t" { t = t.dropLast() }
            return String(t)
        }
        aus = zeilen.joined(separator: "\n").replacingOccurrences(of: "\n{3,}", with: "\n\n", options: .regularExpression)
        return aus.trimmingCharacters(in: .newlines)
    }

    // Klick auf ein Symbol oder eine Deko mit Aktion: Aktion beim Loslassen an derselben Stelle.
    // Klick auf Text mit Aktion (eingeklappte Zeile): Markieren wie sonst, ohne Ziehen dann die Aktion.
    public override func mouseDown(with e: NSEvent) {
        let p = convert(e.locationInWindow, from: nil)
        if e.clickCount == 1, e.modifierFlags.intersection([.shift, .command, .option]).isEmpty, let a = aktion(bei: p) {
            if a.hart {
                while let n = window?.nextEvent(matching: [.leftMouseUp, .leftMouseDragged]) {
                    guard n.type == .leftMouseUp else { continue }
                    if aktion(bei: convert(n.locationInWindow, from: nil))?.name == a.name { flaeche?.ausloesen(a.name) }
                    break
                }
                return
            }
            ziehen(e)
            if selectedRange().length == 0, let ende = NSApp.currentEvent, ende.type == .leftMouseUp,
               aktion(bei: convert(ende.locationInWindow, from: nil))?.name == a.name {
                flaeche?.ausloesen(a.name)
            }
            return
        }
        ziehen(e)
    }

    // Während des Ziehens bleibt der Text stehen. Änderungen kommen danach.
    func ziehen(_ e: NSEvent) {
        ziehtGerade = true
        super.mouseDown(with: e)
        ziehtGerade = false
        flaeche?.nachZiehen()
    }

    public override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let v = verfolgung { removeTrackingArea(v) }
        let v = NSTrackingArea(rect: .zero, options: [.mouseMoved, .activeInKeyWindow, .inVisibleRect], owner: self, userInfo: nil)
        addTrackingArea(v)
        verfolgung = v
    }

    public override func mouseMoved(with e: NSEvent) {
        super.mouseMoved(with: e)
        if aktion(bei: convert(e.locationInWindow, from: nil)) != nil { NSCursor.pointingHand.set() }
    }

    // Aktion an einem Punkt: Lauf mit Aktion unter dem Zeiger oder Deko eines Kastens.
    // hart = Symbol oder Deko (kein Markieren), weich = Text mit Aktion.
    func aktion(bei p: NSPoint) -> (name: String, hart: Bool)? {
        guard let lm = layoutManager, let tc = textContainer, let ts = textStorage, ts.length > 0 else { return nil }
        let q = NSPoint(x: p.x - textContainerOrigin.x, y: p.y - textContainerOrigin.y)
        let g = lm.glyphIndex(for: q, in: tc)
        let z = lm.characterIndexForGlyph(at: g)
        guard z < ts.length else { return nil }
        if let a = ts.attribute(.listenAktion, at: z, effectiveRange: nil) as? String {
            let r = lm.boundingRect(forGlyphRange: NSRange(location: g, length: 1), in: tc)
            let zeile = lm.lineFragmentRect(forGlyphAt: g, effectiveRange: nil)
            let feld = NSRect(x: r.minX - 3, y: zeile.minY, width: r.width + 6, height: zeile.height)
            if feld.contains(q) { return (a, (ts.string as NSString).character(at: z) == 0xFFFC) }
        }
        if let st = ts.attribute(.paragraphStyle, at: z, effectiveRange: nil) as? NSParagraphStyle {
            for b in st.textBlocks.reversed() {
                guard let k = b as? Kasten, k.dekos.contains(where: { $0.aktion != nil }) else { continue }
                let cr = ts.range(of: k, at: z)
                let gr = lm.glyphRange(forCharacterRange: cr, actualCharacterRange: nil)
                let r = k.rahmen(lm.boundsRect(for: k, glyphRange: gr))
                for d in k.dekos {
                    if let a = d.aktion, k.dekoRahmen(d, in: r).insetBy(dx: -4, dy: -4).contains(q) { return (a, true) }
                }
            }
        }
        return nil
    }
}

// MARK: - Fläche mit Scrollverhalten

// Öffnen und neue Einträge: unten. Wer hochscrollt, bleibt stehen, auch wenn oben Einträge dazukommen.
public final class ListenFlaeche: NSScrollView {
    public let text: ListenText
    let speicher = NSTextStorage()
    let layout = ListenLayout()
    let behaelter: NSTextContainer

    struct Eintrag {
        let id: String
        let stand: Int
        let laenge: Int
    }
    var eintraege: [Eintrag] = []
    var anfaenge: [Int] = []
    public private(set) var unten = true
    var eigenes = 0                      // > 0: Scrollen und Größe ändern sich durch die Fläche selbst
    var groesseBekannt = false
    var wartend: [ListenStueck]? = nil
    var obenGemeldet = false
    var endePlanen = false
    var aktion: ((String) -> Void)?
    var obenErreicht: (() -> Void)?

    public init(hintergrund: NSColor) {
        speicher.addLayoutManager(layout)
        behaelter = NSTextContainer(size: NSSize(width: 600, height: CGFloat.greatestFiniteMagnitude))
        behaelter.widthTracksTextView = true
        behaelter.lineFragmentPadding = 0
        layout.addTextContainer(behaelter)
        text = ListenText(frame: NSRect(x: 0, y: 0, width: 600, height: 400), textContainer: behaelter)
        super.init(frame: NSRect(x: 0, y: 0, width: 600, height: 400))
        text.flaeche = self
        text.isEditable = false
        text.isSelectable = true
        text.importsGraphics = false
        text.allowsUndo = false
        text.usesFontPanel = false
        text.isAutomaticLinkDetectionEnabled = false
        text.displaysLinkToolTips = false
        text.drawsBackground = true
        text.backgroundColor = hintergrund
        text.textContainerInset = NSSize(width: 16, height: 12)
        text.isVerticallyResizable = true
        text.isHorizontallyResizable = false
        text.autoresizingMask = [.width]
        text.minSize = NSSize(width: 0, height: 0)
        text.maxSize = NSSize(width: CGFloat.greatestFiniteMagnitude, height: CGFloat.greatestFiniteMagnitude)
        text.typingAttributes = [.font: NSFont.systemFont(ofSize: 1)]   // die leere Zeile nach dem letzten Eintrag bleibt flach
        text.linkTextAttributes = [:]
        text.updateDragTypeRegistration()
        documentView = text
        hasVerticalScroller = true
        hasHorizontalScroller = false
        autohidesScrollers = true
        borderType = .noBorder
        drawsBackground = true
        backgroundColor = hintergrund
        contentView.postsBoundsChangedNotifications = true
        text.postsFrameChangedNotifications = true
        NotificationCenter.default.addObserver(self, selector: #selector(gescrollt), name: NSView.boundsDidChangeNotification, object: contentView)
        NotificationCenter.default.addObserver(self, selector: #selector(textGroesse), name: NSView.frameDidChangeNotification, object: text)
    }

    required init?(coder: NSCoder) { fatalError() }

    deinit { NotificationCenter.default.removeObserver(self) }

    var bereit: Bool { groesseBekannt && contentView.bounds.width > 50 }

    func ausloesen(_ a: String) { aktion?(a) }

    // MARK: Inhalt

    // Große Verläufe: gebaut werden nur die letzten Einträge (ein Fenster). Weiter oben kommen beim Hochscrollen je ein Fenster
    // dazu, Cmd+A zeigt vorher alles. So bleibt das Öffnen schnell, auch bei tausenden Einträgen.
    public static var fenster = 150
    var alle: [ListenStueck] = []
    public private(set) var ab = 0           // erster gezeigter Eintrag in `alle`
    var mehrGeplant = false

    public func setzen(_ neu: [ListenStueck]) {
        if text.ziehtGerade {
            wartend = neu
            return
        }
        ab = neuerAnfang(neu)
        alle = neu
        zeigen(Array(neu[ab...]))
    }

    // Der erste gezeigte Eintrag bleibt der erste. War alles zu sehen, kommen oben neue (ältere) Einträge mit dazu, höchstens ein Fenster.
    func neuerAnfang(_ neu: [ListenStueck]) -> Int {
        guard !eintraege.isEmpty else { return max(0, neu.count - ListenFlaeche.fenster) }
        for j in 0..<min(3, eintraege.count) {
            let id = eintraege[j].id
            guard let k = neu.firstIndex(where: { $0.id == id }) else { continue }
            let kandidat = max(0, k - j)
            return ab == 0 ? max(0, kandidat - ListenFlaeche.fenster) : kandidat
        }
        return max(0, neu.count - max(eintraege.count, ListenFlaeche.fenster))
    }

    func mehrZeigen() {
        guard ab > 0, !text.ziehtGerade else { return }
        ab = max(0, ab - ListenFlaeche.fenster)
        zeigen(Array(alle[ab...]))
    }

    public func allesZeigen() {
        guard ab > 0 else { return }
        ab = 0
        zeigen(alle)
    }

    func zeigen(_ neu: [ListenStueck]) {
        let alt = eintraege
        let m = min(alt.count, neu.count)
        var p = 0
        while p < m, alt[p].id == neu[p].id, alt[p].stand == neu[p].stand { p += 1 }
        if p == alt.count, p == neu.count { return }
        var s = 0
        while s < m - p, alt[alt.count - 1 - s].id == neu[neu.count - 1 - s].id, alt[alt.count - 1 - s].stand == neu[neu.count - 1 - s].stand { s += 1 }
        let start = p < alt.count ? anfaenge[p] : speicher.length
        let ende = alt.count - s < alt.count ? anfaenge[alt.count - s] : speicher.length
        let einsatz = NSMutableAttributedString()
        var mitte: [Eintrag] = []
        for st in neu[p..<(neu.count - s)] {
            let vorher = einsatz.length
            einsatz.append(st.bauen())
            if einsatz.length > vorher {
                if einsatz.mutableString.character(at: einsatz.length - 1) != 10 { einsatz.append(NSAttributedString(string: "\n")) }
                // Kopiert: Leerzeile zwischen den Einträgen.
                let z = NSRange(location: einsatz.length - 1, length: 1)
                if einsatz.attribute(.listenErsatz, at: z.location, effectiveRange: nil) == nil { einsatz.addAttribute(.listenErsatz, value: Ersatz("\n\n"), range: z) }
            }
            mitte.append(Eintrag(id: st.id, stand: st.stand, laenge: einsatz.length - vorher))
        }
        let delta = einsatz.length - (ende - start)
        let anker = bereit && !unten ? ankerMerken() : nil
        // Eine leere Auswahl (Schreibmarke) zählt als Ende: sie wächst nicht mit angehängten Einträgen mit.
        let stellen = text.selectedRanges.map(\.rangeValue).map { r in
            (stelle(r.location, start, ende, alt, istEnde: r.length == 0), stelle(NSMaxRange(r), start, ende, alt, istEnde: true))
        }
        speicher.beginEditing()
        speicher.replaceCharacters(in: NSRange(location: start, length: ende - start), with: einsatz)
        speicher.endEditing()
        eintraege = Array(alt[..<p]) + mitte + Array(alt[(alt.count - s)...])
        anfaengeRechnen()
        // Markierung an dieselbe Stelle im selben Eintrag zurück.
        let neueAuswahl = stellen.map { a, b -> NSValue in
            let x = aufloesen(a, start, delta, einsatz.length), y = aufloesen(b, start, delta, einsatz.length)
            return NSValue(range: NSRange(location: min(x, y), length: abs(y - x)))
        }
        if !neueAuswahl.isEmpty { text.setSelectedRanges(neueAuswahl, affinity: .downstream, stillSelecting: false) }
        guard bereit else { return }
        if unten { ansEnde() } else if let a = anker { ankerSetzen(a) }
    }

    func nachZiehen() {
        if let w = wartend {
            wartend = nil
            setzen(w)
        }
    }

    func anfaengeRechnen() {
        var a: [Int] = []
        a.reserveCapacity(eintraege.count)
        var x = 0
        for e in eintraege {
            a.append(x)
            x += e.laenge
        }
        anfaenge = a
    }

    enum Stelle {
        case fest(Int)                    // vor der Änderung
        case danach(Int)                  // hinter der Änderung: verschiebt sich
        case imEintrag(String, Int, Int)  // in einem geänderten Eintrag: ID, Versatz, alte Stelle
    }

    // Grenzfälle: Ein Auswahlende genau an der Änderung bleibt beim Eintrag davor, ein Auswahlanfang geht mit dem Eintrag danach.
    func stelle(_ x: Int, _ start: Int, _ ende: Int, _ alt: [Eintrag], istEnde: Bool) -> Stelle {
        if x < start || (x == start && istEnde) { return .fest(x) }
        if x > ende || (x == ende && !istEnde) { return .danach(x) }
        let i = eintragBei(istEnde ? x - 1 : x, in: anfaenge)
        return i < alt.count ? .imEintrag(alt[i].id, x - anfaenge[i], x) : .fest(x)
    }

    func aufloesen(_ s: Stelle, _ start: Int, _ delta: Int, _ einsatzLaenge: Int) -> Int {
        switch s {
        case .fest(let x): return min(x, speicher.length)
        case .danach(let x): return min(max(0, x + delta), speicher.length)
        case .imEintrag(let id, let v, let x):
            if let i = eintraege.firstIndex(where: { $0.id == id }) { return anfaenge[i] + min(v, eintraege[i].laenge) }
            return min(max(start, x), start + einsatzLaenge)
        }
    }

    func eintragBei(_ x: Int, in a: [Int]) -> Int {
        var lo = 0, hi = a.count - 1
        guard hi >= 0 else { return 0 }
        while lo < hi {
            let mid = (lo + hi + 1) / 2
            if a[mid] <= x { lo = mid } else { hi = mid - 1 }
        }
        return lo
    }

    // MARK: Scrollen

    public override func setFrameSize(_ n: NSSize) {
        groesseBekannt = true
        super.setFrameSize(n)
    }

    var imTile = false

    public override func tile() {
        guard !imTile else { return super.tile() }
        imTile = true
        defer { imTile = false }
        let warUnten = unten
        let anker = bereit && !unten && !eintraege.isEmpty ? ankerMerken() : nil
        eigenes += 1
        super.tile()
        text.minSize = NSSize(width: 0, height: contentSize.height)
        eigenes -= 1
        unten = warUnten
        guard bereit else { return }
        if unten { ansEnde() } else if let a = anker { ankerSetzen(a) }
    }

    public func ansEnde() {
        guard bereit else { return }
        eigenes += 1
        defer { eigenes -= 1 }
        layout.ensureLayout(for: behaelter)
        text.sizeToFit()
        let y = max(0, text.frame.height - contentView.bounds.height)
        contentView.setBoundsOrigin(NSPoint(x: 0, y: y))
        reflectScrolledClipView(contentView)
        unten = true
    }

    // Wird der Text später größer (Layout im Hintergrund), bleibt die Liste unten.
    @objc func textGroesse(_ n: Notification) {
        guard eigenes == 0, unten, bereit, !endePlanen else { return }
        endePlanen = true
        DispatchQueue.main.async { [weak self] in
            guard let s = self else { return }
            s.endePlanen = false
            if s.unten, !s.text.ziehtGerade { s.ansEnde() }
        }
    }

    @objc func gescrollt(_ n: Notification) {
        guard eigenes == 0, bereit else { return }
        let b = contentView.bounds
        unten = b.maxY >= text.frame.height - 60
        // Weniger als eine Bildschirmhöhe bis oben und noch nicht alles gebaut: das nächste Fenster davor.
        if ab > 0 {
            if b.minY < max(300, b.height), !mehrGeplant {
                mehrGeplant = true
                DispatchQueue.main.async { [weak self] in
                    self?.mehrGeplant = false
                    self?.mehrZeigen()
                }
            }
            return
        }
        // Ganz oben angekommen (nur nach eigenem Hochscrollen): ältere Einträge laden.
        if b.minY < 60, !unten {
            if !obenGemeldet {
                obenGemeldet = true
                obenErreicht?()
            }
        } else if b.minY > 200 {
            obenGemeldet = false
        }
    }

    struct Anker {
        let id: String
        let versatz: CGFloat
    }

    // Erster Eintrag am oberen Rand und sein Abstand dazu.
    func ankerMerken() -> Anker? {
        guard speicher.length > 0, !eintraege.isEmpty else { return nil }
        let oben = contentView.bounds.minY
        let pt = NSPoint(x: 1, y: max(0, oben - text.textContainerOrigin.y))
        let z = layout.characterIndexForGlyph(at: layout.glyphIndex(for: pt, in: behaelter))
        var i = eintragBei(z, in: anfaenge)
        while i < eintraege.count, eintraege[i].laenge == 0 { i += 1 }
        guard i < eintraege.count, let y = oberkante(i) else { return nil }
        return Anker(id: eintraege[i].id, versatz: oben - y)
    }

    func oberkante(_ i: Int) -> CGFloat? {
        guard i < eintraege.count, eintraege[i].laenge > 0, anfaenge[i] < speicher.length else { return nil }
        let g = layout.glyphIndexForCharacter(at: anfaenge[i])
        return layout.lineFragmentRect(forGlyphAt: g, effectiveRange: nil).minY + text.textContainerOrigin.y
    }

    func ankerSetzen(_ a: Anker) {
        guard let i = eintraege.firstIndex(where: { $0.id == a.id }), let y = oberkante(i) else { return }
        eigenes += 1
        defer { eigenes -= 1 }
        text.sizeToFit()
        let ziel = min(max(0, y + a.versatz), max(0, text.frame.height - contentView.bounds.height))
        contentView.setBoundsOrigin(NSPoint(x: 0, y: ziel))
        reflectScrolledClipView(contentView)
    }

    // MARK: Für den Selbsttest

    public var eintragsIDs: [String] { eintraege.map(\.id) }
    public func bereich(_ id: String) -> NSRange? {
        guard let i = eintraege.firstIndex(where: { $0.id == id }) else { return nil }
        return NSRange(location: anfaenge[i], length: eintraege[i].laenge)
    }
    public var istUnten: Bool { contentView.bounds.maxY >= text.frame.height - 1 }

    // Mitte des ersten Klickziels, dessen Aktion so beginnt (Text, Symbol oder Deko), in Koordinaten der Textansicht.
    public func aktionsPunkt(_ praefix: String) -> NSPoint? {
        guard speicher.length > 0 else { return nil }
        layout.ensureLayout(for: behaelter)
        let o = text.textContainerOrigin
        var treffer: NSPoint? = nil
        speicher.enumerateAttribute(.listenAktion, in: NSRange(location: 0, length: speicher.length)) { w, r, stop in
            guard let a = w as? String, a.hasPrefix(praefix) else { return }
            let q = layout.boundingRect(forGlyphRange: layout.glyphRange(forCharacterRange: r, actualCharacterRange: nil), in: behaelter)
            treffer = NSPoint(x: q.minX + min(q.width / 2, 8) + o.x, y: q.midY + o.y)
            stop.pointee = true
        }
        if let t = treffer { return t }
        var z = 0
        while z < speicher.length {
            var r = NSRange()
            if let st = speicher.attribute(.paragraphStyle, at: z, effectiveRange: &r) as? NSParagraphStyle {
                for case let k as Kasten in st.textBlocks {
                    guard let d = k.dekos.first(where: { $0.aktion?.hasPrefix(praefix) == true }) else { continue }
                    let gr = layout.glyphRange(forCharacterRange: speicher.range(of: k, at: z), actualCharacterRange: nil)
                    let q = k.dekoRahmen(d, in: k.rahmen(layout.boundsRect(for: k, glyphRange: gr)))
                    return NSPoint(x: q.midX + o.x, y: q.midY + o.y)
                }
            }
            z = NSMaxRange(r)
        }
        return nil
    }
}

// MARK: - SwiftUI

struct TextListe: NSViewRepresentable {
    let stuecke: [ListenStueck]
    var hintergrund: NSColor = NSColor(Farbe.inhalt)
    let aktion: (String) -> Void
    var obenErreicht: (() -> Void)? = nil

    func makeNSView(context: Context) -> ListenFlaeche {
        let f = ListenFlaeche(hintergrund: hintergrund)
        f.aktion = aktion
        f.obenErreicht = obenErreicht
        f.setzen(stuecke)
        return f
    }

    func updateNSView(_ f: ListenFlaeche, context: Context) {
        f.aktion = aktion
        f.obenErreicht = obenErreicht
        f.setzen(stuecke)
    }
}
