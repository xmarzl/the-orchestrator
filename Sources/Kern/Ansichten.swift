import SwiftUI
import AppKit

// Oberfläche neben dem Terminal: Kopfleiste, Panel mit 6 Blöcken, Zeitblöcke.
// Regeln: Fläche neutral, Farbe nur als Bedeutung, jeder Punkt eine eigene Karte, keine Erklärtexte.

public enum Farbe {
    public static func hex(_ h: UInt32) -> Color {
        Color(red: Double((h >> 16) & 0xff) / 255, green: Double((h >> 8) & 0xff) / 255, blue: Double(h & 0xff) / 255)
    }
    // Dynamische Farbe aus den Tokens (Design.swift): folgt beim Zeichnen dem hellen oder dunklen Modus.
    static func dyn(_ name: String, _ wahl: @escaping (Tokens) -> UInt32, alpha: @escaping (Tokens) -> CGFloat = { _ in 1 }) -> Color {
        Color(nsColor: Design.farbe(name, wahl, alpha: alpha))
    }
    // Blockfarben der 6 Blöcke: Erkennungsfarbe als Punkt, Kante oder zarte Tönung, nie als Vollfläche.
    public static let block: [String: Color] = Dictionary(uniqueKeysWithValues: ["1", "2", "3", "4", "5", "6"].map { k in
        (k, dyn("block" + k) { $0.block[k] ?? $0.dezent })
    })
    public static let flaeche = dyn("grund") { $0.grund }
    public static let flaecheTief = dyn("grundTief") { $0.grundTief }
    // Eingelassene Fläche in Karten (Code, Felder): am Tag Stein, am Abend eine Stufe tiefer.
    public static let einlage = dyn("einlage") { $0.dunkel ? $0.grundTief : $0.grund }
    public static let kopf = dyn("kopf") { $0.kopf }
    public static let karte = dyn("karte") { $0.karte }
    public static let karteHoch = dyn("karteHoch") { $0.karteHoch }
    public static let hover = dyn("hover") { $0.hover }
    public static let linie = dyn("linie") { $0.linie }
    public static let linieStark = dyn("linieStark") { $0.linieStark }
    public static let text = dyn("text") { $0.text }
    public static let leise = dyn("leise") { $0.leise }
    public static let dezent = dyn("dezent") { $0.dezent }
    public static let akzent = dyn("akzent") { $0.akzent }
    public static let akzentText = dyn("akzentText") { $0.akzentText }
    public static let warn = dyn("warn") { $0.warn }
    public static let schatten = dyn("schatten") { $0.schatten }
    // Schatten: liegende Karte, Karte unter dem Mauszeiger, wartende Karte, schwebende Fläche. Am Abend kräftiger.
    public static let schattenKarte = dyn("schattenKarte", { $0.schatten }, alpha: { CGFloat($0.schattenKarte) })
    public static let schattenHover = dyn("schattenHover", { $0.schatten }, alpha: { CGFloat($0.schattenKarte * 2.2) })
    public static let schattenHoch = dyn("schattenHoch", { $0.schatten }, alpha: { CGFloat($0.schattenKarte * 1.6) })
    public static let schattenSchwebe = dyn("schattenSchwebe", { $0.schatten }, alpha: { CGFloat($0.schattenSchwebe) })
    // Schleier hinter Suche und Einstellungen.
    public static let schleier = dyn("schleier", { $0.schatten }, alpha: { $0.dunkel ? 0.35 : 0.12 })
    // Inhaltsfläche links: Terminal, Chat, Log und das Feld darunter.
    public static let inhalt = dyn("inhalt") { $0.terminalGrund }
    // Code im Fließtext (Markdown), eine Stufe gegen die Inhaltsfläche abgesetzt.
    public static let code = dyn("code") { $0.dunkel ? $0.karteHoch : $0.grundTief }
    // Balken: ruhig im Akzent, ab 70 % Messing, ab 90 % Warnfarbe.
    static let balkenBlau = akzent
    static let balkenGelb = dyn("wartet") { $0.wartet }
    // Zarte Tönung einer Signalfarbe als Hintergrund: am Abend etwas kräftiger, damit sie auf dunklem Grund sichtbar bleibt.
    static func toenung(_ c: Color, _ staerke: Double = 1) -> Color {
        let basis = NSColor(c)
        return Color(nsColor: NSColor(name: nil) { a in
            var r = basis
            a.performAsCurrentDrawingAppearance { r = basis.usingColorSpace(.sRGB) ?? basis }
            let dunkel = Design.variante(a) == .abend
            return r.withAlphaComponent(r.alphaComponent * CGFloat((dunkel ? 0.16 : 0.10) * staerke))
        })
    }
}

// MARK: - Kopfleiste über dem Terminal

public struct KopfLeiste: View {
    @ObservedObject var s: Sitzung
    let sterne: StandardSterne
    public init(_ s: Sitzung, sterne: StandardSterne = .shared) {
        self.s = s
        self.sterne = sterne
    }

