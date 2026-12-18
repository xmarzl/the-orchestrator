import AppKit
import SwiftUI

// Bausteine der Textfläche (TextListe.swift): Markdown, Chat, Log und Befehle als NSAttributedString.
// Aussehen wie die bisherigen SwiftUI-Zeilen (ChatZeile, LogZeile, BefehlZeile, MarkdownAnsicht).
// Jeder Eintrag endet mit einem Zeilenumbruch. Abstände nach einem Eintrag: Absatzabstand oder Außenabstand des Kastens.

enum LF {
    // Dynamische Farben (Design.swift): Text und Kästen folgen beim Zeichnen dem hellen oder dunklen Modus.
    static let text = Design.farbe("text") { $0.text }
    static let leise = Design.farbe("leise") { $0.leise }
    static let linie = Design.farbe("linie") { $0.linie }
    // Eingelassene Flächen (Code, Kästen) auf der Inhaltsfläche: am Tag eine Stufe dunkler, am Abend eine Stufe heller.
    static let flaeche = Design.farbe("listeFlaeche") { $0.dunkel ? $0.karte : $0.grund }
    static let warn = Design.farbe("warn") { $0.warn }
    static let karte = Design.farbe("karte") { $0.karte }
    static let blase = Design.farbe("blase", { $0.akzent }, alpha: { $0.dunkel ? 0.16 : 0.08 })
    static let code = Design.farbe("code") { $0.dunkel ? $0.karteHoch : $0.grundTief }
    static let arbeitet = Design.farbe("arbeitet") { $0.arbeitet }
    static let ruhig = Design.farbe("ruhig") { $0.ruhig }
    static func block(_ f: String) -> NSColor { Farbe.block[f].map { NSColor($0) } ?? linie }

    static func sys(_ g: CGFloat, _ w: NSFont.Weight = .regular) -> NSFont { NSFont.systemFont(ofSize: g, weight: w) }
    static func mono(_ g: CGFloat, _ w: NSFont.Weight = .regular) -> NSFont { NSFont.monospacedSystemFont(ofSize: g, weight: w) }
}

enum Bau {
    static func t(_ s: String, _ f: NSFont, _ c: NSColor = LF.text) -> NSMutableAttributedString {
        NSMutableAttributedString(string: s, attributes: [.font: f, .foregroundColor: c])
    }

    static func stil(_ bloecke: [NSTextBlock], links: CGFloat = 0, folge: CGFloat? = nil, rechts: CGFloat = 0,
                     ausrichtung: NSTextAlignment = .natural, tabs: [NSTextTab] = [], umbruch: NSLineBreakMode = .byWordWrapping) -> NSMutableParagraphStyle {
        let p = NSMutableParagraphStyle()
        p.textBlocks = bloecke
        p.firstLineHeadIndent = links
        p.headIndent = folge ?? links
        p.tailIndent = -rechts
        p.alignment = ausrichtung
        p.tabStops = tabs
        p.lineBreakMode = umbruch
        return p
    }

    // Inhalt (darf Zeilenumbrüche enthalten) als Absätze. Abstand davor nur am ersten, danach nur am letzten Absatz.
    static func absaetze(_ inhalt: NSAttributedString, _ stil: NSParagraphStyle, vor: CGFloat = 0, nach: CGFloat = 0, leer: NSFont = LF.sys(13)) -> NSMutableAttributedString {
        let m = NSMutableAttributedString(attributedString: inhalt)
        var ende: [NSAttributedString.Key: Any] = [.font: leer]
        if m.length > 0 {
            let a = m.attributes(at: m.length - 1, effectiveRange: nil)
            if let f = a[.font] { ende[.font] = f }
            if let c = a[.foregroundColor] { ende[.foregroundColor] = c }
        }
        m.append(NSAttributedString(string: "\n", attributes: ende))
        let ganz = NSRange(location: 0, length: m.length)
        m.addAttribute(.paragraphStyle, value: stil, range: ganz)
        let s = m.string as NSString
        if vor > 0 {
            let r = s.paragraphRange(for: NSRange(location: 0, length: 0))
            let p = stil.mutableCopy() as! NSMutableParagraphStyle
            p.paragraphSpacingBefore = vor
            m.addAttribute(.paragraphStyle, value: p, range: r)
        }
        if nach > 0 {
            let r = s.paragraphRange(for: NSRange(location: m.length - 1, length: 0))
            let alt = (m.attribute(.paragraphStyle, at: r.location, effectiveRange: nil) as? NSParagraphStyle) ?? stil
            let p = alt.mutableCopy() as! NSMutableParagraphStyle
            p.paragraphSpacing = nach
            m.addAttribute(.paragraphStyle, value: p, range: r)
        }
        return m
    }

