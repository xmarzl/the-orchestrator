import AppKit
import SwiftUI
import Kern

// Selbsttest Hell/Dunkel: Variante je Erscheinung, dynamische Farben und Live-Wechsel an derselben Ansicht.
// Läuft nur ohne LEITSTAND_DESIGN, denn die Variable legt die Variante fest.
@MainActor
func designSelbsttest() {
    guard Design.fest == nil else {
        print("Selbsttest Design übersprungen (LEITSTAND_DESIGN gesetzt)")
        return
    }
    var geprueft = 0
    func pruef(_ ok: Bool, _ was: String) { if !ok { fputs("Design: \(was)\n", stderr) }; precondition(ok, "Design: " + was); geprueft += 1 }
    let hell = NSAppearance(named: .aqua)!, dunkel = NSAppearance(named: .darkAqua)!

    pruef(Design.variante(hell) == .tag && Design.variante(dunkel) == .abend, "hell = tag, dunkel = abend")
    pruef(Design.variante(NSAppearance(named: .vibrantDark)) == .abend, "auch dunkle Abwandlungen sind abend")

    // Eine dynamische Farbe löst sich je Erscheinung in die Tokens der Variante auf.
    func hex(_ c: NSColor) -> UInt32 {
        guard let s = c.usingColorSpace(.sRGB) else { return 0 }
        return UInt32((s.redComponent * 255).rounded()) << 16 | UInt32((s.greenComponent * 255).rounded()) << 8 | UInt32((s.blueComponent * 255).rounded())
    }
    func aufgeloest(_ c: NSColor, _ a: NSAppearance) -> UInt32 {
        var r: UInt32 = 0
        a.performAsCurrentDrawingAppearance { r = hex(c) }
        return r
    }
    let grund = Design.farbe("probeGrund") { $0.terminalGrund }
    pruef(aufgeloest(grund, hell) == Design.tokens(.tag).terminalGrund, "Grund hell")
    pruef(aufgeloest(grund, dunkel) == Design.tokens(.abend).terminalGrund, "Grund dunkel")
    pruef(aufgeloest(NSColor(Farbe.akzent), dunkel) == Design.tokens(.abend).akzent, "Farbe.akzent bleibt dynamisch")
    pruef(hex(NSColor(cgColor: Design.cg(grund, dunkel))!) == Design.tokens(.abend).terminalGrund, "Layerfarbe für eine Erscheinung")

    // Live: dieselbe Ansicht wechselt die Erscheinung und zeichnet die andere Variante, ohne neu gebaut zu werden.
    let h = NSHostingView(rootView: Rectangle().fill(Farbe.inhalt).frame(width: 20, height: 20))
    h.frame = NSRect(x: 0, y: 0, width: 20, height: 20)
    func pixel(_ a: NSAppearance) -> UInt32 {
        h.appearance = a
        h.layoutSubtreeIfNeeded()
        RunLoop.main.run(until: Date().addingTimeInterval(0.05))
        guard let rep = h.bitmapImageRepForCachingDisplay(in: h.bounds) else { return 0 }
        h.cacheDisplay(in: h.bounds, to: rep)
        return rep.colorAt(x: 10, y: 10).map(hex) ?? 0
    }
    func nah(_ a: UInt32, _ b: UInt32) -> Bool {
        [16, 8, 0].allSatisfy { abs(Int((a >> $0) & 0xff) - Int((b >> $0) & 0xff)) <= 2 }
    }
    let p1 = pixel(hell), p2 = pixel(dunkel), p3 = pixel(hell)
    pruef(nah(p1, Design.tokens(.tag).terminalGrund), "Ansicht hell: \(String(p1, radix: 16))")
    pruef(nah(p2, Design.tokens(.abend).terminalGrund), "Ansicht nach Wechsel dunkel: \(String(p2, radix: 16))")
    pruef(nah(p3, Design.tokens(.tag).terminalGrund), "Ansicht zurück hell: \(String(p3, radix: 16))")

    // Einstellung „Aussehen“: Standard automatisch, gespeichert, sofort auf der App. Der Wechsel meldet sich über
    // NSApp.effectiveAppearance (Terminal und Layer hängen daran) und kommt in Fenstern ohne eigene Erscheinung an.
    let suite = "design-selbsttest-\(UUID().uuidString)"
    let ud = UserDefaults(suiteName: suite)!
    defer { ud.removePersistentDomain(forName: suite) }
    func laden() -> AppEinstellungen { AppEinstellungen(defaults: ud, umgebung: [:]) }
    let e = laden()
    pruef(e.aussehen == .automatisch && Aussehen.allCases.map(\.rawValue) == ["automatisch", "hell", "dunkel"], "Aussehen Standard automatisch")
    let app = NSApplication.shared, vorher = app.appearance
    let fenster = NSWindow(contentRect: NSRect(x: -20000, y: -20000, width: 40, height: 40), styleMask: [.borderless], backing: .buffered, defer: false)
    fenster.isReleasedWhenClosed = false
    var gemeldet: [DesignVariante] = []
    let beobachter = app.observe(\.effectiveAppearance, options: [.new]) { _, _ in gemeldet.append(Design.variante()) }
    let abo = Design.folgen(e, app: app)
    pruef(app.appearance == nil, "automatisch folgt macOS")
    for (w, v) in [(Aussehen.hell, DesignVariante.tag), (.dunkel, .abend), (.hell, .tag)] {
        gemeldet = []
        e.aussehen = w
        RunLoop.main.run(until: Date().addingTimeInterval(0.05))
        pruef(laden().aussehen == w, "\(w) gespeichert")
        pruef(Design.variante() == v && Design.variante(fenster.effectiveAppearance) == v, "\(w) gilt in App und Fenster")
        pruef(gemeldet.last ?? v == v, "\(w) gemeldet: \(gemeldet)")
        if w == .dunkel { pruef(gemeldet == [.abend], "Wechsel hell nach dunkel genau einmal gemeldet: \(gemeldet)") }
    }
    e.aussehen = .automatisch
    pruef(app.appearance == nil && laden().aussehen == .automatisch, "zurück auf automatisch")
    ud.set("lila", forKey: "aussehen")
    pruef(laden().aussehen == .automatisch, "unbekannter Wert gilt als automatisch")
    abo.cancel()
    beobachter.invalidate()
    app.appearance = vorher

    // Popup am Fragezeichen: unter dem Zeichen, ohne Platz darüber, nie über den Bildschirmrand.
    let schirm = NSRect(x: 0, y: 0, width: 1000, height: 800), g = NSSize(width: 320, height: 100)
    let mitte = Hinweis.ort(anker: NSRect(x: 400, y: 400, width: 20, height: 20), groesse: g, in: schirm)
    pruef(mitte == NSRect(x: 392, y: 296, width: 320, height: 100), "Popup unter dem Zeichen: \(mitte)")
    let tief = Hinweis.ort(anker: NSRect(x: 400, y: 50, width: 20, height: 20), groesse: g, in: schirm)
    pruef(tief.minY == 74, "ohne Platz darunter darüber: \(tief)")
    let rand = Hinweis.ort(anker: NSRect(x: 980, y: 400, width: 20, height: 20), groesse: g, in: schirm)
    pruef(rand.maxX == 1000, "nicht über den Rand: \(rand)")

    // Live an der echten Ansicht, weit außerhalb des Bildschirms: Zeiger auf das Fragezeichen öffnet das Popup in der
    // Erscheinung des Menüs, Zeiger weg oder Menü zu schließt es.
    func anker(_ v: NSView) -> [NSView] { (String(reflecting: type(of: v)).hasSuffix("HinweisAnker.Flaeche") ? [v] : []) + v.subviews.flatMap(anker) }
    func zeiger(_ art: NSEvent.EventType, _ w: NSWindow) -> NSEvent {
        NSEvent.enterExitEvent(with: art, location: .zero, modifierFlags: [], timestamp: 0, windowNumber: w.windowNumber, context: nil, eventNumber: 0, trackingNumber: 0, userData: nil)!
    }
    let bildOrdner = ProcessInfo.processInfo.environment["DESIGN_BILD"]
    let tmp = NSTemporaryDirectory() + "orchestrator-design-\(getpid())"
    try? FileManager.default.createDirectory(atPath: tmp, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(atPath: tmp) }
    try? "{}\n".write(toFile: tmp + "/settings.json", atomically: true, encoding: .utf8)
    for (w, a) in [(Aussehen.hell, hell), (.dunkel, dunkel)] {
        let menue = Einstellungen(datei: tmp + "/settings.json", globalDatei: tmp + "/fehlt.json")
        menue.laden()
        menue.gruppe = AppEinstellungen.gruppe
        menue.pfadAnzeige = "~/.claude/settings.json"
        let f = NSWindow(contentRect: NSRect(x: -20000, y: -20000, width: 1200, height: 820), styleMask: [.borderless], backing: .buffered, defer: false)
        f.isReleasedWhenClosed = false
        f.appearance = a
        let v = NSHostingView(rootView: EinstellungenAnsicht(menue).background(Farbe.flaeche))
        v.frame = NSRect(x: 0, y: 0, width: 1200, height: 820)
        f.contentView = v
        f.orderBack(nil)
        RunLoop.main.run(until: Date().addingTimeInterval(0.2))
        let zeichen = anker(v)
        pruef(zeichen.count == AppEinstellungen.anzahl, "\(w): jede Zeile hat ein Fragezeichen (\(zeichen.count))")
        guard let z = zeichen.min(by: { $0.convert($0.bounds, to: nil).maxY > $1.convert($1.bounds, to: nil).maxY }) else { return }
        z.updateTrackingAreas()
        pruef(z.trackingAreas.count == 1 && z.hitTest(.zero) == nil, "\(w): Fläche verfolgt den Zeiger und lässt Klicks durch")
        z.mouseEntered(with: zeiger(.mouseEntered, f))
        let p = Hinweis.offen
        pruef(p != nil && Design.variante(p!.effectiveAppearance) == Design.variante(a), "\(w): Popup im selben Aussehen")
        let ort = f.convertToScreen(z.convert(z.bounds, to: nil))
        pruef(p!.frame.maxY <= ort.minY && p!.frame.width == 320 && p!.frame.height > 40 && p!.frame.height < 200, "\(w): Popup unter dem Zeichen, ganzer Text: \(p!.frame) zu \(ort)")
        RunLoop.main.run(until: Date().addingTimeInterval(0.1))
        func rep(_ v: NSView) -> NSBitmapImageRep {
            let r = v.bitmapImageRepForCachingDisplay(in: v.bounds)!
            v.cacheDisplay(in: v.bounds, to: r)
            return r.converting(to: .sRGB, renderingIntent: .default) ?? r
        }
        let popup = rep(p!.contentView!)
        if let bildOrdner {
            try? FileManager.default.createDirectory(atPath: bildOrdner, withIntermediateDirectories: true)
            let b = NSImage(size: v.bounds.size)
            b.lockFocus()
            rep(v).draw(in: v.bounds)
            popup.draw(in: NSRect(x: p!.frame.minX - f.frame.minX, y: p!.frame.minY - f.frame.minY, width: p!.frame.width, height: p!.frame.height),
                       from: .zero, operation: .sourceOver, fraction: 1, respectFlipped: false, hints: nil)
            b.unlockFocus()
            if let t = b.tiffRepresentation, let r = NSBitmapImageRep(data: t) {
                try? r.representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: "\(bildOrdner)/aussehen-\(w.rawValue).png"))
            }
        }
        let massstab = popup.pixelsWide / 320
        // Rohwerte des sRGB-Bildes: colorAt nennt hier einen falschen Farbraum, ein weiteres Umrechnen verfälscht die Farbe.
        let roh = popup.colorAt(x: popup.pixelsWide - 20 * massstab, y: 6 * massstab)
        let flaeche = roh.map { c in [c.redComponent, c.greenComponent, c.blueComponent].reduce(UInt32(0)) { $0 << 8 | UInt32(($1 * 255).rounded()) } } ?? 0
        pruef(nah(flaeche, Design.tokens(Design.variante(a)).karteHoch), "\(w): Popup-Fläche aus den Tokens: \(String(flaeche, radix: 16))")
        z.mouseExited(with: zeiger(.mouseExited, f))
        pruef(Hinweis.offen == nil, "\(w): Zeiger weg schließt das Popup")
        z.mouseEntered(with: zeiger(.mouseEntered, f))
        f.contentView = NSView()
        pruef(Hinweis.offen == nil, "\(w): Menü zu schließt das Popup")
        f.orderOut(nil)
    }
    print("Selbsttest Design \(geprueft)/\(geprueft) grün")
}
