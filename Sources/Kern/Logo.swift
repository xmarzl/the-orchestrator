import AppKit
import SwiftUI

// MARK: - Logo: schwarze Wolke, aus der viele verschieden gekrümmte Pfeile in alle Richtungen laufen.
// Das App-Icon (mit weißer Kachel) und das kleine Logo oben links in der Übersicht nutzen dieselbe Zeichnung.

public struct Zufall {
    var s: UInt64
    public init(s: UInt64) { self.s = s }
    public mutating func naechste() -> Double {
        s = s &* 6364136223846793005 &+ 1442695040888963407
        return Double((s >> 33) % 100000) / 100000
    }
    public mutating func zwischen(_ a: Double, _ b: Double) -> Double { a + (b - a) * naechste() }
}

public enum Logo {
    // Zeichnet in ein Quadrat von 1024 Einheiten. Strich > 1 macht die Pfeile für kleine Größen dicker.
    public static func zeichnen(_ g: CGContext, kachel: Bool, strich: CGFloat = 1) {
        if kachel {
            // Weiße Kachel mit runden Ecken, wie ein macOS-Icon.
            g.addPath(CGPath(roundedRect: CGRect(x: 62, y: 62, width: 900, height: 900), cornerWidth: 200, cornerHeight: 200, transform: nil))
            g.setFillColor(CGColor(gray: 1, alpha: 1))
            g.fillPath()
        }

        let mitte = CGPoint(x: 512, y: 512)
        var z = Zufall(s: 20261209)
        g.setStrokeColor(CGColor(gray: 0, alpha: 1))
        g.setFillColor(CGColor(gray: 0, alpha: 1))
        g.setLineCap(.round)
        g.setLineJoin(.round)

        // 18 Pfeile: jeder mit eigener Länge, eigener Krümmung und eigenem Schwung.
        let zahl = 18
        for i in 0..<zahl {
            let winkel = (Double(i) + z.zwischen(-0.3, 0.3)) / Double(zahl) * 2 * .pi
            let richtung = CGPoint(x: cos(winkel), y: sin(winkel))
            let quer = CGPoint(x: -richtung.y, y: richtung.x)
            let start = CGPoint(x: mitte.x + richtung.x * 150, y: mitte.y + richtung.y * 90)
            let laenge = z.zwischen(250, 335)
            let dreh = z.zwischen(-0.5, 0.5)
            let ende = CGPoint(
                x: mitte.x + cos(winkel + dreh) * (laenge + 60), y: mitte.y + sin(winkel + dreh) * (laenge + 20))
            let vorz: Double = z.naechste() < 0.5 ? -1 : 1
            let a1 = z.zwischen(70, 190) * vorz
            let a2 = z.zwischen(60, 200) * -vorz * (z.naechste() < 0.25 ? -1 : 1)
            let t1 = z.zwischen(0.25, 0.45), t2 = z.zwischen(0.6, 0.85)
            func punkt(_ t: Double, _ a: Double) -> CGPoint {
                CGPoint(
                    x: start.x + (ende.x - start.x) * t + quer.x * a,
                    y: start.y + (ende.y - start.y) * t + quer.y * a)
            }
            let c1 = punkt(t1, a1), c2 = punkt(t2, a2)
            g.setLineWidth(z.zwischen(9, 12) * strich)
            g.move(to: start)
            g.addCurve(to: ende, control1: c1, control2: c2)
            g.strokePath()

            let tang = atan2(ende.y - c2.y, ende.x - c2.x)
            let gross = z.zwischen(40, 52), breit = z.zwischen(0.42, 0.55)
            let spitze = CGPoint(x: ende.x + cos(tang) * gross * 0.45, y: ende.y + sin(tang) * gross * 0.45)
            g.move(to: spitze)
            g.addLine(to: CGPoint(x: spitze.x - cos(tang - breit) * gross, y: spitze.y - sin(tang - breit) * gross))
            g.addLine(to: CGPoint(x: spitze.x - cos(tang) * gross * 0.55, y: spitze.y - sin(tang) * gross * 0.55))
            g.addLine(to: CGPoint(x: spitze.x - cos(tang + breit) * gross, y: spitze.y - sin(tang + breit) * gross))
            g.closePath()
            g.fillPath()
        }

        // Wolke aus überlappenden Kreisen, liegt über den Pfeilanfängen.
        let kreise: [(CGFloat, CGFloat, CGFloat)] = [
            (400, 540, 92), (492, 578, 112), (598, 556, 98), (668, 500, 76), (352, 478, 74),
            (430, 452, 88), (540, 438, 98), (636, 452, 80), (512, 505, 120),
        ]
        for (x, y, r) in kreise { g.fillEllipse(in: CGRect(x: x - r, y: y - r, width: 2 * r, height: 2 * r)) }
    }

    public static func bitmap(_ kante: Int, kachel: Bool, strich: CGFloat = 1, rand: CGFloat = 0) -> NSBitmapImageRep? {
        let n = CGFloat(kante)
        guard let rep = NSBitmapImageRep(
            bitmapDataPlanes: nil, pixelsWide: kante, pixelsHigh: kante, bitsPerSample: 8, samplesPerPixel: 4,
            hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0),
            let g = NSGraphicsContext(bitmapImageRep: rep)?.cgContext else { return nil }
        // Rand schneidet den leeren Rand der Zeichnung ab: das kleine Logo füllt seine Fläche.
        let f = n / (1024 - 2 * rand)
        g.scaleBy(x: f, y: f)
        g.translateBy(x: -rand, y: -rand)
        zeichnen(g, kachel: kachel, strich: strich)
        return rep
    }

    // Kleines Logo für die Kopfleiste, scharf auf Retina.
    @MainActor public static let klein: NSImage = {
        let b = NSImage(size: NSSize(width: 28, height: 28))
        if let rep = bitmap(112, kachel: false, strich: 2.4, rand: 90) { b.addRepresentation(rep) }
        return b
    }()
}

// Logo oben links in der Übersicht: gleiche Größe wie die Knöpfe daneben.
struct LogoKachel: View {
    var body: some View {
        Image(nsImage: Logo.klein).resizable().interpolation(.high)
            .frame(width: 24, height: 24)
            .frame(width: 32, height: 32)
            .background(Farbe.karte)
            .overlay(RoundedRectangle(cornerRadius: 8).stroke(Farbe.linie))
            .clipShape(RoundedRectangle(cornerRadius: 8))
            .help("The Orchestrator")
    }
}