    // Abstand als Leerzeichen mit Laufweite. Kopiert als `kopie`.
    static func luecke(_ breite: CGFloat, _ f: NSFont, kopie: String = " ") -> NSAttributedString {
        let w = (" " as NSString).size(withAttributes: [.font: f]).width
        var a: [NSAttributedString.Key: Any] = [.font: f, .kern: breite - w]
        if kopie != " " { a[.listenErsatz] = Ersatz(kopie) }
        return NSAttributedString(string: " ", attributes: a)
    }

    static func breite(_ s: NSAttributedString) -> CGFloat {
        ceil(s.boundingRect(with: NSSize(width: 100_000, height: 100_000), options: [.usesLineFragmentOrigin, .usesFontLeading]).width)
    }

    nonisolated(unsafe) static var symbole: [String: NSImage] = [:]

    // SF Symbol in Farbe, mittig in einem Kasten der Größe `kasten`.
    static func symbol(_ name: String, _ g: CGFloat, _ w: NSFont.Weight, _ c: NSColor, kasten: NSSize? = nil) -> NSImage {
        let k = "\(name)|\(g)|\(w.rawValue)|\(c)|\(kasten.map { "\($0)" } ?? "")"
        if let b = symbole[k] { return b }
        let s = NSImage(systemSymbolName: name, accessibilityDescription: nil)?.withSymbolConfiguration(NSImage.SymbolConfiguration(pointSize: g, weight: w)) ?? NSImage(size: NSSize(width: g, height: g))
        let groesse = kasten ?? s.size
        let b = NSImage(size: groesse, flipped: false) { r in
            let q = NSRect(x: (r.width - s.size.width) / 2, y: (r.height - s.size.height) / 2, width: s.size.width, height: s.size.height)
            s.draw(in: q)
            c.set()
            q.fill(using: .sourceAtop)
            return true
        }
        symbole[k] = b
        return b
    }

    static func kreis(_ d: CGFloat, _ c: NSColor) -> NSImage {
        let k = "kreis|\(d)|\(c)"
        if let b = symbole[k] { return b }
        let b = NSImage(size: NSSize(width: d, height: d), flipped: false) { r in
            c.setFill()
            NSBezierPath(ovalIn: r).fill()
            return true
        }
        symbole[k] = b
        return b
    }

    // Bild als Anhang. Kopiert nichts. `mitte`: Schrift, auf deren Großbuchstaben das Bild mittig sitzt.
    static func anhang(_ bild: NSImage, mitte f: NSFont, aktion: String? = nil, tip: String? = nil) -> NSMutableAttributedString {
        let a = NSTextAttachment()
        a.image = bild
        a.bounds = NSRect(x: 0, y: round((f.capHeight - bild.size.height) / 2), width: bild.size.width, height: bild.size.height)
        let m = NSMutableAttributedString(attachment: a)
        let r = NSRange(location: 0, length: m.length)
        m.addAttributes([.font: f, .listenErsatz: Ersatz("")], range: r)
        if let aktion { m.addAttributes([.listenAktion: aktion, .cursor: NSCursor.pointingHand], range: r) }
        if let tip { m.addAttribute(.toolTip, value: tip, range: r) }
        return m
    }

    static func aktion(_ m: NSMutableAttributedString, _ a: String) -> NSMutableAttributedString {
        m.addAttributes([.listenAktion: a, .cursor: NSCursor.pointingHand], range: NSRange(location: 0, length: m.length))
        return m
    }

    // Höchstens n Zeilen und z Zeichen, sonst mit „…“.
    static func kuerzen(_ t: String, zeilen n: Int, zeichen z: Int) -> String {
        let teile = t.split(separator: "\n", omittingEmptySubsequences: false)
        var s = teile.prefix(n).joined(separator: "\n")
        var gekuerzt = teile.count > n
        if s.count > z {
            s = String(s.prefix(z))
            gekuerzt = true
        }
        guard gekuerzt else { return s }
        return s.trimmingCharacters(in: .whitespacesAndNewlines) + " …"
    }
}

// MARK: - Markdown

enum ListenMarkdown {
    nonisolated(unsafe) static let ablage: NSCache<NSString, NSAttributedString> = {
        let c = NSCache<NSString, NSAttributedString>()
        c.countLimit = 4000
        return c
    }()