    public var body: some View {
        HStack(spacing: Abstand.s2) {
            // Zurück zu den Projekten.
            Button(action: { s.aktion?("uebersicht") }) {
                Image(systemName: "arrow.left")
                    .font(.system(size: 13, weight: .medium))
                    .foregroundColor(Farbe.leise)
                    .frame(width: 32, height: 32)
                    .flaeche()
            }
            .buttonStyle(.plain)
            .focusable(false)
            .help("Zurück")
            // Neue Session: das Fenster springt in die Projektansicht des Ordners und öffnet dort die Namensabfrage.
            PlusKnopf(hilfe: "Neue Session") { s.aktion?("neuesession") }

            // Name der Session als ruhiges Feld über die freie Breite: links bündig, die Knöpfe rechts daneben, keine Lücke.
            Button(action: kopieren) {
                // Name der Session, wenn Platz ist. Sonst hinten mit „…“ gekürzt. Ohne Namen die ID. Die ID steht im Tooltip.
                Text(s.kopiert ? "kopiert" : (s.sessionID.isEmpty ? "Agents" : (s.name.isEmpty ? s.sessionID : s.name)))
                    .font(s.name.isEmpty ? .system(size: 12, design: .monospaced) : .system(size: 13, weight: .semibold))
                    .foregroundColor(s.name.isEmpty ? Farbe.leise : Farbe.text)
                    .lineLimit(1).truncationMode(s.name.isEmpty ? .middle : .tail)
                    .frame(minWidth: 78, maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, 12).frame(height: 32)
                    .flaeche()
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .focusable(false)
            .help(s.sessionID)
            .padding(.trailing, Abstand.s1)

            // Dropdown: Berechtigungsmodus wählen. Der Knopf zeigt die Farbe des Modus als Punkt.
            // Haken: Wert der offenen Session, Klick auf die Zeile ändert nur sie. Stern: Standard für neue Sessions (StandardSterne).
            wahlKnopf(modusText, Auswahl.eintrag(Auswahl.modi, s.modus), warnung: istBypass) {
                Auswahl.zeigen(Auswahl.modi, aktuell: s.modus, stern: sterne.modus, sternAendern: { sterne.modusUmschalten($0) }) {
                    s.aktion?("modus:\($0)")
                }
            }
            // Alle Balken (Kontext, 5h, 7 Tage, Fable) stehen unten rechts über den Zeitblöcken (KontingentLeiste).

            // Dropdowns: Modell und Effort wählen. Der Mod der Session führt /model und /effort aus.
            if !s.modell.isEmpty {
                let m = Auswahl.eintrag(Auswahl.modelle, s.modell)
                wahlKnopf(s.modell, m) {
                    Auswahl.zeigen(Auswahl.modelle, aktuell: m?.wert ?? "", stern: sterne.modell, sternAendern: { sterne.modellUmschalten($0) }) {
                        s.aktion?("modell:\($0)")
                    }
                }
            }
            // Effort-Stern je Modell: das Dropdown zeigt den Stern für das Modell, das in der offenen Session läuft.
            if !s.effort.isEmpty {
                let mw = Auswahl.eintrag(Auswahl.modelle, s.modell)?.wert
                wahlKnopf(s.effort.capitalized, Auswahl.eintrag(Auswahl.efforts, s.effort)) {
                    Auswahl.zeigen(Auswahl.efforts, aktuell: s.effort, stern: mw.flatMap { sterne.effort[$0] },
                                   sternAendern: mw.map { m in { sterne.effortUmschalten($0, modell: m) } }) { s.aktion?("effort:\($0)") }
                }
            }
        }
        .padding(.horizontal, Abstand.s3)
        .frame(height: 48)
        .background(Farbe.kopf)
        .overlay(Rectangle().fill(Farbe.linie).frame(height: 1), alignment: .bottom)
        .foregroundColor(Farbe.text)
    }

    var istBypass: Bool { s.modus == "bypassPermissions" }
    var modusText: String {
        switch s.modus {
        case "bypassPermissions": return "Bypass"
        case "acceptEdits": return "Edits frei"
        case "plan": return "Plan"
        case "auto": return "Auto"
        case "dontAsk": return "Nie fragen"
        case "default": return "Nachfragen"
        default: return s.modus.isEmpty ? "–" : s.modus
        }
    }

    func wahlKnopf(_ t: String, _ e: Auswahl.Eintrag?, warnung: Bool = false, _ aktion: @escaping () -> Void) -> some View {
        chip(t, punkt: e?.farbe, warnung: warnung)
            .contentShape(Rectangle())
            .onTapGesture(perform: aktion)
    }

    // Ruhiger Knopf: Farbpunkt als Erkennung, Schrift in Tinte. Bypass bleibt als Warnung erkennbar: rote Schrift, zarte Tönung.
    func chip(_ t: String, punkt: Color?, warnung: Bool) -> some View {
        HStack(spacing: 7) {
            if let punkt { Signal(farbe: punkt) }
            Text(t).font(Schrift.zeile).foregroundColor(warnung ? Farbe.warn : Farbe.text)
            Image(systemName: "chevron.down").font(.system(size: 9, weight: .medium)).foregroundColor(warnung ? Farbe.warn.opacity(0.7) : Farbe.dezent)
        }
        .padding(.horizontal, 11).frame(height: 32)
        .flaeche(warnung ? Farbe.toenung(Farbe.warn) : Farbe.karte, rand: warnung ? Farbe.warn.opacity(0.4) : Farbe.linie)
        .fixedSize()
    }

    func kopieren() {
        guard !s.sessionID.isEmpty else { return }
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(s.sessionID, forType: .string)
        s.kopiert = true
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.2) { s.kopiert = false }
    }
}

