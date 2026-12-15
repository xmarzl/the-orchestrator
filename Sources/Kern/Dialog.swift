import AppKit
import Combine
import SwiftUI

// Claudes Auswahldialoge im Terminal („Do you want to proceed? ❯ 1. Yes  2. No“) als eigene Karte.
// Der Leser arbeitet nur auf den Bildschirmzeilen. Ein Klick schickt dieselbe Taste, die man im Terminal drücken würde.
public struct TerminalDialog: Equatable {
    public struct Zeile: Equatable {
        public var text: String
        public var code: Bool
    }
    public struct Option: Equatable {
        public var nr: Int?          // Ziffer vor der Option, sonst Auswahl per Pfeiltasten
        public var text: String
        public var index: Int
    }
    public var titel = ""
    public var zeilen: [Zeile] = []
    public var frage = ""
    public var optionen: [Option] = []
    public var markiert = 0          // Option mit ❯
    public var abbrechbar = false

    public var signatur: String { ([titel, frage] + optionen.map(\.text)).joined(separator: "|") }

    static let nummer = try! NSRegularExpression(pattern: "^(\\s*)(?:❯\\s*)?(\\d{1,2})\\.\\s+(\\S.*)$")

    static func istRand(_ s: String) -> Bool {
        s.filter { $0 == "─" }.count >= 20
    }
    static func istStrich(_ s: String) -> Bool {
        let t = s.trimmingCharacters(in: .whitespaces)
        return t.count >= 10 && t.allSatisfy { $0 == "╌" || $0 == "┄" || $0 == "-" }
    }
    static func istFuss(_ s: String) -> Bool {
        let t = s.lowercased()
        return t.contains("esc to") || t.contains("enter to") || t.contains("to navigate") || t.contains("to cancel")
    }

    // Spalte, an der der Text einer Option beginnt (nach ❯ und Leerzeichen).
    static func textSpalte(_ s: String) -> Int {
        var i = 0
        for c in s {
            if c == " " || c == "❯" || c == ">" { i += 1 } else { break }
        }
        return i
    }