    // Inline: Fett, Kursiv, Code (Schreibmaschinenschrift auf grauem Grund), Links, Durchgestrichen.
    static func inline(_ s: String, _ g: CGFloat, fett: Bool = false, farbe: NSColor = LF.text) -> NSMutableAttributedString {
        let k = "\(g)|\(fett)|\(farbe)|\(s)" as NSString
        if let c = ablage.object(forKey: k) { return NSMutableAttributedString(attributedString: c) }
        let aus = NSMutableAttributedString()
        // Ohne Markdown-Zeichen: Text direkt.
        if !s.contains(where: { "*_`[~\\<".contains($0) }) {
            aus.append(Bau.t(s, LF.sys(g, fett ? .bold : .regular), farbe))
        } else {
            var opt = AttributedString.MarkdownParsingOptions(interpretedSyntax: .inlineOnlyPreservingWhitespace)
            opt.failurePolicy = .returnPartiallyParsedIfPossible
            let a = (try? AttributedString(markdown: s, options: opt)) ?? AttributedString(s)
            for lauf in a.runs {
                let text = String(a[lauf.range].characters)
                let ip = lauf.inlinePresentationIntent ?? []
                var attr: [NSAttributedString.Key: Any] = [.foregroundColor: farbe]
                if ip.contains(.code) {
                    attr[.font] = LF.mono(g - 1)
                    attr[.listenPille] = Pille(LF.code, dx: 1, dy: 0, radius: 3)
                } else {
                    var f = LF.sys(g, fett || ip.contains(.stronglyEmphasized) ? .bold : .regular)
                    if ip.contains(.emphasized) { f = NSFontManager.shared.convert(f, toHaveTrait: .italicFontMask) }
                    attr[.font] = f
                }
                if ip.contains(.strikethrough) { attr[.strikethroughStyle] = NSUnderlineStyle.single.rawValue }
                if let url = lauf.link {
                    attr[.foregroundColor] = NSColor.linkColor
                    attr[.listenAktion] = "link:" + url.absoluteString
                    attr[.cursor] = NSCursor.pointingHand
                }
                aus.append(NSAttributedString(string: text, attributes: attr))
            }
        }
        ablage.setObject(aus, forKey: k)
        return NSMutableAttributedString(attributedString: aus)
    }

    // Blöcke wie MarkdownAnsicht: 5 Punkt Abstand dazwischen, `nach` hinter dem letzten.
    // `rechts`: Abstand zum rechten Rand. Als Einzug, nicht als äußerer Block: so reicht die Markierung bis an den Rand.
    static func bauen(_ text: String, g: CGFloat = 13, aussen: [NSTextBlock], rechts: CGFloat = 0, nach: CGFloat) -> NSMutableAttributedString {
        let bloecke = Markdown.bloecke(text)
        let aus = NSMutableAttributedString()
        for (i, b) in bloecke.enumerated() {
            let abstand = i == bloecke.count - 1 ? nach : 5
            var bl = aussen
            var eigener: Kasten? = nil
            // Eigener Block dieses Markdown-Blocks: der äußerste trägt Abstand unten und rechts.
            func block(_ k: Kasten) {
                bl.append(k)
                if eigener == nil { eigener = k }
            }
            if let f = b.farbe {
                let k = Kasten(innen: (11, 0, 0, 0))
                k.streifen = LF.block(f)
                k.streifenRadius = 1.5
                block(k)
            }
            let teil: NSMutableAttributedString
            let r = eigener == nil ? rechts : 0
            switch b.art {
            case .absatz:
                teil = Bau.absaetze(inline(b.text, g), Bau.stil(bl, rechts: r))
            case .ueberschrift:
                teil = Bau.absaetze(inline(b.text, b.ebene <= 2 ? g + 2 : g + 1, fett: true), Bau.stil(bl, rechts: r), vor: 3)
            case .punkt:
                let mf = LF.sys(g, b.marke == "•" ? .bold : .regular)
                let x0 = CGFloat(b.ebene) * 16
                let x1 = x0 + ceil((b.marke as NSString).size(withAttributes: [.font: mf]).width) + 6
                let z = Bau.t(b.marke, mf, LF.leise)
                z.append(NSAttributedString(string: "\t", attributes: [.font: LF.sys(g), .listenErsatz: Ersatz(" ")]))
                z.append(inline(b.text, g))
                teil = Bau.absaetze(z, Bau.stil(bl, links: x0, folge: x1, rechts: r, tabs: [NSTextTab(textAlignment: .left, location: x1)]))
            case .code:
                let k = Kasten(innen: (10, 10, 7, 7))
                k.fuellung = LF.flaeche
                k.radius = 6
                block(k)
                teil = Bau.absaetze(Bau.t(b.text, LF.mono(g - 1)), Bau.stil(bl), leer: LF.mono(g - 1))
            case .zitat:
                let k = Kasten(innen: (10, 0, 0, 0))
                k.streifen = LF.linie
                block(k)
                teil = Bau.absaetze(inline(b.text, g, farbe: LF.leise), Bau.stil(bl))
            case .tabelle:
                // Hülle um die Tabelle: trägt den Abstand danach (der letzte Absatz liegt in einer Zelle).
                if eigener == nil { block(Kasten()) }
                teil = tabelle(b.zeilen, g: g, aussen: bl)
            case .linie:
                let k = Kasten(innen: (0, 0, 3, 3))
                k.waagerecht = LF.linie
                block(k)
                teil = Bau.absaetze(NSAttributedString(), Bau.stil(bl), leer: LF.sys(2))
            }
            if let k = eigener {
                k.untenAussen(abstand)
                k.setWidth(rechts, type: .absoluteValueType, for: .margin, edge: .maxX)
            } else {
                abstandNach(teil, abstand)
            }
            aus.append(teil)
        }
        return aus
    }

