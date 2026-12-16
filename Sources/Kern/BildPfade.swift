import AppKit
import Foundation

// Bilder in Nachrichten: Die App schickt Bilder als Dateipfad im Prompt. Der Chat zeigt sie als Vorschau statt als Pfad.
public enum BildPfade {
    static let endungen = "(?:png|jpe?g|gif|webp|heic|tiff?|bmp)"
    // Trenner nach einem Pfad. Ein Punkt zählt nur, wenn danach selbst ein Trenner oder das Ende folgt (so bleibt „a.png.bak“ unerkannt).
    static let trenner = "[\\s\"',;:!?)\\]`>}]"
    static let muster = try! NSRegularExpression(
        pattern: "\"(/[^\"\\n]{1,1024}?\\.\(endungen))\"|(/[^\\s\"']{1,1024}?\\.\(endungen))(?=\(trenner)|\\.(?:\(trenner)|$)|$)",
        options: [.caseInsensitive])
    static let hoechstLaenge = 20_000
    nonisolated(unsafe) static let gefundenAblage: NSCache<NSString, NSArray> = {
        let c = NSCache<NSString, NSArray>()
        c.countLimit = 500
        return c
    }()

    private static func treffer(_ t: String) -> [(range: NSRange, pfad: String)] {
        let ns = t as NSString
        guard ns.length <= hoechstLaenge else { return [] }
        return muster.matches(in: t, range: NSRange(location: 0, length: ns.length)).map { m in
            let r = m.range(at: 1).location != NSNotFound ? m.range(at: 1) : m.range(at: 2)
            return (m.range, ns.substring(with: r))
        }
    }

    // Pfade zu Bilddateien im Text, in der Reihenfolge, ohne Doppelte.
    public static func finden(_ t: String) -> [String] {
        var liste: [String] = []
        for h in treffer(t) where !liste.contains(h.pfad) { liste.append(h.pfad) }
        return liste
    }

    // Wie `finden`, aber je Text einmal berechnet (für das Rendern im Hauptthread).
    public static func gefunden(_ t: String) -> [String] {
        if let c = gefundenAblage.object(forKey: t as NSString) as? [String] { return c }
        let l = finden(t)
        gefundenAblage.setObject(l as NSArray, forKey: t as NSString)
        return l
    }

    // Text ohne die Pfade (und ohne ihre Anführungszeichen).
    public static func ohnePfade(_ t: String) -> String {
        ohne(finden(t), in: t)
    }

    // Text ohne genau die übergebenen Pfade (auch in Anführungszeichen). Andere Pfade bleiben stehen.
    public static func ohne(_ pfade: [String], in text: String) -> String {
        let weg = Set(pfade)
        var s = text as NSString
        for h in treffer(text).reversed() where weg.contains(h.pfad) {
            s = s.replacingCharacters(in: h.range, with: "") as NSString
        }
        return (s as String).trimmingCharacters(in: .whitespacesAndNewlines)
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

    // Das Vollbild: nur ein Eintrag, damit es nicht bei jeder Neuberechnung der Ansicht neu geladen wird.
    nonisolated(unsafe) static let grossAblage: NSCache<NSString, NSImage> = {
        let c = NSCache<NSString, NSImage>()
        c.countLimit = 1
        return c
    }()

    public static func gross(_ pfad: String) -> NSImage? {
        if let b = grossAblage.object(forKey: pfad as NSString) { return b }
        guard let b = NSImage(contentsOfFile: pfad) else { return nil }
        grossAblage.setObject(b, forKey: pfad as NSString)
        return b
    }
}
