import SwiftUI
import AppKit
import Combine

// Gestaltung an einer Stelle: Flächen, Linien, Text, Akzent, Signale, Erkennungsfarben, Terminal, Radien, Abstände, Schrift.
// Zwei Varianten: „tag“ (warmes Weiß, Tinte Navy, Akzent Pool-Petrol) und „abend“ (Schiefer-Navy, Akzent Pool-Türkis).
// Die App folgt dem macOS-Modus: hell = tag, dunkel = abend, Wechsel live ohne Neustart. Die Einstellung „Aussehen“ legt sie
// auf hell oder dunkel fest (folgen). Dafür sind alle Farben dynamisch:
// Sie lösen sich erst beim Zeichnen nach der Erscheinung der Ansicht auf (NSColor mit dynamicProvider).
// Vorrang vor beidem: Umgebungsvariable LEITSTAND_DESIGN=tag|abend legt die Variante fest (bilder, Tests).
// Regel: neutrale Basis, eine Akzentfarbe. Signalfarben nur als Punkt, feine Linie, Texttönung oder zarte Tönung.

public enum DesignVariante: String {
    case tag, abend
}

public struct Tokens {
    public let dunkel: Bool
    // Flächen, von tief nach hoch
    public let grund: UInt32        // Fensterfläche
    public let grundTief: UInt32    // vertiefte Fläche: Felder, Zähler, Gruppenköpfe
    public let kopf: UInt32         // Kopf- und Fußleisten (Glas)
    public let karte: UInt32        // Karten, Zeilen
    public let karteHoch: UInt32    // schwebende Flächen: Menüs, Dropdowns, Dialoge
    public let hover: UInt32        // Zeile unter dem Mauszeiger
    // Linien
    public let linie: UInt32        // Haarlinie
    public let linieStark: UInt32   // Kontur bei Hover und Feldern
    // Text
    public let text: UInt32         // Tinte
    public let leise: UInt32        // Nebentext
    public let dezent: UInt32       // Labels, Platzhalter, Zahlen ohne Gewicht
    // Akzent: die eine kräftige Farbe für Primärknopf, Auswahl, Fokus
    public let akzent: UInt32
    public let akzentText: UInt32   // Schrift auf Akzentfläche
    // Signale
    public let wartet: UInt32       // warmer Messington
    public let arbeitet: UInt32
    public let ruhig: UInt32
    public let fragt: UInt32        // Rot: Claude fragt um Erlaubnis oder stellt eine Auswahl
    public let warn: UInt32
    public let update: UInt32       // Rosa: neue Version verfügbar
    // Erkennungsfarben
    public let block: [String: UInt32]
    public let modelle: [String: UInt32]
    public let efforts: [String: UInt32]
    public let modi: [String: UInt32]
    // Terminal
    public let terminalGrund: UInt32
    public let terminalText: UInt32
    public let terminalAuswahl: UInt32
    public let ansi: [UInt32]       // 16 Farben: 0–7 normal, 8–15 hell
    // Schatten
    public let schatten: UInt32
    public let schattenKarte: Double
    public let schattenSchwebe: Double
}

public enum Design {
    // Fest gewählte Variante (LEITSTAND_DESIGN), nil = dem macOS-Modus folgen.
    public static let fest: DesignVariante? =
        DesignVariante(rawValue: (ProcessInfo.processInfo.environment["LEITSTAND_DESIGN"] ?? "").lowercased())

    // Variante zu einer Erscheinung: dunkel = abend, sonst tag. Ohne Erscheinung gilt die der App.
    public static func variante(_ erscheinung: NSAppearance? = nil) -> DesignVariante {
        if let fest { return fest }
        let a = erscheinung ?? NSApp?.effectiveAppearance ?? NSAppearance.currentDrawing()
        return a.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua ? .abend : .tag
    }

    public static func tokens(_ v: DesignVariante) -> Tokens { v == .abend ? abend : tag }

    // Tokens der Variante, die gerade gilt. Nur für Stellen, die feste Werte brauchen (Terminal, Layer). Ansichten nehmen Farbe.
    public static var t: Tokens { tokens(variante()) }