    static func abstandNach(_ m: NSMutableAttributedString, _ w: CGFloat) {
        guard m.length > 0, w > 0 else { return }
        let r = (m.string as NSString).paragraphRange(for: NSRange(location: m.length - 1, length: 0))
        guard let alt = m.attribute(.paragraphStyle, at: r.location, effectiveRange: nil) as? NSParagraphStyle else { return }
        let p = alt.mutableCopy() as! NSMutableParagraphStyle
        p.paragraphSpacing = w
        m.addAttribute(.paragraphStyle, value: p, range: r)
    }

    // Tabelle wie das Grid: Kopfzeile halbfett mit Linie darunter, graue Fläche. Kopiert mit Tab zwischen den Zellen.
    static func tabelle(_ zeilen: [[String]], g: CGFloat, aussen: [NSTextBlock]) -> NSMutableAttributedString {
        let spalten = max(1, zeilen.map(\.count).max() ?? 1)
        let t = RundTabelle()
        t.numberOfColumns = spalten
        t.fuellung = LF.flaeche.withAlphaComponent(0.7)
        t.setContentWidth(100, type: .percentageValueType)
        t.layoutAlgorithm = .automaticLayoutAlgorithm
        t.setWidth(3, type: .absoluteValueType, for: .padding, edge: .minX)
        t.setWidth(3, type: .absoluteValueType, for: .padding, edge: .maxX)
        t.setWidth(4.5, type: .absoluteValueType, for: .padding, edge: .minY)
        t.setWidth(4.5, type: .absoluteValueType, for: .padding, edge: .maxY)
        let aus = NSMutableAttributedString()
        for (r, z) in zeilen.enumerated() {
            for c in 0..<spalten {
                let zelle = NSTextTableBlock(table: t, startingRow: r, rowSpan: 1, startingColumn: c, columnSpan: 1)
                zelle.setWidth(7, type: .absoluteValueType, for: .padding, edge: .minX)
                zelle.setWidth(7, type: .absoluteValueType, for: .padding, edge: .maxX)
                zelle.setWidth(2.5, type: .absoluteValueType, for: .padding, edge: .minY)
                zelle.setWidth(2.5, type: .absoluteValueType, for: .padding, edge: .maxY)
                if r == 0, zeilen.count > 1 {
                    zelle.setWidth(1, type: .absoluteValueType, for: .border, edge: .maxY)
                    zelle.setBorderColor(LF.linie, for: .maxY)
                    zelle.setWidth(2.5, type: .absoluteValueType, for: .margin, edge: .maxY)
                }
                let inhalt = c < z.count ? inline(z[c], g - 1, fett: r == 0) : NSMutableAttributedString()
                let a = Bau.absaetze(inhalt, Bau.stil(aussen + [zelle]), leer: LF.sys(g - 1))
                if c < spalten - 1 { a.addAttribute(.listenErsatz, value: Ersatz("\t"), range: NSRange(location: a.length - 1, length: 1)) }
                aus.append(a)
            }
        }
        return aus
    }
}

// MARK: - Einträge

enum ListenBau {
    // Nachricht des Nutzers: Blase rechts, Bildvorschau, Panel-JSON, Uhrzeit. `zusatz`: weitere Zeilen rechts darunter.
    static func nutzer(text: String, zeit: Date?, pj: String, pjOffen: Bool, zusatz: [NSMutableAttributedString] = [], aussen: [NSTextBlock] = [], nach: CGFloat) -> NSAttributedString {
        let teile = PanelAnhang.trennen(text)
        let bilder = BildPfade.gefunden(teile.text).filter { FileManager.default.fileExists(atPath: $0) }
        let t = bilder.isEmpty ? teile.text : BildPfade.ohne(bilder, in: teile.text)
        let aus = NSMutableAttributedString()
        if !t.isEmpty || (teile.json == nil && bilder.isEmpty) {
            let inhalt = Bau.t(t, LF.sys(13))
            let blase = Kasten(innen: (12, 12, 8, 8), aussen: (90, 0, 0, 3))
            blase.fuellung = LF.blase
            blase.radius = 12
            blase.natuerlich = Bau.breite(inhalt) + 1
            aus.append(Bau.absaetze(inhalt, Bau.stil(aussen + [blase])))
        }
        if !bilder.isEmpty {
            let z = NSMutableAttributedString()
            for (i, p) in bilder.enumerated() {
                guard let b = vorschau(p) else { continue }
                if i > 0 { z.append(Bau.luecke(6, LF.sys(13), kopie: "")) }
                z.append(Bau.anhang(b, mitte: LF.sys(13), aktion: "bild:" + p, tip: "Groß anzeigen"))
            }
            aus.append(Bau.absaetze(z, Bau.stil(aussen, ausrichtung: .right), nach: 3))
        }
        if let json = teile.json {
            let n = PanelAnhang.anzahl(json)
            let f = LF.sys(11, .medium)
            let z = Bau.anhang(Bau.symbol(pjOffen ? "chevron.down" : "chevron.right", 9, .medium, LF.leise), mitte: f, aktion: "umschalten:" + pj)
            z.append(Bau.luecke(6, f, kopie: ""))
            z.append(Bau.t(n > 0 ? "Rückmeldungen aus dem Panel (\(n))" : "Rückmeldungen aus dem Panel", f, LF.leise))
            aus.append(Bau.absaetze(Bau.aktion(z, "umschalten:" + pj), Bau.stil(aussen, ausrichtung: .right), nach: pjOffen ? 4 : 3))
            if pjOffen {
                let k = Kasten(innen: (10, 10, 8, 8), aussen: (90, 0, 0, 3))
                k.fuellung = LF.flaeche
                k.radius = 8
                aus.append(Bau.absaetze(Bau.t(json, LF.mono(11.5)), Bau.stil(aussen + [k]), leer: LF.mono(11.5)))
            }
        }
        aus.append(Bau.absaetze(Bau.t(Uhr.text(zeit), LF.mono(10), LF.leise), Bau.stil(aussen, ausrichtung: .right), nach: zusatz.isEmpty ? nach : 2, leer: LF.mono(10)))
        for (i, z) in zusatz.enumerated() {
            aus.append(Bau.absaetze(z, Bau.stil(aussen, ausrichtung: .right), nach: i == zusatz.count - 1 ? nach : 2))
        }
        return aus
    }