    public static func lesen(_ alle: [String]) -> TerminalDialog? {
        // Leere Zellen liefert das Terminal als Nullzeichen.
        var z = alle.map { $0.replacingOccurrences(of: "\u{0}", with: " ").replacingOccurrences(of: "\u{00A0}", with: " ") }
        // Von unten: Leerzeilen, Rand mit Session-Namen und Fußzeile überspringen.
        var unten = z.count - 1
        var abbrechbar = false
        while unten >= 0 {
            let s = z[unten].trimmingCharacters(in: .whitespaces)
            if s.isEmpty || istRand(s) { unten -= 1; continue }
            if istFuss(s) { abbrechbar = abbrechbar || s.lowercased().contains("esc"); unten -= 1; continue }
            break
        }
        guard unten > 0 else { return nil }
        z = Array(z[0...unten])

        // Optionen mit Ziffern: zusammenhängender Block von unten nach oben, Folgezeilen dürfen dazwischen stehen.
        var optionen: [(zeile: Int, nr: Int?, text: String, markiert: Bool)] = []
        var r = z.count - 1
        var anhang = ""
        func istOption(_ s: String) -> Bool { nummer.firstMatch(in: s, range: NSRange(location: 0, length: (s as NSString).length)) != nil }
        while r >= 0, z.count - r <= 30 {
            let s = z[r]
            let ns = s as NSString
            if let m = nummer.firstMatch(in: s, range: NSRange(location: 0, length: ns.length)) {
                let nr = Int(ns.substring(with: m.range(at: 2))) ?? 0
                var text = ns.substring(with: m.range(at: 3)).trimmingCharacters(in: .whitespaces)
                if !anhang.isEmpty { text += " " + anhang; anhang = "" }
                optionen.insert((r, nr, text, s.contains("❯")), at: 0)
                r -= 1
                continue
            }
            // Folgezeile einer langen Option: eingerückt, darüber steht eine Option.
            let t = s.trimmingCharacters(in: .whitespaces)
            if !t.isEmpty, textSpalte(s) >= 3, !istRand(s), !istStrich(s), r > 0, istOption(z[r - 1]) {
                anhang = anhang.isEmpty ? t : t + " " + anhang
                r -= 1
                continue
            }
            if optionen.isEmpty, s.trimmingCharacters(in: .whitespaces).isEmpty { r -= 1; continue }
            break
        }
        let nummern = optionen.compactMap(\.nr)
        let gueltig = optionen.count >= 2 && optionen.count <= 9 && nummern == Array(1...optionen.count)
        if !gueltig {
            optionen = []
            // Ohne Ziffern: Zeile mit ❯ und gleich eingerückte Nachbarn (z. B. „❯ No, exit“ / „  Yes, I trust this folder“).
            guard let m = z.lastIndex(where: { $0.trimmingCharacters(in: .whitespaces).hasPrefix("❯") }), z.count - m <= 12 else { return nil }
            let sp = textSpalte(z[m])
            var a = m
            while a - 1 >= 0, textSpalte(z[a - 1]) == sp, !z[a - 1].trimmingCharacters(in: .whitespaces).isEmpty { a -= 1 }
            var b = m
            while b + 1 < z.count, textSpalte(z[b + 1]) == sp, !z[b + 1].trimmingCharacters(in: .whitespaces).isEmpty { b += 1 }
            guard b - a + 1 >= 2, b - a + 1 <= 9 else { return nil }
            for i in a...b {
                optionen.append((i, nil, z[i].trimmingCharacters(in: .whitespaces).replacingOccurrences(of: "❯", with: "").trimmingCharacters(in: .whitespaces), i == m))
            }
            r = a - 1
        }
        guard let erste = optionen.first?.zeile else { return nil }

        var d = TerminalDialog()
        d.abbrechbar = abbrechbar
        d.optionen = optionen.enumerated().map { Option(nr: $0.element.nr, text: $0.element.text, index: $0.offset) }
        d.markiert = optionen.firstIndex(where: \.markiert) ?? 0

        // Frage: erste Textzeile über den Optionen.
        var o = erste - 1
        while o >= 0, z[o].trimmingCharacters(in: .whitespaces).isEmpty { o -= 1 }
        if o >= 0, z[o].trimmingCharacters(in: .whitespaces).hasSuffix("?") {
            d.frage = z[o].trimmingCharacters(in: .whitespaces)
            o -= 1
        }
        // Inhalt bis zum oberen Rand des Dialogs. Zwischen zwei gestrichelten Linien steht ein Befehl.
        var inhalt: [Zeile] = []
        var imCode = false
        while o >= 0, erste - o <= 40, !istRand(z[o]) {
            let s = z[o]
            if istStrich(s) { imCode.toggle(); o -= 1; continue }
            var t = s.trimmingCharacters(in: .whitespaces)
            if t.hasPrefix("│") || t.hasPrefix("|") { t = String(t.dropFirst()).trimmingCharacters(in: .whitespaces) }
            if !t.isEmpty { inhalt.insert(Zeile(text: t, code: imCode), at: 0) }
            o -= 1
        }
        // Kein oberer Rand gefunden: kein Dialog von Claude, sondern etwa eine nummerierte Liste im Text.
        guard o >= 0, istRand(z[o]) else { return nil }
        if let t = inhalt.first, !t.code {
            d.titel = t.text
            inhalt.removeFirst()
        }
        d.zeilen = inhalt
        return d
    }

    // Tasten für eine Option: Ziffer, sonst Pfeiltasten bis zur Option und Enter.
    public func tasten(_ o: Option) -> String {
        if let nr = o.nr { return "\(nr)" }
        let schritte = o.index - markiert
        let pfeil = schritte > 0 ? "\u{1b}[B" : "\u{1b}[A"
        return String(repeating: pfeil, count: abs(schritte)) + "\r"
    }
}