// Messbalken: dünne Spur, ruhig im Akzent, ab 70 % Messing, ab 90 % Warnfarbe.
struct MessBalken: View {
    let prozent: Double
    var hoehe: CGFloat = 4
    var body: some View {
        GeometryReader { g in
            ZStack(alignment: .leading) {
                Capsule().fill(Farbe.linie)
                Capsule().fill(farbe).frame(width: max(prozent > 0 ? hoehe : 0, g.size.width * CGFloat(max(0, min(100, prozent)) / 100)))
            }
        }
        .frame(height: hoehe)
    }
    var farbe: Color { prozent >= 90 ? Farbe.warn : prozent >= 70 ? Farbe.balkenGelb : Farbe.balkenBlau }
}

// Eine Zeile im Balkenbereich unten rechts: Name, Balken, Prozent und der Rest (Reset, Prognose „reicht bis …“).
// Als Rasterzeile: Balken, Prozent und Rest stehen in allen Zeilen genau untereinander.
struct BalkenZeile: View {
    let b: Balken
    // Text der Statuszeile: „74 % · 260 min (reicht bis 13:10)“. Vorne das Prozent, dahinter der Rest.
    var teile: (prozent: String, rest: String) {
        guard b.prozent >= 0 else { return ("–", "") }
        guard let r = b.text.range(of: " · ") else { return (b.text, "") }
        return (String(b.text[..<r.lowerBound]), String(b.text[r.upperBound...]))
    }
    var body: some View {
        GridRow {
            Text(b.name).font(Schrift.kleinMittel).foregroundColor(Farbe.leise).lineLimit(1)
            // Feste Balkenbreite: der Rest (Reset, Prognose) bekommt den freien Platz und bleibt lesbar.
            MessBalken(prozent: b.prozent).frame(width: 80)
            Text(teile.prozent).font(Schrift.zahl).foregroundColor(Farbe.text).lineLimit(1)
                .gridColumnAlignment(.trailing)
            Text(teile.rest).font(Schrift.klein.monospacedDigit()).foregroundColor(Farbe.leise).lineLimit(1)
                .truncationMode(.tail)
        }
        .frame(height: 18)
    }
}

// MARK: - Panel mit den 6 Blöcken

public struct PanelAnsicht: View {
    @ObservedObject var s: Sitzung
    public init(_ s: Sitzung) { self.s = s }

    public var body: some View {
        ScrollView(.vertical) {
            VStack(spacing: 10) {
                ForEach(s.bloecke) { b in BlockAnsicht(s: s, b: b) }
            }
            .padding(Abstand.s3)
        }
        .background(Farbe.flaeche)
    }
}

// Block als Karte: zarter Kopfstreifen in der Blockfarbe, farbige Kante am Titel. Punkte durch Haarlinien getrennt.
struct BlockAnsicht: View {
    @ObservedObject var s: Sitzung
    let b: Block

    var farbe: Color { Farbe.block[b.c] ?? Farbe.leise }
    var offen: Bool { s.aufgeklappt.contains(b.c) && !b.punkte.isEmpty }
    var unerledigt: Int { b.punkte.filter { s.rueck.haken[$0.k] == nil }.count }

    var body: some View {
        VStack(spacing: 0) {
            Button(action: { s.umklappen(b.c) }) {
                HStack(spacing: 10) {
                    RoundedRectangle(cornerRadius: 1.5).fill(farbe).frame(width: 3, height: 14)
                    Text(b.titel).font(Schrift.kopf).foregroundColor(Farbe.text)
                    Spacer()
                    if !b.punkte.isEmpty {
                        Text("\(unerledigt)/\(b.punkte.count)")
                            .font(Schrift.zahl)
                            .foregroundColor(unerledigt > 0 ? Farbe.leise : Farbe.dezent)
                        Image(systemName: offen ? "chevron.up" : "chevron.down")
                            .font(.system(size: 10, weight: .medium)).foregroundColor(Farbe.dezent)
                            .frame(width: 12)
                    }
                }
                .padding(.horizontal, 14)
                .frame(height: 40)
                .background(Farbe.toenung(farbe, offen ? 0.6 : 0.35))
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .focusable(false)
            .disabled(b.punkte.isEmpty)

            if offen {
                VStack(spacing: 0) {
                    ForEach(Array(b.punkte.enumerated()), id: \.element.id) { i, p in
                        if i > 0 { Rectangle().fill(Farbe.linie).frame(height: 1) }
                        PunktKarte(s: s, p: p, c: b.c, nr: i + 1, farbe: farbe)
                    }
                }
                .overlay(Rectangle().fill(Farbe.linie).frame(height: 1), alignment: .top)
            }
        }
        .flaeche(Farbe.karte, radius: Radius.gross)
        .kartenSchatten()
        .opacity(b.punkte.isEmpty ? 0.6 : 1)
    }
}

struct PunktKarte: View {
    @ObservedObject var s: Sitzung
    let p: Punkt
    let c: String
    let nr: Int
    let farbe: Color