    static func vorschau(_ pfad: String) -> NSImage? {
        guard let b = BildCache.vorschau(pfad), b.size.height > 0 else { return nil }
        let h = min(84, b.size.height)
        let groesse = NSSize(width: round(b.size.width * h / b.size.height), height: h)
        return NSImage(size: groesse, flipped: false) { r in
            let p = NSBezierPath(roundedRect: r.insetBy(dx: 0.5, dy: 0.5), xRadius: 8, yRadius: 8)
            NSGraphicsContext.saveGraphicsState()
            p.addClip()
            b.draw(in: r)
            NSGraphicsContext.restoreGraphicsState()
            LF.linie.setStroke()
            p.stroke()
            return true
        }
    }

    // Antwort von Claude: Markdown, darunter Uhrzeit und Kopier-Symbol. Zwischennachricht eingeklappt: eine Zeile.
    static func claude(text: String, zeit: Date?, zwischen: Bool, schluessel k: String, offen: Bool, kopieren: String?, kopiert: Bool,
                       aussen: [NSTextBlock] = [], nach: CGFloat, g: CGFloat = 13) -> NSAttributedString {
        if zwischen && !offen {
            let erste = (text.split(separator: "\n").first.map(String.init) ?? "").replacingOccurrences(of: "**", with: "")
                .replacingOccurrences(of: "`", with: "").trimmingCharacters(in: CharacterSet(charactersIn: "# "))
            let f = LF.sys(12)
            let z = Bau.anhang(Bau.symbol("chevron.right", 9, .medium, LF.leise), mitte: f, aktion: "umschalten:" + k)
            z.append(Bau.luecke(6, f, kopie: ""))
            z.append(Bau.t(erste, f, LF.leise))
            return Bau.absaetze(Bau.aktion(z, "umschalten:" + k), Bau.stil(aussen, rechts: 40, umbruch: .byTruncatingTail), nach: nach)
        }
        let aus = NSMutableAttributedString()
        if zwischen {
            let f = LF.sys(11, .medium)
            let z = Bau.anhang(Bau.symbol("chevron.down", 9, .medium, LF.leise), mitte: f, aktion: "umschalten:" + k)
            z.append(Bau.luecke(6, f, kopie: ""))
            z.append(Bau.t("Zwischennachricht", f, LF.leise))
            aus.append(Bau.absaetze(Bau.aktion(z, "umschalten:" + k), Bau.stil(aussen, rechts: 40), nach: 5))
        }
        aus.append(ListenMarkdown.bauen(text, g: g, aussen: aussen, rechts: 40, nach: 5))
        let uhr = Uhr.text(zeit)
        let f = LF.mono(10)
        let z = Bau.t(uhr, f, LF.leise)
        if let kopieren {
            if !uhr.isEmpty { z.append(Bau.luecke(8, f)) }
            z.append(Bau.anhang(Bau.symbol(kopiert ? "checkmark" : "doc.on.doc", 10, .semibold, LF.leise, kasten: NSSize(width: 18, height: 16)),
                                mitte: f, aktion: "kopieren:" + kopieren, tip: "Kopieren"))
        }
        aus.append(Bau.absaetze(z, Bau.stil(aussen), nach: nach, leer: f))
        return aus
    }

