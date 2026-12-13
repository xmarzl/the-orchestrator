import AppKit
import SwiftUI

// MARK: - Logo: schwarze Wolke, aus der gleichmäßig geschwungene Pfeile in alle Richtungen laufen.
// Das App-Icon (mit weißer Kachel) und das kleine Logo oben links in der Übersicht nutzen dieselbe Zeichnung.

public enum Logo {
    // Zeichnet in ein Quadrat von 1024 Einheiten. Klein: größere Wolke und 8 dickere Pfeile, lesbar in der Kopfleiste.
    public static func zeichnen(_ g: CGContext, kachel: Bool, klein: Bool = false) {
        if kachel {
            // Weiße Kachel mit runden Ecken, wie ein macOS-Icon.
            g.addPath(CGPath(roundedRect: CGRect(x: 62, y: 62, width: 900, height: 900), cornerWidth: 200, cornerHeight: 200, transform: nil))
            g.setFillColor(CGColor(gray: 1, alpha: 1))
            g.fillPath()
        }
        let mitte = CGPoint(x: 512, y: 512)
        let farbe = CGColor(gray: 0.07, alpha: 1)
        g.setFillColor(farbe)
        g.setStrokeColor(farbe)
        g.setLineCap(.round)
        g.setLineJoin(.round)

        let zahl = klein ? 8 : 12
        let versatz = klein ? 22.5 : 15.0
        let strich: CGFloat = klein ? 56 : 30
        let spitze: CGFloat = klein ? 132 : 88
        let innen = klein ? CGPoint(x: 312, y: 236) : CGPoint(x: 250, y: 190)
        let aussen: CGFloat = klein ? 452 : 418
        let wolkeGross: CGFloat = klein ? 1.4 : 1.1

        // Pfeile: Start auf einer Ellipse um die Wolke, Ende auf einem Kreis, alle mit demselben Schwung.
        for i in 0..<zahl {
            let w = (versatz + Double(i) * 360 / Double(zahl)) * .pi / 180
            let d = CGPoint(x: cos(w), y: sin(w))
            let start = CGPoint(x: mitte.x + d.x * innen.x, y: mitte.y + d.y * innen.y)
            let ende = CGPoint(x: mitte.x + d.x * aussen, y: mitte.y + d.y * aussen * 0.94)
            let l = hypot(ende.x - start.x, ende.y - start.y)
            let quer = CGPoint(x: -(ende.y - start.y) / l, y: (ende.x - start.x) / l)
            let k = CGPoint(x: (start.x + ende.x) / 2 + quer.x * l * 0.16, y: (start.y + ende.y) / 2 + quer.y * l * 0.16)
            let t = atan2(ende.y - k.y, ende.x - k.x)
            // Die Linie endet im Fuß der Spitze.
            g.setLineWidth(strich)
            g.move(to: start)
            g.addQuadCurve(to: CGPoint(x: ende.x - cos(t) * spitze * 0.6, y: ende.y - sin(t) * spitze * 0.6), control: k)
            g.strokePath()
            let b = spitze * 0.62
            let fuss = CGPoint(x: ende.x - cos(t) * spitze * 0.75, y: ende.y - sin(t) * spitze * 0.75)
            g.move(to: CGPoint(x: ende.x + cos(t) * spitze * 0.25, y: ende.y + sin(t) * spitze * 0.25))
            g.addLine(to: CGPoint(x: fuss.x - sin(t) * b, y: fuss.y + cos(t) * b))
            g.addLine(to: CGPoint(x: fuss.x + sin(t) * b, y: fuss.y - cos(t) * b))
            g.closePath()
            g.fillPath()
        }

        // Wolke: flacher Boden, drei Buckel oben. Die Mitte ihres Umrisses liegt auf der Mitte der Pfeile.
        let s = wolkeGross
        let m = CGPoint(x: mitte.x - 7 * s, y: mitte.y - 29 * s)
        let p = CGMutablePath()
        p.addRoundedRect(in: CGRect(x: m.x - 168 * s, y: m.y - 92 * s, width: 336 * s, height: 120 * s), cornerWidth: 60 * s, cornerHeight: 60 * s)
        for (x, y, r) in [(-82.0, 10.0, 78.0), (28.0, 46.0, 104.0), (112.0, 4.0, 70.0)] as [(CGFloat, CGFloat, CGFloat)] {
            p.addEllipse(in: CGRect(x: m.x + (x - r) * s, y: m.y + (y - r) * s, width: 2 * r * s, height: 2 * r * s))
        }
        g.addPath(p)
        g.fillPath()
    }

    public static func bitmap(_ kante: Int, kachel: Bool, klein: Bool = false, rand: CGFloat = 0) -> NSBitmapImageRep? {
        let n = CGFloat(kante)
        guard let rep = NSBitmapImageRep(
            bitmapDataPlanes: nil, pixelsWide: kante, pixelsHigh: kante, bitsPerSample: 8, samplesPerPixel: 4,
            hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0),
            let g = NSGraphicsContext(bitmapImageRep: rep)?.cgContext else { return nil }
        // Rand schneidet den leeren Rand der Zeichnung ab: das kleine Logo füllt seine Fläche.
        let f = n / (1024 - 2 * rand)
        g.scaleBy(x: f, y: f)
        g.translateBy(x: -rand, y: -rand)
        zeichnen(g, kachel: kachel, klein: klein)
        return rep
    }

    // Kleines Logo für die Kopfleiste, scharf auf Retina.
    @MainActor public static let klein: NSImage = {
        let b = NSImage(size: NSSize(width: 28, height: 28))
        if let rep = bitmap(112, kachel: false, klein: true, rand: 40) { b.addRepresentation(rep) }
        return b
    }()
}

// Logo oben links in der Übersicht: gleiche Größe wie die Knöpfe daneben.
struct LogoKachel: View {
    var body: some View {
        Image(nsImage: Logo.klein).resizable().interpolation(.high)
            .frame(width: 28, height: 28)
            .frame(width: 32, height: 32)
            .background(Farbe.karte)
            .overlay(RoundedRectangle(cornerRadius: 8).stroke(Farbe.linie))
            .clipShape(RoundedRectangle(cornerRadius: 8))
            .help("The Orchestrator")
    }
}