    var stand: String? { s.rueck.haken[p.k] }
    var gewaehlt: Bool { s.wahl == p.k }
    var antwort: String { s.rueck.antworten[p.k] ?? "" }
    var knoepfe: [Knopf] { Bloecke.knoepfe(c, p) }
    // Optionen stehen als Knöpfe da, ihre Detailzeilen nicht noch einmal als Text.
    var details: [String] { c == "1" && !p.optionen.isEmpty ? p.ohneOptionen : p.d }
    // Ist die Antwort genau ein Schnell-Knopf, zeigt der Knopf sie. Das Feld kommt bei eigenem Text.
    var feldZeigen: Bool {
        if gewaehlt { return true }
        let a = antwort.trimmingCharacters(in: .whitespacesAndNewlines)
        return !a.isEmpty && !knoepfe.contains { !$0.feld && $0.antwort == a }
    }

    func knopfDruck(_ kn: Knopf) {
        // Ein Feld mit Tastatur gibt sie ans Terminal zurück: sonst schreibt der nächste Tastendruck den alten Text zurück.
        if !kn.feld, let w = NSApp.keyWindow, w.firstResponder is AntwortText {
            NotificationCenter.default.post(name: .leitstandFokusTerminal, object: w)
        }
        s.knopf(p.k, kn, knoepfe)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Button(action: { s.klick(p.k) }) {
                HStack(alignment: .top, spacing: 10) {
                    Image(systemName: stand == nil ? "square" : "checkmark.square.fill")
                        .font(.system(size: 15, weight: .light))
                        .foregroundColor(stand == nil ? Farbe.linieStark : (stand == "gesendet" ? Farbe.dezent : Farbe.akzent))
                        .padding(.top, 1)
                    VStack(alignment: .leading, spacing: 3) {
                        Text("\(nr). \(p.t)")
                            .font(Schrift.zeile)
                            .foregroundColor(Farbe.text)
                            .fixedSize(horizontal: false, vertical: true)
                        ForEach(Array(details.enumerated()), id: \.offset) { _, d in
                            Text(d).font(Schrift.klein).foregroundColor(Farbe.leise)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                    }
                    Spacer(minLength: 0)
                    if let st = stand {
                        let gesendet = st == "gesendet"
                        Text(gesendet ? "gesendet" : "Entwurf")
                            .font(.system(size: 10.5, weight: .medium))
                            .foregroundColor(gesendet ? Farbe.dezent : Farbe.balkenGelb)
                            .padding(.horizontal, gesendet ? 0 : 7).padding(.vertical, 2)
                            .background(gesendet ? Color.clear : Farbe.toenung(Farbe.balkenGelb, 1.2))
                            .clipShape(Capsule())
                    }
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .focusable(false)

            if !knoepfe.isEmpty {
                let an = s.gewaehlt(p.k, knoepfe)
                let reihe = ForEach(knoepfe) { kn in
                    SchnellKnopf(s: s, id: p.k + "|" + kn.titel, titel: kn.titel, an: an == kn, farbe: farbe, c: c) { knopfDruck(kn) }
                }
                Group {
                    // Optionen untereinander (lange Texte), sonst nebeneinander.
                    if c == "1" { VStack(alignment: .leading, spacing: 6) { reihe } } else { HStack(spacing: 6) { reihe } }
                }
                .padding(.leading, 25)
            }

            if feldZeigen {
                AntwortFeld(text: Binding(get: { antwort }, set: { s.antwort(p.k, $0) }), fokus: gewaehlt)
                    .padding(.leading, 25)
            }
        }
        .padding(.horizontal, 14).padding(.vertical, 11)
        .frame(maxWidth: .infinity, alignment: .leading)
        // Entwurf: zarte Tönung und feine Kante in der Blockfarbe.
        .background(stand == "an" ? Farbe.toenung(farbe, 0.45) : Color.clear)
        .overlay(alignment: .leading) { if stand == "an" { Rectangle().fill(farbe).frame(width: 2) } }
        .opacity(stand == "gesendet" ? 0.6 : 1)
    }
}

// Kleiner ruhiger Knopf. Gewählt: Haken und Kontur in der Blockfarbe, zarte Tönung.
struct SchnellKnopf: View {
    @ObservedObject var s: Sitzung
    let id: String
    let titel: String
    let an: Bool
    let farbe: Color
    let c: String
    let aktion: () -> Void
    var drueber: Bool { s.knopfHover == id }

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 6) {
            if an { Image(systemName: "checkmark").font(.system(size: 9, weight: .semibold)).foregroundColor(farbe) }
            Text(titel)
                .font(.system(size: 12, weight: .medium))
                .foregroundColor(an ? Farbe.text : Farbe.leise)
                .multilineTextAlignment(.leading)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(.horizontal, 10).padding(.vertical, 5)
        .frame(minHeight: 26)
        .background(an ? Farbe.toenung(farbe, 1.3) : (drueber ? Farbe.hover : Farbe.karte))
        .overlay(
            RoundedRectangle(cornerRadius: Radius.klein)
                .strokeBorder(an ? farbe.opacity(0.75) : (drueber ? Farbe.linieStark : Farbe.linie), lineWidth: 1)
        )
        .clipShape(RoundedRectangle(cornerRadius: Radius.klein))
        .contentShape(Rectangle())
        .onTapGesture(perform: aktion)
        .onHover { drin in s.knopfHover = drin ? id : (s.knopfHover == id ? nil : s.knopfHover) }
        .focusable(false)
    }
}

// Antwortfeld als echtes mehrzeiliges Textfeld (NSTextView): der ganze Text ist sichtbar, das Feld wächst mit.
// Cmd+Rechts springt ans Zeilenende, Cmd+Runter ans Textende. Enter schließt ab, Shift+Enter macht eine neue Zeile.
final class AntwortText: NSTextView {
    // Rand als Layerfarbe. Layer zeichnen keine dynamischen Farben, darum bei jedem Wechsel hell/dunkel neu setzen.
    var rand: NSColor? { didSet { randSetzen() } }
    func randSetzen() { if let rand { layer?.borderColor = Design.cg(rand, effectiveAppearance) } }
    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        randSetzen()
    }
    override var intrinsicContentSize: NSSize { NSSize(width: NSView.noIntrinsicMetric, height: hoehe(fuer: bounds.width)) }