    // Runde läuft: grüner Punkt, „arbeitet“, Arbeitszeile des Terminals, laufender Text.
    static func arbeitet(text: String?, status: String?, nach: CGFloat = 16) -> NSAttributedString {
        let f = LF.sys(12)
        let fett = LF.sys(12, .medium)
        let z = Bau.anhang(Bau.kreis(8, LF.arbeitet), mitte: f)
        z.append(Bau.luecke(8, f, kopie: ""))
        z.append(Bau.t("arbeitet", fett, LF.arbeitet))
        let einzug = 8 + 8 + Bau.breite(Bau.t("arbeitet", fett)) + 8
        let lauf = text.map { Bau.kuerzen($0, zeilen: 12, zeichen: 1500) }
        if let st = status {
            z.append(Bau.luecke(8, f))
            z.append(Bau.t(st, f, LF.leise))
            let aus = Bau.absaetze(z, Bau.stil([], umbruch: .byTruncatingTail), nach: lauf == nil ? nach : 4)
            if let t = lauf { aus.append(Bau.absaetze(Bau.t(t, f, LF.leise), Bau.stil([], links: 16), nach: nach)) }
            return aus
        }
        if let t = lauf {
            z.append(Bau.luecke(8, f))
            z.append(Bau.t(t, f, LF.leise))
        }
        return Bau.absaetze(z, Bau.stil([], links: 0, folge: einzug), nach: nach)
    }

    static func aeltere(laedt: Bool, nach: CGFloat = 16) -> NSAttributedString {
        let f = LF.sys(12, .medium)
        let z = Bau.anhang(Bau.symbol("arrow.up.circle", 12, .semibold, LF.leise), mitte: f, aktion: "aeltere")
        z.append(Bau.luecke(6, f, kopie: ""))
        let t = Bau.t(laedt ? "lädt …" : "Ältere Nachrichten laden", f, LF.leise)
        t.addAttribute(.listenErsatz, value: Ersatz(""), range: NSRange(location: 0, length: t.length))
        z.append(t)
        return Bau.absaetze(Bau.aktion(z, "aeltere"), Bau.stil([]), vor: 4, nach: 4 + nach)
    }

    // Log: Nachricht des Nutzers als graue Zeile (Trenner der Runden), Text von Claude mit Uhrzeit links.
    static func log(_ e: LogEintrag, nach: CGFloat = 10) -> NSAttributedString {
        let uhr = Uhr.text(e.zeit)
        if e.vonNutzer {
            let zf = LF.mono(10)
            let uhrText = Bau.t(uhr, zf, LF.leise)
            let ub = Bau.breite(uhrText)
            let k = Kasten(innen: (10, 10 + ub + 8, 7, 7), aussen: (0, 0, 6, nach))
            k.fuellung = LF.flaeche
            k.radius = 8
            k.dekos = [Deko(seite: .rechts, x: 10, y: 7, groesse: NSSize(width: ub + 1, height: 14), text: uhrText)]
            let f = LF.sys(12, .medium)
            let pfeil = Bau.symbol("chevron.right", 10, .medium, LF.leise)
            let z = Bau.anhang(pfeil, mitte: f)
            z.append(Bau.luecke(8, f, kopie: ""))
            z.append(Bau.t(Bau.kuerzen(e.text, zeilen: 2, zeichen: 300), f, LF.leise))
            return Bau.absaetze(z, Bau.stil([k], links: 0, folge: pfeil.size.width + 8))
        }
        let k = Kasten(innen: (48, 0, 0, 0), aussen: (0, 0, 0, nach))
        k.dekos = [Deko(seite: .links, x: 0, y: 1, groesse: NSSize(width: 44, height: 16), text: Bau.t(uhr, LF.mono(11), LF.leise))]
        return ListenMarkdown.bauen(e.text, aussen: [k], nach: 0)
    }

