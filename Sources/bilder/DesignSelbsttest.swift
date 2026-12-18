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
    func pruef(_ ok: Bool, _ was: String) { precondition(ok, "Design: " + was); geprueft += 1 }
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
    print("Selbsttest Design \(geprueft)/\(geprueft) grün")
}