@MainActor
public final class DialogZustand: ObservableObject {
    @Published public private(set) var dialog: TerminalDialog?
    @Published var hoehe: CGFloat = 0
    @Published var hover: Int? = nil
    var ausgeblendet: String? = nil          // „Im Terminal“: diesen Dialog nicht mehr als Karte zeigen
    var gesendet: String? = nil              // nach dem Klick bis zum nächsten Dialog keine Karte
    public var senden: ((String) -> Void)?
    public var imTerminal: (() -> Void)?
    var beobachter: [AnyCancellable] = []

    public init() {}

    public func zeigen(_ d: TerminalDialog?) {
        guard let d else {
            ausgeblendet = nil
            gesendet = nil
            if dialog != nil { dialog = nil }
            return
        }
        let neu: TerminalDialog? = d.signatur == ausgeblendet || d.signatur == gesendet ? nil : d
        if neu != dialog { dialog = neu }
    }

    public func waehlen(_ o: TerminalDialog.Option) {
        guard let d = dialog else { return }
        gesendet = d.signatur
        dialog = nil
        senden?(d.tasten(o))
    }

    public func abbrechen() {
        guard let d = dialog else { return }
        gesendet = d.signatur
        dialog = nil
        senden?("\u{1b}")
    }

    public func terminal() {
        guard let d = dialog else { return }
        ausgeblendet = d.signatur
        dialog = nil
        imTerminal?()
    }

    public func flaeche() -> NSView {
        let h = Huelle(rootView: DialogKarte(self))
        h.sizingOptions = []
        h.translatesAutoresizingMaskIntoConstraints = false
        h.isHidden = dialog == nil
        let c = h.heightAnchor.constraint(equalToConstant: 0)
        c.priority = .defaultHigh
        c.isActive = true
        beobachter = [
            $dialog.sink { [weak h] d in h?.isHidden = d == nil },
            $hoehe.sink { [weak c] x in c?.constant = x },
        ]
        return h
    }
}

public struct DialogKarte: View {
    @ObservedObject var z: DialogZustand
    public init(_ z: DialogZustand) { self.z = z }

    // Höchstens so hoch ist der Inhaltsbereich. Länger = Scrollen im Bereich, Knöpfe bleiben im Fenster.
    static let maxInhaltHoehe: CGFloat = 240

    // Aufeinanderfolgende Zeilen gleicher Art ein Block: ein Diff mit 40 Zeilen wird ein Code-Block statt 40 Karten.
    public static func gruppen(_ zeilen: [TerminalDialog.Zeile]) -> [(text: String, code: Bool)] {
        var g: [(text: String, code: Bool)] = []
        for z in zeilen {
            if let l = g.last, l.code == z.code { g[g.count - 1].text += "\n" + z.text } else { g.append((z.text, z.code)) }
        }
        return g
    }