    // Befehl als Karte: Status links, Uhrzeit und Pfeil rechts (Dekos), Beschreibung, Befehl, Ergebnis.
    static func befehl(_ e: BefehlEintrag, schluessel k: String, offen: Bool, aussen: [NSTextBlock] = [], nach: CGFloat = 6) -> NSAttributedString {
        let ergebnis: String? = {
            guard let r = e.ergebnis, !r.isEmpty else { return nil }
            if e.istShell || e.fehler { return offen ? r : BefehlZeile.anfang(r, 3) }
            return offen ? r : nil
        }()
        let aufklappbar = BefehlZeile.zeilen(e.titel) > 3 || e.titel.count > 360
            || (e.ergebnis.map { e.istShell || e.fehler ? BefehlZeile.zeilen($0) > 3 : !$0.isEmpty } ?? false)
        let pad: CGFloat = e.istShell ? 10 : 7
        let zf = LF.mono(10)
        let uhr = Bau.t(Uhr.text(e.zeit), zf, LF.leise)
        let ub = Bau.breite(uhr)
        let karte = Kasten(innen: (35, 10 + 22 + 2 + ub + 9, pad, pad), aussen: (0, 0, 0, nach))
        karte.fuellung = LF.karte
        karte.rand = e.fehler ? LF.warn.withAlphaComponent(0.55) : LF.linie
        karte.radius = 8
        let status: NSImage = e.ergebnis == nil ? Bau.kreis(8, LF.arbeitet)
            : e.fehler ? Bau.symbol("xmark", 11, .semibold, LF.warn) : Bau.symbol("checkmark", 11, .medium, LF.ruhig)
        karte.dekos = [
            Deko(seite: .links, x: 10, y: pad, groesse: NSSize(width: 16, height: 18), bild: zentriert(status, NSSize(width: 16, height: 18))),
            Deko(seite: .rechts, x: 10 + 22 + 2, y: pad + 3, groesse: NSSize(width: ub + 1, height: 14), text: uhr),
        ]
        if aufklappbar {
            karte.dekos.append(Deko(seite: .rechts, x: 10, y: pad, groesse: NSSize(width: 22, height: 18),
                                    bild: Bau.symbol(offen ? "chevron.up" : "chevron.down", 10, .medium, LF.leise, kasten: NSSize(width: 22, height: 18)),
                                    aktion: "umschalten:" + k))
        }
        let bl = aussen + [karte]
        let aus = NSMutableAttributedString()
        if e.istShell {
            if !e.beschreibung.isEmpty { aus.append(Bau.absaetze(Bau.t(e.beschreibung, LF.sys(13, .semibold)), Bau.stil(bl), nach: 5)) }
            let code = Kasten(innen: (8, 8, 5, 5), aussen: (0, 0, 0, ergebnis == nil ? 0 : 5))
            code.fuellung = LF.flaeche
            code.radius = 6
            let titel = offen ? e.titel : Bau.kuerzen(e.titel, zeilen: 3, zeichen: 360)
            aus.append(Bau.absaetze(Bau.t(titel, LF.mono(12)), Bau.stil(bl + [code]), leer: LF.mono(12)))
        } else {
            let nf = LF.sys(11, .medium)
            let name = Bau.t(e.name, nf)
            name.addAttribute(.listenPille, value: Pille(LF.flaeche, dx: 6, dy: 0, radius: 5), range: NSRange(location: 0, length: name.length))
            let nb = Bau.breite(name)
            name.append(Bau.luecke(13, nf))
            let titel = offen ? e.titel : Bau.kuerzen(e.titel, zeilen: 2, zeichen: 240)
            name.append(Bau.t(titel, LF.mono(12)))
            let st = Bau.stil(bl, links: 6, folge: 6 + nb + 13)
            st.minimumLineHeight = 17
            aus.append(Bau.absaetze(name, st, nach: ergebnis == nil ? 0 : 5))
        }
        if let r = ergebnis {
            let k = Kasten(innen: (8, 0, 0, 0))
            k.streifen = e.fehler ? LF.warn : LF.linie
            k.streifenBreite = 2
            aus.append(Bau.absaetze(Bau.t(r, LF.mono(11), e.fehler ? LF.warn : LF.leise), Bau.stil(bl + [k]), leer: LF.mono(11)))
        }
        return aus
    }

    static func zentriert(_ b: NSImage, _ g: NSSize) -> NSImage {
        NSImage(size: g, flipped: false) { r in
            b.draw(in: NSRect(x: (r.width - b.size.width) / 2, y: (r.height - b.size.height) / 2, width: b.size.width, height: b.size.height))
            return true
        }
    }
}

// MARK: - IDs und Listen der Reiter

// IDs aus dem Inhalt: Sie bleiben gleich, wenn ältere Einträge davor dazukommen (der Leser zählt dann neu).
struct InhaltsIDs {
    var gesehen: [Int: Int] = [:]
    mutating func id(_ art: String, _ h: Int) -> String {
        let n = gesehen[h, default: 0]
        gesehen[h] = n + 1
        return n == 0 ? "\(art)\(h)" : "\(art)\(h)#\(n)"
    }
}

enum ListenAktion {
    // Klick in der Textfläche: auf- und zuklappen, kopieren, Bild groß, ältere laden, Link.
    static func ausfuehren(_ a: String, z: AnsichtZustand, texte: [String: String] = [:], aeltere: (() -> Void)? = nil, weitere: ((String) -> Void)? = nil) {
        if a.hasPrefix("umschalten:") {
            let k = String(a.dropFirst(11))
            if z.offen.contains(k) { z.offen.remove(k) } else { z.offen.insert(k) }
        } else if a.hasPrefix("kopieren:") {
            let k = String(a.dropFirst(9))
            guard let t = texte[k] else { return }
            NSPasteboard.general.clearContents()
            NSPasteboard.general.setString(t, forType: .string)
            z.kopiertID = k
            DispatchQueue.main.asyncAfter(deadline: .now() + 1.2) { [z] in if z.kopiertID == k { z.kopiertID = nil } }
        } else if a.hasPrefix("bild:") {
            z.grossBild = String(a.dropFirst(5))
        } else if a == "aeltere" {
            aeltere?()
        } else if a.hasPrefix("link:"), let u = URL(string: String(a.dropFirst(5))) {
            NSWorkspace.shared.open(u)
        } else {
            weitere?(a)
        }
    }
}

