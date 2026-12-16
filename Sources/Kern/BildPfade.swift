import AppKit
import Foundation

// Bilder in Nachrichten: Die App schickt Bilder als Dateipfad im Prompt. Der Chat zeigt sie als Vorschau statt als Pfad.
public enum BildPfade {
    static let muster = try! NSRegularExpression(
        pattern: "\"(/[^\"\\n]+?\\.(?:png|jpe?g|gif|webp))\"|(/[^\\s\"']+?\\.(?:png|jpe?g|gif|webp))(?=[\\s\"'.,;:!?)]|$)",
        options: [.caseInsensitive])

    // Pfade zu Bilddateien im Text, in der Reihenfolge, ohne Doppelte.
    public static func finden(_ t: String) -> [String] {
        let ns = t as NSString
        var liste: [String] = []
        for m in muster.matches(in: t, range: NSRange(location: 0, length: ns.length)) {
            let r = m.range(at: 1).location != NSNotFound ? m.range(at: 1) : m.range(at: 2)
            let p = ns.substring(with: r)
            if !liste.contains(p) { liste.append(p) }
        }
        return liste
    }

    // Text ohne die Pfade (und ohne ihre Anführungszeichen).
    public static func ohnePfade(_ t: String) -> String {
        let ns = t as NSString
        var s = t
        for m in muster.matches(in: t, range: NSRange(location: 0, length: ns.length)).reversed() {
            s = (s as NSString).replacingCharacters(in: m.range, with: "")
        }
        return s.trimmingCharacters(in: .whitespacesAndNewlines)
    }
}

// Verkleinerte Vorschaubilder, einmal je Pfad berechnet.
public enum BildCache {
    nonisolated(unsafe) static let ablage = NSCache<NSString, NSImage>()

    public static func vorschau(_ pfad: String, hoechstens: CGFloat = 320) -> NSImage? {
        if let b = ablage.object(forKey: pfad as NSString) { return b }
        guard let voll = NSImage(contentsOfFile: pfad), voll.size.width > 0, voll.size.height > 0 else { return nil }
        let faktor = min(1, hoechstens / max(voll.size.width, voll.size.height))
        let ziel = NSSize(width: voll.size.width * faktor, height: voll.size.height * faktor)
        let klein = NSImage(size: ziel)
        klein.lockFocus()
        voll.draw(in: NSRect(origin: .zero, size: ziel), from: .zero, operation: .copy, fraction: 1)
        klein.unlockFocus()
        ablage.setObject(klein, forKey: pfad as NSString)
        return klein
    }
}