    public var body: some View {
        VStack(spacing: 0) {
            if let d = z.dialog {
                VStack(alignment: .leading, spacing: 10) {
                    HStack(spacing: 8) {
                        Text("Auswahl")
                            .font(.system(size: 12, weight: .bold))
                            .foregroundColor(.white)
                            .padding(.horizontal, 9).frame(height: 22)
                            .background(Status.wartet)
                            .clipShape(Capsule())
                        if !d.titel.isEmpty { Text(d.titel).font(.system(size: 14, weight: .semibold)).lineLimit(1) }
                        Spacer(minLength: 8)
                        if z.imTerminal != nil {
                            Text("Im Terminal")
                                .font(.system(size: 12, weight: .medium))
                                .foregroundColor(Farbe.leise)
                                .contentShape(Rectangle())
                                .onTapGesture { z.terminal() }
                        }
                    }
                    // Inhalt (Diff, Befehl) in einem scrollbaren Bereich: Frage und Knöpfe bleiben immer sichtbar.
                    if !d.zeilen.isEmpty {
                        ScrollView(.vertical, showsIndicators: true) {
                            VStack(alignment: .leading, spacing: 10) {
                                ForEach(Array(Self.gruppen(d.zeilen).enumerated()), id: \.offset) { _, g in
                                    if g.code {
                                        Text(g.text)
                                            .font(.system(size: 12.5, design: .monospaced))
                                            .textSelection(.enabled)
                                            .fixedSize(horizontal: false, vertical: true)
                                            .padding(.horizontal, 10).padding(.vertical, 8)
                                            .frame(maxWidth: .infinity, alignment: .leading)
                                            .background(Farbe.flaeche)
                                            .clipShape(RoundedRectangle(cornerRadius: 8))
                                    } else {
                                        Text(g.text).font(.system(size: 12.5)).foregroundColor(Farbe.leise)
                                            .textSelection(.enabled)
                                            .fixedSize(horizontal: false, vertical: true)
                                            .frame(maxWidth: .infinity, alignment: .leading)
                                    }
                                }
                            }
                        }
                        .frame(maxHeight: Self.maxInhaltHoehe)
                    }
                    if !d.frage.isEmpty { Text(d.frage).font(.system(size: 14, weight: .semibold)) }
                    VStack(alignment: .leading, spacing: 6) {
                        ForEach(d.optionen, id: \.index) { o in knopf(o, haupt: o.index == d.markiert) }
                    }
                    if d.abbrechbar {
                        Text("Abbrechen")
                            .font(.system(size: 12, weight: .medium))
                            .foregroundColor(Farbe.leise)
                            .contentShape(Rectangle())
                            .onTapGesture { z.abbrechen() }
                    }
                }
                .padding(14)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(Farbe.karte)
                .overlay(RoundedRectangle(cornerRadius: 12).stroke(Status.wartet, lineWidth: 2))
                .clipShape(RoundedRectangle(cornerRadius: 12))
                .shadow(color: .black.opacity(0.14), radius: 8, y: 2)
                .padding(8)
            }
        }
        .fixedSize(horizontal: false, vertical: true)
        .background(GeometryReader { g in Color.clear.preference(key: KartenHoehe.self, value: g.size.height) })
        .onPreferenceChange(KartenHoehe.self) { h in MainActor.assumeIsolated { if abs(z.hoehe - h) > 0.5 { z.hoehe = h } } }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottom)
        .foregroundColor(Farbe.text)
    }

    func knopf(_ o: TerminalDialog.Option, haupt: Bool) -> some View {
        let hover = z.hover == o.index
        return HStack(spacing: 10) {
            Text(o.nr.map(String.init) ?? "\(o.index + 1)")
                .font(.system(size: 11, weight: .bold, design: .rounded))
                .foregroundColor(haupt ? Farbe.text : Farbe.leise)
                .frame(width: 20, height: 20)
                .background(haupt ? Color.white : Farbe.flaeche)
                .clipShape(Circle())
            Text(o.text).font(.system(size: 13, weight: .semibold)).lineLimit(2).fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 0)
        }
        .foregroundColor(haupt ? .white : Farbe.text)
        .padding(.horizontal, 12).padding(.vertical, 7)
        .frame(maxWidth: 560, alignment: .leading)
        .background(haupt ? Farbe.text : Farbe.karte)
        .overlay(RoundedRectangle(cornerRadius: 8).stroke(hover ? Farbe.text : Farbe.linie, lineWidth: hover ? 2 : 1))
        .clipShape(RoundedRectangle(cornerRadius: 8))
        .contentShape(Rectangle())
        .onHover { drin in z.hover = drin ? o.index : (z.hover == o.index ? nil : z.hover) }
        .onTapGesture { z.waehlen(o) }
    }
}

// SwiftUI-Fläche, die versteckt keine Klicks fängt. NSHostingView.hitTest übergeht isHidden, versteckte Flächen lagen so über dem Terminal.
public final class Huelle<Inhalt: View>: NSHostingView<Inhalt> {
    public override func hitTest(_ point: NSPoint) -> NSView? { isHidden || alphaValue < 0.01 ? nil : super.hitTest(point) }
}