    // Höhe für eine Breite, unabhängig vom Zustand des Textcontainers gemessen (SwiftUI fragt mit vielen Breiten).
    func hoehe(fuer breite: CGFloat) -> CGFloat {
        let innen = breite - 2 * textContainerInset.width - 2 * (textContainer?.lineFragmentPadding ?? 0)
        guard innen > 20 else { return 30 }
        let f = font ?? .systemFont(ofSize: 13)
        let probe = string.isEmpty || string.hasSuffix("\n") ? string + " " : string
        let r = (probe as NSString).boundingRect(
            with: NSSize(width: innen, height: .greatestFiniteMagnitude),
            options: [.usesLineFragmentOrigin, .usesFontLeading], attributes: [.font: f])
        return max(30, ceil(r.height) + 2 * textContainerInset.height + 2)
    }
}

struct AntwortFeld: NSViewRepresentable {
    @Binding var text: String
    let fokus: Bool

    func makeCoordinator() -> Koordinator { Koordinator(self) }

    func makeNSView(context: Context) -> AntwortText {
        let t = AntwortText(frame: NSRect(x: 0, y: 0, width: 200, height: 30))
        t.string = text
        t.isRichText = false
        t.allowsUndo = true
        t.font = .systemFont(ofSize: 13)
        t.textColor = NSColor(Farbe.text)
        t.backgroundColor = NSColor(Farbe.karte)
        t.insertionPointColor = NSColor(Farbe.akzent)
        t.textContainerInset = NSSize(width: 6, height: 7)
        t.textContainer?.widthTracksTextView = true
        t.textContainer?.lineFragmentPadding = 2
        t.isVerticallyResizable = false
        t.isHorizontallyResizable = false
        t.isAutomaticQuoteSubstitutionEnabled = false
        t.isAutomaticDashSubstitutionEnabled = false
        t.wantsLayer = true
        t.layer?.cornerRadius = Radius.klein
        t.layer?.borderWidth = 1
        t.rand = Design.farbe("antwortRand", { $0.akzent }, alpha: { _ in 0.8 })
        t.delegate = context.coordinator
        context.coordinator.getippt = text
        context.coordinator.fokusVorher = fokus
        if fokus { fokussieren(t) }
        return t
    }

    func fokussieren(_ t: AntwortText) {
        DispatchQueue.main.async {
            t.window?.makeFirstResponder(t)
            t.setSelectedRange(NSRange(location: (t.string as NSString).length, length: 0))
        }
    }

    func updateNSView(_ t: AntwortText, context: Context) {
        let k = context.coordinator
        k.eltern = self
        // Änderung von außen (Schnell-Knopf) gilt auch, während das Feld die Tastatur hat. Getippter Text kommt als `getippt` zurück.
        if t.string != text, t.window?.firstResponder !== t || text != k.getippt {
            t.string = text
            k.getippt = text
            t.setSelectedRange(NSRange(location: (text as NSString).length, length: 0))
            t.invalidateIntrinsicContentSize()
        }
        // Erneuter Klick auf einen Punkt mit stehendem Feld: Tastatur wieder hinein.
        if fokus, !k.fokusVorher { fokussieren(t) }
        k.fokusVorher = fokus
    }

    func sizeThatFits(_ vorschlag: ProposedViewSize, nsView t: AntwortText, context: Context) -> CGSize? {
        let b = vorschlag.width ?? 240
        return CGSize(width: b, height: t.hoehe(fuer: b))
    }

    final class Koordinator: NSObject, NSTextViewDelegate {
        var eltern: AntwortFeld
        var getippt = ""
        var fokusVorher = false
        init(_ e: AntwortFeld) { eltern = e }

        func textDidChange(_ n: Notification) {
            if let t = n.object as? NSTextView {
                getippt = t.string
                eltern.text = t.string
                t.invalidateIntrinsicContentSize()
            }
        }