enum ReiterListen {
    // Chat: ältere laden, Nachrichten, wartende eigene Nachrichten, Zeile „arbeitet“. Dazu die Texte zum Kopieren.
    static func chat(_ m: Mitschrift, _ z: AnsichtZustand, wartende: [Ausstehend], arbeitet: Bool) -> ([ListenStueck], [String: String]) {
        var aus: [ListenStueck] = []
        var texte: [String: String] = [:]
        var ids = InhaltsIDs()
        if m.abMitte {
            let laedt = m.laedtAeltere
            aus.append(ListenStueck(id: "aeltere", stand: laedt ? 1 : 0) { ListenBau.aeltere(laedt: laedt) })
        }
        for e in m.chat {
            var h = Hasher()
            h.combine(e.vonNutzer)
            h.combine(e.text)
            h.combine(e.zeit)
            h.combine(e.zwischen)
            let id = ids.id("c", h.finalize())
            if e.vonNutzer {
                let pj = "pj" + id
                let offen = z.offen.contains(pj)
                aus.append(ListenStueck(id: id, stand: offen ? 1 : 0) { ListenBau.nutzer(text: e.text, zeit: e.zeit, pj: pj, pjOffen: offen, nach: 16) })
            } else {
                let k = "zw" + id
                let offen = z.offen.contains(k)
                let kopiert = z.kopiertID == id
                texte[id] = e.text
                aus.append(ListenStueck(id: id, stand: (offen ? 1 : 0) + (kopiert ? 2 : 0)) {
                    ListenBau.claude(text: e.text, zeit: e.zeit, zwischen: e.zwischen, schluessel: k, offen: offen, kopieren: id, kopiert: kopiert, nach: 16)
                })
            }
        }
        for p in wartende {
            let id = "w\(p.id)"
            let pj = "pj" + id
            let offen = z.offen.contains(pj)
            aus.append(ListenStueck(id: id, stand: p.text.hashValue &+ (offen ? 1 : 0)) {
                ListenBau.nutzer(text: p.text, zeit: p.zeit, pj: pj, pjOffen: offen,
                                 zusatz: [Bau.t("wartet auf Claude", LF.sys(10, .medium), LF.leise)], nach: 16)
            })
        }
        if arbeitet {
            let text = m.zwischen ?? (m.terminalStatus == nil && !wartende.isEmpty ? "wartet auf Claude" : nil)
            let status = m.terminalStatus
            var h = Hasher()
            h.combine(text)
            h.combine(status)
            aus.append(ListenStueck(id: "arbeitet", stand: h.finalize()) { ListenBau.arbeitet(text: text, status: status) })
        }
        return (aus, texte)
    }

    static func log(_ eintraege: [LogEintrag]) -> [ListenStueck] {
        var ids = InhaltsIDs()
        return eintraege.map { e in
            var h = Hasher()
            h.combine(e.vonNutzer)
            h.combine(e.text)
            h.combine(e.zeit)
            return ListenStueck(id: ids.id("l", h.finalize()), stand: 0) { ListenBau.log(e) }
        }
    }

    static func befehle(_ eintraege: [BefehlEintrag], schluessel: String, _ z: AnsichtZustand) -> [ListenStueck] {
        var ids = InhaltsIDs()
        return eintraege.map { e in
            var h = Hasher()
            h.combine(e.werkzeug)
            h.combine(e.titel)
            h.combine(e.beschreibung)
            h.combine(e.zeit)
            let id = ids.id("b", h.finalize())
            let k = "\(schluessel)/\(id)"
            let offen = z.offen.contains(k)
            var s = Hasher()
            s.combine(e.ergebnis)
            s.combine(e.fehler)
            s.combine(offen)
            return ListenStueck(id: id, stand: s.finalize()) { ListenBau.befehl(e, schluessel: k, offen: offen) }
        }
    }
}

// MARK: - Ansichten der Reiter

struct LogText: View {
    let eintraege: [LogEintrag]
    let z: AnsichtZustand
    var body: some View {
        TextListe(stuecke: ReiterListen.log(eintraege), aktion: { ListenAktion.ausfuehren($0, z: z) })
    }
}

struct BefehlText: View {
    let schluessel: String
    let eintraege: [BefehlEintrag]
    @ObservedObject var z: AnsichtZustand
    var body: some View {
        TextListe(stuecke: ReiterListen.befehle(eintraege, schluessel: schluessel, z), hintergrund: LF.flaeche,
                  aktion: { ListenAktion.ausfuehren($0, z: z) })
    }
}