    // Helles Tageslicht: Stein, weiße Karten mit Haarlinie und weichem Schatten, Tinte Navy.
    static let tag = Tokens(
        dunkel: false,
        grund: 0xF5F4F1, grundTief: 0xEEECE7, kopf: 0xFAF9F7, karte: 0xFFFFFF, karteHoch: 0xFFFFFF, hover: 0xF3F2EE,
        linie: 0xE4E1DA, linieStark: 0xCDC9C0,
        text: 0x1B2433, leise: 0x5B6474, dezent: 0x8F96A2,
        akzent: 0x24727C, akzentText: 0xFFFFFF,
        wartet: 0xA8772E, arbeitet: 0x4C8C6B, ruhig: 0xB2B7BF, fragt: 0xD1342B, warn: 0xB4483B, update: 0xD43D87,
        block: ["4": 0xC2675B, "1": 0x4A6C9C, "6": 0xBE9437, "2": 0x5A946D, "5": 0x7A68B0, "3": 0x5F9CC4],
        modelle: ["fable": 0xA6599A, "opus": 0xC47738, "sonnet": 0x4A72BC, "haiku": 0x4C8C6B],
        efforts: ["low": 0x5A946D, "medium": 0x2F8995, "high": 0xC4873A, "xhigh": 0xBA584A, "max": 0x873831],
        modi: ["default": 0x9AA1AB, "acceptEdits": 0x7A68B0, "plan": 0x2E8780, "auto": 0xBE9437, "bypassPermissions": 0xB4483B],
        terminalGrund: 0xFFFFFF, terminalText: 0x1B2433, terminalAuswahl: 0xCFE2E3,
        ansi: [0x1B2433, 0xB4483B, 0x3F7F5C, 0x99722A, 0x3F67A8, 0x8B4F92, 0x24727C, 0x8A919C,
               0x5B6474, 0xC9594A, 0x4C8C6B, 0xB08A3E, 0x4A72BC, 0xA6599A, 0x2F8A93, 0xC6CBD2],
        schatten: 0x1B2433, schattenKarte: 0.05, schattenSchwebe: 0.11)

    // Abend: Schiefer-Navy, Karten eine Stufe heller, heller Text, Akzent wie beleuchtetes Poolwasser.
    static let abend = Tokens(
        dunkel: true,
        grund: 0x29323E, grundTief: 0x222A35, kopf: 0x2C3542, karte: 0x313B49, karteHoch: 0x37424F, hover: 0x37424F,
        linie: 0x3E4958, linieStark: 0x506072,
        text: 0xE6EAF0, leise: 0xA2ACB9, dezent: 0x737F8F,
        akzent: 0x5BC5CE, akzentText: 0x10212A,
        wartet: 0xD8AC62, arbeitet: 0x74BF90, ruhig: 0x6E7A8A, fragt: 0xFF6B5E, warn: 0xE97C6F, update: 0xF29BC1,
        block: ["4": 0xE38574, "1": 0x7FA2DF, "6": 0xDEBB60, "2": 0x7BC18D, "5": 0xA796EA, "3": 0x86C1E5],
        modelle: ["fable": 0xD48ACF, "opus": 0xE69A5B, "sonnet": 0x7FA2E7, "haiku": 0x7BC18D],
        efforts: ["low": 0x7BC18D, "medium": 0x5BC5CE, "high": 0xE5A559, "xhigh": 0xE97C6F, "max": 0xC4594D],
        modi: ["default": 0x8B96A6, "acceptEdits": 0xA796EA, "plan": 0x5ABFB4, "auto": 0xDEBB60, "bypassPermissions": 0xE97C6F],
        terminalGrund: 0x252E39, terminalText: 0xDCE2EA, terminalAuswahl: 0x37525C,
        ansi: [0x313B49, 0xE97C6F, 0x7BC18D, 0xDEBB60, 0x7FA2E7, 0xC79BE0, 0x5BC5CE, 0xC5CDD8,
               0x76839A, 0xF29A8E, 0x98D4A8, 0xECCE84, 0x9BB8F0, 0xDAB4EE, 0x84D8DF, 0xF2F5F8],
        schatten: 0x000000, schattenKarte: 0.22, schattenSchwebe: 0.45)

    // Erscheinung für Fenster, Panels und Bilder. nil = dem System folgen. Bei fester Variante passend dazu,
    // damit Systemteile (Rollbalken, Felder) zur Variante passen.
    public static var erscheinung: NSAppearance? { fest.map { NSAppearance(named: $0 == .abend ? .darkAqua : .aqua) } ?? nil }

    // Einstellung „Aussehen“ auf die ganze App legen, sofort und bei jeder Änderung. Fenster, Panels und Menüs ohne eigene
    // Erscheinung erben sie, NSApp meldet den Wechsel (effectiveAppearance) wie beim macOS-Modus.
    public static func folgen(_ e: AppEinstellungen = .shared, app: NSApplication = .shared) -> AnyCancellable {
        e.$aussehen.removeDuplicates().sink { app.appearance = erscheinung ?? $0.erscheinung }
    }

    public static func ns(_ h: UInt32, _ a: CGFloat = 1) -> NSColor {
        NSColor(srgbRed: CGFloat((h >> 16) & 0xff) / 255, green: CGFloat((h >> 8) & 0xff) / 255, blue: CGFloat(h & 0xff) / 255, alpha: a)
    }

    // Dynamische Farbe aus den Tokens: wird erst beim Zeichnen für die Erscheinung der Ansicht aufgelöst.
    // Der Name hält Farben auseinander, die als Schlüssel dienen (Symbolbilder in ListenInhalt).
    public static func farbe(_ name: String, _ wahl: @escaping (Tokens) -> UInt32, alpha: @escaping (Tokens) -> CGFloat = { _ in 1 }) -> NSColor {
        NSColor(name: "leitstand." + name) { a in
            let t = tokens(variante(a))
            return ns(wahl(t), alpha(t))
        }
    }