        // Enter beendet die Antwort und gibt die Tastatur zurück ans Terminal. Shift+Enter bleibt ein Zeilenumbruch.
        func textView(_ t: NSTextView, doCommandBy sel: Selector) -> Bool {
            guard sel == #selector(NSResponder.insertNewline(_:)) else { return false }
            if NSApp.currentEvent?.modifierFlags.contains(.shift) == true {
                t.insertNewlineIgnoringFieldEditor(nil)
                return true
            }
            NotificationCenter.default.post(name: .leitstandFokusTerminal, object: t.window)
            return true
        }
    }
}

public extension Notification.Name {
    static let leitstandFokusTerminal = Notification.Name("leitstand.fokus.terminal")
    static let leitstandNeuerOrdner = Notification.Name("leitstand.neuer.ordner")
}

// MARK: - Kontingent unten rechts

// Alle Balken über den Zeitblöcken: Kontext, 5h, 7 Tage, Fable. Je Balken eine Rasterzeile über die volle Panelbreite
// mit Prozent, Reset und Prognose „reicht bis …“ (Kontingent.swift). Die Kopfleiste trägt keine Balken mehr.
public struct KontingentLeiste: View {
    @ObservedObject var s: Sitzung
    public init(_ s: Sitzung) { self.s = s }

    public var body: some View {
        Grid(alignment: .leading, horizontalSpacing: 10, verticalSpacing: 6) {
            ForEach(Array(s.balken.enumerated()), id: \.offset) { _, b in BalkenZeile(b: b) }
        }
        .padding(.horizontal, Abstand.s4).padding(.vertical, 12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Farbe.kopf)
        .overlay(Rectangle().fill(Farbe.linie).frame(height: 1), alignment: .top)
    }
}

// MARK: - Zeitblöcke unten rechts

// Aktiv und Claude als dd:hh:mm:ss, mit „Sekunden anzeigen“ aus als dd:hh:mm.
public struct FussLeiste: View {
    @ObservedObject var s: Sitzung
    @ObservedObject var uhr: SitzungsUhr
    @ObservedObject var einst: AppEinstellungen
    public init(_ s: Sitzung, einstellungen: AppEinstellungen = .shared) {
        self.s = s
        uhr = s.uhr
        einst = einstellungen
    }

    public var body: some View {
        let sek = einst.sekundenAnzeigen
        let c = uhr.claude
        HStack(spacing: 0) {
            zelle("Start", s.start.map(Zeit.wann) ?? "–")
            zelle("Ende", s.laeuft ? "läuft" : (s.ende.map(Zeit.wann) ?? "–"))
            zelle("Aktiv", Zeit.dauer(sekunden: uhr.aktivSek, mitSekunden: sek))
            // Nur diese Zelle hängt am Takt: Sie zählt weiter, solange Claude arbeitet.
            TimelineView(ClaudeTakt(anker: c.anker, schritt: sek ? 1 : 60)) { t in
                zelle("Claude", Zeit.dauer(sekunden: c.anzeige(jetzt: t.date.timeIntervalSince1970), mitSekunden: sek), letzte: true)
            }
        }
        .frame(height: 48)
        .background(Farbe.kopf)
        .overlay(Rectangle().fill(Farbe.linie).frame(height: 1), alignment: .top)
    }

    func zelle(_ name: String, _ wert: String, letzte: Bool = false) -> some View {
        VStack(spacing: 4) {
            Etikett(name)
            // Abstand zur Trennlinie: Lange Werte (dd:hh:mm:ss) schrumpfen lieber etwas, als an den Nachbarn zu stoßen.
            Text(wert).font(Schrift.zahlGross).foregroundColor(Farbe.text)
                .lineLimit(1).minimumScaleFactor(0.8).padding(.horizontal, 3)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .overlay(Rectangle().fill(letzte ? Color.clear : Farbe.linie).frame(width: 1).padding(.vertical, 12), alignment: .trailing)
    }
}

// Rechte Spalte: oben die Leiste mit der Glühbirne, darunter das Panel, unten Kontingent und Zeitblöcke neben der Eingabe.
public struct RechteSpalte: View {
    @ObservedObject var s: Sitzung
    let p: Projekte?
    public init(_ s: Sitzung, _ p: Projekte? = nil) {
        self.s = s
        self.p = p
    }
    public var body: some View {
        VStack(spacing: 0) {
            if let p {
                HStack {
                    Spacer()
                    Gluehbirne(p)
                }
                .padding(.horizontal, Abstand.s3)
                .frame(height: 48)
                .background(Farbe.kopf)
                .overlay(Rectangle().fill(Farbe.linie).frame(height: 1), alignment: .bottom)
            }
            PanelAnsicht(s)
            KontingentLeiste(s)
            FussLeiste(s)
        }
        .overlay(Rectangle().fill(Farbe.linie).frame(width: 1), alignment: .leading)
    }
}

// Eigenes Dropdown (kein macOS-Menü): randloses Fenster unter dem Mauszeiger. Jeder Eintrag trägt seine Farbe als Punkt.
// Rechts in der Zeile: Haken = Wert der offenen Session, Stern = Standard für neue Sessions (nur mit sternAendern).
final class AuswahlZustand: ObservableObject {
    @Published var hover: String? = nil
    @Published var stern: String? = nil
    // Klick auf einen Stern: setzt oder nimmt den Standard, liefert den Stern danach. nil: Liste ohne Sterne.
    var sternAendern: ((String) -> String?)? = nil
}

struct AuswahlListe: View {
    let eintraege: [Auswahl.Eintrag]
    let aktuell: String
    let wahl: (String) -> Void
    @ObservedObject var z: AuswahlZustand

    var body: some View {
        VStack(spacing: 3) {
            ForEach(eintraege, id: \.wert) { e in
                let an = e.wert == aktuell
                HStack(spacing: 9) {
                    Signal(farbe: e.farbe, d: 8)
                    Text(e.titel).font(.system(size: 13, weight: an ? .medium : .regular))
                    Spacer(minLength: 12)
                    Image(systemName: "checkmark").font(.system(size: 11, weight: .semibold)).foregroundColor(Farbe.akzent).opacity(an ? 1 : 0)
                    if let aendern = z.sternAendern {
                        // Eigene Klickfläche: der Stern ändert nur den Standard, nie die offene Session. Gesetzt: Messington.
                        let gesetzt = z.stern == e.wert
                        Image(systemName: gesetzt ? "star.fill" : "star")
                            .font(.system(size: 11, weight: .regular))
                            .foregroundColor(gesetzt ? Farbe.balkenGelb : Farbe.dezent)
                            .opacity(gesetzt || z.hover == e.wert ? 1 : 0.6)
                            .frame(width: 24, height: 24)
                            .contentShape(Rectangle())
                            .onTapGesture { z.stern = aendern(e.wert) }
                            .help("Standard für neue Sessions")
                    }
                }
                .foregroundColor(Farbe.text)
                .padding(.leading, 10).padding(.trailing, z.sternAendern == nil ? 10 : 4).frame(height: 32)
                .background(z.hover == e.wert ? Farbe.hover : (an ? Farbe.toenung(Farbe.akzent, 0.6) : Color.clear))
                .clipShape(RoundedRectangle(cornerRadius: Radius.klein))
                .contentShape(Rectangle())
                .onTapGesture { wahl(e.wert) }
                .onHover { drin in z.hover = drin ? e.wert : (z.hover == e.wert ? nil : z.hover) }
            }
        }
        .padding(6)
        .background(Farbe.karteHoch)
        .overlay(RoundedRectangle(cornerRadius: 10).strokeBorder(Farbe.linie))
        .clipShape(RoundedRectangle(cornerRadius: 10))
    }
}

public final class Auswahl: NSObject {
    public struct Eintrag {
        public let wert: String
        public let titel: String
        public let farbe: Color
        public let weiss: Bool   // früher: weiße Schrift auf kräftiger Farbe. Heute steht die Farbe nur als Punkt.
    }
    // Farbe je Eintrag dynamisch aus den Tokens (Liste: modelle, efforts oder modi).
    static func e(_ w: String, _ t: String, _ liste: @escaping (Tokens) -> [String: UInt32], _ weiss: Bool = true) -> Eintrag {
        Eintrag(wert: w, titel: t, farbe: Farbe.dyn("wahl." + w) { liste($0)[w] ?? $0.dezent }, weiss: weiss)
    }
    // Erkennungsfarben aus den Tokens: Fable magenta, Opus orange, Sonnet blau, Haiku grün.
    public static let modelle: [Eintrag] = [
        e("fable", "Fable 5.2", \.modelle), e("opus", "Opus 5.5", \.modelle), e("sonnet", "Sonnet 5.5", \.modelle), e("haiku", "Haiku 5.5", \.modelle),
    ]
    // Effort: grün, cyan, orange, rot, dunkelrot. Je höher, desto wärmer und dunkler.
    public static let efforts: [Eintrag] = [
        e("low", "Low", \.efforts, false), e("medium", "Medium", \.efforts, false), e("high", "High", \.efforts, false),
        e("xhigh", "XHigh", \.efforts), e("max", "Max", \.efforts),
    ]
    // Modus: Nachfragen grau, Edits frei violett, Plan petrol, Auto gelb, Bypass rot.
    public static let modi: [Eintrag] = [
        e("default", "Nachfragen", \.modi, false), e("acceptEdits", "Edits frei", \.modi), e("plan", "Plan", \.modi),
        e("auto", "Auto", \.modi, false), e("bypassPermissions", "Bypass", \.modi),
    ]

    // Eintrag zum aktuellen Wert: seine Farbe trägt auch der Knopf in der Kopfleiste.
    public static func eintrag(_ liste: [Eintrag], _ wert: String) -> Eintrag? {
        let w = wert.lowercased()
        return liste.first { $0.wert.lowercased() == w } ?? liste.first { w.contains($0.wert.lowercased()) }
    }

    static var panel: NSPanel?
    static var nachOben = false
    static var waechter: Any?
    static var beobachter: NSObjectProtocol?