    // Feste CGColor einer dynamischen Farbe für eine Erscheinung (Layer zeichnen keine dynamischen Farben).
    public static func cg(_ f: NSColor, _ erscheinung: NSAppearance) -> CGColor {
        var c = f.cgColor
        erscheinung.performAsCurrentDrawingAppearance { c = f.cgColor }
        return c
    }
}

// Radien: klein für Marken und Felder, mittel für Knöpfe und Zeilen, groß für Karten und Panels.
public enum Radius {
    public static let klein: CGFloat = 6
    public static let mittel: CGFloat = 8
    public static let gross: CGFloat = 12
}

// Abstände im 4/8-Raster.
public enum Abstand {
    public static let s1: CGFloat = 4
    public static let s2: CGFloat = 8
    public static let s3: CGFloat = 12
    public static let s4: CGFloat = 16
    public static let s6: CGFloat = 24
}

// Schriftstufen: Systemschrift, regular und medium, semibold nur für Titel. Zahlen immer mit gleich breiten Ziffern.
public enum Schrift {
    public static let reiter = Font.system(size: 19, weight: .semibold)          // Reiter der Übersicht
    public static let titel = Font.system(size: 15, weight: .semibold)           // Kartentitel
    public static let kopf = Font.system(size: 13, weight: .semibold)            // Blocktitel, Gruppen
    public static let zeile = Font.system(size: 13, weight: .medium)             // Zeilen, Knöpfe
    public static let text = Font.system(size: 13)                               // Fließtext
    public static let klein = Font.system(size: 12)                              // Details
    public static let kleinMittel = Font.system(size: 12, weight: .medium)
    public static let label = Font.system(size: 10, weight: .medium)             // Abschnitts-Labels, mit Tracking
    public static let zahl = Font.system(size: 11.5, weight: .medium).monospacedDigit()
    public static let zahlGross = Font.system(size: 13, weight: .regular).monospacedDigit()
    public static let mono = Font.system(size: 11.5, design: .monospaced)
    public static let labelTracking: CGFloat = 0.7
}

// MARK: - Bausteine

// Kleines Abschnitts-Label: gedämpft, leicht gesperrt.
struct Etikett: View {
    let t: String
    var farbe: Color = Farbe.dezent
    init(_ t: String, farbe: Color = Farbe.dezent) {
        self.t = t
        self.farbe = farbe
    }
    var body: some View {
        Text(t.uppercased()).font(Schrift.label).tracking(Schrift.labelTracking).foregroundColor(farbe).lineLimit(1)
    }
}

// Farbpunkt als Signal.
struct Signal: View {
    let farbe: Color
    var d: CGFloat = 7
    var body: some View { Circle().fill(farbe).frame(width: d, height: d) }
}

// Marke im Kopf einer wartenden Karte (Freigabe, Frage, Plan, Auswahl): Messington als Schrift und zarte Tönung.
struct WarteMarke: View {
    let t: String
    var body: some View {
        Text(t)
            .font(.system(size: 11, weight: .medium))
            .foregroundColor(Farbe.balkenGelb)
            .padding(.horizontal, 8).frame(height: 20)
            .background(Farbe.toenung(Farbe.balkenGelb, 1.3))
            .clipShape(Capsule())
    }
}

extension View {
    // Karte, die auf Antwort wartet: schwebend, feine Kontur im Messington.
    func warteKarte() -> some View {
        background(Farbe.karteHoch)
            .overlay(RoundedRectangle(cornerRadius: Radius.gross).strokeBorder(Farbe.balkenGelb.opacity(0.7), lineWidth: 1))
            .overlay(alignment: .top) { Rectangle().fill(Farbe.balkenGelb).frame(height: 2) }
            .clipShape(RoundedRectangle(cornerRadius: Radius.gross))
            .shadow(color: Farbe.schattenHoch, radius: 12, y: 4)
    }

    // Ruhige Fläche mit Haarlinie: Karten, Knöpfe, Felder.
    func flaeche(_ grund: Color = Farbe.karte, rand: Color = Farbe.linie, radius: CGFloat = Radius.mittel, breite: CGFloat = 1) -> some View {
        background(grund)
            .overlay(RoundedRectangle(cornerRadius: radius).strokeBorder(rand, lineWidth: breite))
            .clipShape(RoundedRectangle(cornerRadius: radius))
    }

    // Weicher Schatten für Karten (liegt) oder schwebende Flächen (Menüs, Dialoge).
    func kartenSchatten(_ schwebt: Bool = false) -> some View {
        shadow(color: schwebt ? Farbe.schattenSchwebe : Farbe.schattenKarte,
               radius: schwebt ? 18 : 10, y: schwebt ? 8 : 3)
    }
}