    // stern: Standard für neue Sessions, sternAendern: Klick auf einen Stern (nil: ohne Sterne). Das Fenster bleibt dabei offen.
    public static func zeigen(_ eintraege: [Eintrag], aktuell: String, stern: String? = nil, sternAendern: ((String) -> String?)? = nil,
                              _ wahl: @escaping (String) -> Void) {
        let liste = AuswahlListe(eintraege: eintraege, aktuell: aktuell, wahl: { w in
            schliessen()
            wahl(w)
        }, z: zustand(stern: stern, sternAendern: sternAendern))
        // Mit Stern etwas breiter: Haken und Stern stehen nebeneinander.
        panelZeigen(AnyView(liste), breite: sternAendern == nil ? 190 : 214, hoehe: CGFloat(eintraege.count) * 35 + 9)
    }

    static func zustand(stern: String?, sternAendern: ((String) -> String?)?) -> AuswahlZustand {
        let z = AuswahlZustand()
        z.stern = stern
        z.sternAendern = sternAendern
        return z
    }

    // Beliebige Ansicht als randloses Fenster unter dem Mauszeiger. Klick daneben oder Esc schließt es.
    public static func panelZeigen(_ ansicht: AnyView, breite: CGFloat, hoehe: CGFloat, nachLinks: Bool = false, amZeiger: Bool = false) {
        schliessen()
        let p = NSPanel(
            contentRect: NSRect(x: 0, y: 0, width: breite, height: hoehe),
            styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        p.isOpaque = false
        p.backgroundColor = .clear
        p.hasShadow = true
        p.level = .popUpMenu
        p.appearance = Design.erscheinung
        let h = NSHostingView(rootView: AnyView(ansicht.frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)))
        h.autoresizingMask = [.width, .height]
        p.contentView = h
        let m = NSEvent.mouseLocation
        // Menü am Zeiger: in der unteren Bildschirmhälfte über dem Zeiger, sonst darunter. Immer ganz auf dem Bildschirm.
        nachOben = amZeiger && zeigerUnten()
        let o = amZeiger ? NSPoint(x: m.x, y: nachOben ? m.y : m.y - hoehe) : NSPoint(x: nachLinks ? m.x - breite + 28 : m.x - 28, y: m.y - hoehe - 16)
        p.setFrame(einpassen(NSRect(origin: o, size: NSSize(width: breite, height: hoehe))), display: false)
        p.orderFront(nil)
        panel = p
        waechter = NSEvent.addLocalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown, .keyDown]) { e in
            if e.type == .keyDown {
                schliessen()
                return e.keyCode == 53 ? nil : e
            }
            if e.window !== panel { schliessen() }
            return e
        }
        beobachter = NotificationCenter.default.addObserver(
            forName: NSApplication.didResignActiveNotification, object: nil, queue: .main) { _ in schliessen() }
    }

    // Fenstergröße ändern (Untermenü klappt nach rechts auf). Über dem Zeiger bleibt die untere Kante stehen, sonst die obere.
    public static func groesse(breite: CGFloat, hoehe: CGFloat) {
        guard let p = panel else { return }
        let f = p.frame
        let neu = einpassen(NSRect(x: f.minX, y: nachOben ? f.minY : f.maxY - hoehe, width: breite, height: hoehe))
        p.setFrame(neu, display: true)
        if let v = p.contentView as? NSHostingView<AnyView> { v.frame = NSRect(x: 0, y: 0, width: neu.width, height: neu.height) }
    }

    // Steht der Mauszeiger in der unteren Hälfte seines Bildschirms?
    public static func zeigerUnten() -> Bool {
        let m = NSEvent.mouseLocation
        guard let s = bildschirm(m) else { return false }
        return m.y < s.visibleFrame.midY
    }

    static func bildschirm(_ m: NSPoint) -> NSScreen? {
        NSScreen.screens.first { NSMouseInRect(m, $0.frame, false) } ?? NSScreen.main
    }

    // Rechteck vollständig auf den sichtbaren Bereich des Bildschirms schieben, höchstens so groß wie dieser.
    static func einpassen(_ r: NSRect) -> NSRect {
        guard let s = bildschirm(NSEvent.mouseLocation)?.visibleFrame else { return r }
        return einpassen(r, in: s)
    }

    public static func einpassen(_ r: NSRect, in s: NSRect) -> NSRect {
        var n = r
        n.size.width = min(n.width, s.width)
        n.size.height = min(n.height, s.height)
        n.origin.x = min(max(n.minX, s.minX), s.maxX - n.width)
        n.origin.y = min(max(n.minY, s.minY), s.maxY - n.height)
        return n
    }

    // Nur für die Bildprüfung: die Liste ohne Fenster. sterne: mit Sternspalte, stern: der gefüllte.
    public static func vorschau(_ eintraege: [Eintrag], aktuell: String, sterne: Bool = false, stern: String? = nil) -> AnyView {
        AnyView(AuswahlListe(eintraege: eintraege, aktuell: aktuell, wahl: { _ in },
                             z: zustand(stern: stern, sternAendern: sterne ? { _ in stern } : nil)))
    }

    public static func schliessen() {
        if let w = waechter { NSEvent.removeMonitor(w) }
        if let b = beobachter { NotificationCenter.default.removeObserver(b) }
        waechter = nil
        beobachter = nil
        panel?.orderOut(nil)
        panel = nil
    }
}
