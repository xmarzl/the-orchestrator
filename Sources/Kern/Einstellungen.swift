import AppKit
import SwiftUI

// Einstellungsmenü (Cmd+,): alle Einstellungen aus dem Katalog, gruppiert und durchsuchbar.
// Geschrieben wird nur ~/.claude/settings.json. Ein Wert gleich dem Standard entfernt den Schlüssel:
// in der Datei steht nur, was vom Standard abweicht. Jede Änderung speichert sofort.
public struct Einstellung: Identifiable {
    public let schluessel: String
    public let typ: String
    public let werte: [String]
    public let freieEingabe: Bool
    public let standard: JWert?
    public let gruppe: String
    public let beschreibung: String
    public let ebene: [String]
    public let status: String
    public let sensibel: Bool
    public let nurLesen: Bool
    public let quelle: String
    public var id: String { schluessel }
    public var pfad: [String] { schluessel.split(separator: ".").map(String.init) }
    public var global: Bool { ebene.contains("global") }
    public var schreibbar: Bool { !nurLesen && !sensibel && status != "entfernt" && ebene.contains("user") }
    // Auswahl-Werte mit Platzhalter wie custom:<slug> gehen nur über die freie Eingabe.
    public var knoepfe: [String] { werte.filter { !$0.contains("<") } }
}

@MainActor
public final class Einstellungen: ObservableObject {
    public static let katalog: [Einstellung] = {
        guard let d = try? JSONSerialization.jsonObject(with: Data(einstellungenKatalogJSON.utf8)) as? [String: Any],
              let l = d["eintraege"] as? [[String: Any]] else { return [] }
        return l.map { e in
            Einstellung(
                schluessel: e["schluessel"] as? String ?? "",
                typ: e["typ"] as? String ?? "text",
                werte: e["werte"] as? [String] ?? [],
                freieEingabe: e["freie_eingabe"] as? Bool ?? false,
                standard: JWert.aus(e["standard"]) ?? JWert.aus(e["standard_wirksam"]),
                gruppe: e["gruppe"] as? String ?? "",
                beschreibung: e["beschreibung"] as? String ?? "",
                ebene: e["ebene"] as? [String] ?? [],
                status: e["status"] as? String ?? "aktiv",
                sensibel: e["sensibel"] as? Bool ?? false,
                nurLesen: e["nur_lesen_im_menue"] as? Bool ?? false,
                quelle: e["quelle"] as? String ?? "")
        }
    }()
    public static let gruppen: [String] = katalog.reduce(into: []) { if !$0.contains($1.gruppe) { $0.append($1.gruppe) } }
    public static let gesetzt = "Gesetzt"

    @Published public private(set) var offen = false
    @Published public var text = ""
    @Published public var gruppe = Einstellungen.gesetzt
    @Published public private(set) var wurzel: JWert = .objekt([])
    @Published public private(set) var global: JWert = .objekt([])
    @Published public private(set) var lesefehler: String?
    @Published public var fehler: [String: String] = [:]
    @Published var hover: String?

    public let datei: String
    public let globalDatei: String
    public var anzeigen: ((Bool) -> Void)?
    // Pfad in der Kopfzeile, sonst die Datei mit ~ abgekürzt.
    public var pfadAnzeige: String?
    weak var feld: NSTextField?

    public init(datei: String? = nil, globalDatei: String? = nil) {
        let env = ProcessInfo.processInfo.environment
        let home = NSHomeDirectory()
        self.datei = datei ?? env["LEITSTAND_EINSTELLUNGEN"] ?? home + "/.claude/settings.json"
        self.globalDatei = globalDatei ?? env["LEITSTAND_GLOBAL"] ?? home + "/.claude.json"
    }

    // MARK: Öffnen und Schließen

    public func oeffnen() {
        Auswahl.schliessen()
        laden()
        text = ""
        feld?.stringValue = ""
        fehler = [:]
        if gruppe == Einstellungen.gesetzt, gesetzteEintraege().isEmpty { gruppe = Einstellungen.gruppen.first ?? gruppe }
        offen = true
        anzeigen?(true)
        DispatchQueue.main.async { [weak self] in self?.fokus() }
    }

    public func schliessen() {
        guard offen else { return }
        feld?.window?.makeFirstResponder(nil)
        offen = false
        anzeigen?(false)
    }

    public func umschalten() { if offen { schliessen() } else { oeffnen() } }

    public func fokus() {
        guard let f = feld, let w = f.window else { return }
        w.makeFirstResponder(f)
    }

    // MARK: Datei

    var url: URL { URL(fileURLWithPath: datei).resolvingSymlinksInPath() }

    static let nichtLesbar = "nicht lesbar, nichts geschrieben"

    // Liest die Datei frisch. Nur eine fehlende Datei gilt als leer und darf neu angelegt werden.
    // Jede andere Datei, die sich nicht als JSON-Objekt lesen lässt (Lesefehler, 0 Byte, kaputtes JSON), wird nie überschrieben.
    func leseDatei() -> (wurzel: JWert, roh: Data?, fehler: String?) {
        let roh: Data
        do {
            roh = try Data(contentsOf: url)
        } catch {
            let e = error as NSError
            if e.domain == NSCocoaErrorDomain, e.code == NSFileReadNoSuchFileError { return (.objekt([]), nil, nil) }
            return (.objekt([]), nil, Einstellungen.nichtLesbar)
        }
        guard let s = String(data: roh, encoding: .utf8), !s.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
              let w = JWert.lesen(s), case .objekt = w else { return (.objekt([]), roh, Einstellungen.nichtLesbar) }
        return (w, roh, nil)
    }

    public func laden() {
        let st = leseDatei()
        lesefehler = st.fehler
        wurzel = st.wurzel
        if let s = try? String(contentsOfFile: globalDatei, encoding: .utf8), let w = JWert.lesen(s) {
            global = w
        } else {
            global = .objekt([])
        }
    }

    public func wert(_ e: Einstellung) -> JWert? {
        e.global ? global.holen(e.pfad) : wurzel.holen(e.pfad)
    }

    // nil oder ein Wert gleich dem Standard entfernt den Schlüssel.
    public func setzen(_ e: Einstellung, _ w: JWert?) {
        guard e.schreibbar else { return }
        fehler[e.id] = nil
        var neu = w
        if let w, let s = e.standard, JWert.gleich(w, s) { neu = nil }
        // Vor jedem Schreiben frisch lesen und nur diesen Schlüssel einsetzen: Änderungen anderer Prozesse bleiben erhalten.
        // Ändert sich die Datei zwischen Lesen und Schreiben, wird neu gelesen.
        for _ in 0..<3 {
            let st = leseDatei()
            lesefehler = st.fehler
            guard st.fehler == nil else { return }
            wurzel = st.wurzel
            var r = st.wurzel
            r.setzen(e.pfad, neu)
            guard r != st.wurzel else { return }
            do {
                if try schreiben(r, erwartet: st.roh) { wurzel = r; return }
            } catch {
                fehler[e.id] = "Nicht gespeichert: \(error.localizedDescription)"
                return
            }
        }
        fehler[e.id] = "Nicht gespeichert: Datei ändert sich laufend"
    }

    // Höchstens eine Sicherung je App-Lauf, vor dem ersten Schreiben.
    private var gesichert = false

    // Sicherung nach <Ordner der settings.json>/backups/settings-<Zeitstempel>.json (für die echte Datei ~/.claude/backups).
    private func sichern(_ roh: Data) throws {
        let ordner = URL(fileURLWithPath: datei).deletingLastPathComponent().appendingPathComponent("backups")
        try FileManager.default.createDirectory(at: ordner, withIntermediateDirectories: true)
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.dateFormat = "yyyyMMdd-HHmmss"
        let ziel = ordner.appendingPathComponent("settings-\(f.string(from: Date())).json")
        try roh.write(to: ziel, options: .atomic)
        try? FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: ziel.path)
    }

    // false: die Datei hat sich seit dem Lesen geändert, nichts wurde geschrieben.
    // Schreiben atomar: Temp-Datei im selben Ordner, dann ersetzen.
    func schreiben(_ r: JWert, erwartet: Data?) throws -> Bool {
        let fm = FileManager.default
        let u = url
        let ordner = u.deletingLastPathComponent()
        try fm.createDirectory(at: ordner, withIntermediateDirectories: true)
        if let erwartet, !gesichert {
            try sichern(erwartet)
            gesichert = true
        }
        guard (try? Data(contentsOf: u)) == erwartet else { return false }
        let alt = try? fm.attributesOfItem(atPath: u.path)
        let tmp = ordner.appendingPathComponent(".\(u.lastPathComponent).\(UUID().uuidString).tmp")
        do {
            try Data((r.schreiben() + "\n").utf8).write(to: tmp)
            if let rechte = alt?[.posixPermissions] { try? fm.setAttributes([.posixPermissions: rechte], ofItemAtPath: tmp.path) }
            if alt != nil { _ = try fm.replaceItemAt(u, withItemAt: tmp) } else { try fm.moveItem(at: tmp, to: u) }
        } catch {
            try? fm.removeItem(at: tmp)
            throw error
        }
        return true
    }

    // Eingabe aus einem Textfeld: leer = Standard.
    public func eingabe(_ e: Einstellung, _ s: String) {
        let t = s.trimmingCharacters(in: .whitespacesAndNewlines)
        if t.isEmpty { setzen(e, nil); return }
        switch e.typ {
        case "zahl":
            guard Double(t) != nil, let z = JWert.lesen(t), case .zahl = z else { fehler[e.id] = "Keine Zahl"; return }
            setzen(e, z)
        case "liste", "objekt", "json":
            guard let w = JWert.lesen(t) else { fehler[e.id] = "Kein gültiges JSON"; return }
            if e.typ == "liste", case .liste = w {} else if e.typ == "objekt", case .objekt = w {} else if e.typ == "json" {} else {
                fehler[e.id] = e.typ == "liste" ? "Erwartet eine Liste" : "Erwartet ein Objekt"
                return
            }
            setzen(e, w)
        default:
            setzen(e, .text(t))
        }
    }

    // MARK: Auswahl der Zeilen

    public func gesetzteEintraege() -> [Einstellung] {
        let gesetzt = Einstellungen.katalog.filter { !$0.global && wurzel.holen($0.pfad) != nil }
        // Ein Elternschlüssel wie permissions erscheint nicht, wenn schon ein Unterschlüssel als eigene Zeile da ist.
        var l = gesetzt.filter { e in !gesetzt.contains { $0.schluessel.hasPrefix(e.schluessel + ".") } }
        // Schlüssel der Datei, die der Katalog nicht kennt: nur lesen.
        if case .objekt(let o) = wurzel {
            for p in o where !Einstellungen.katalog.contains(where: { $0.pfad.first == p.k }) {
                l.append(Einstellung(schluessel: p.k, typ: "json", werte: [], freieEingabe: false, standard: nil, gruppe: Einstellungen.gesetzt,
                                     beschreibung: "", ebene: [], status: "unbekannt", sensibel: false, nurLesen: true, quelle: ""))
            }
        }
        return l
    }

    public func eintraege() -> [Einstellung] {
        let q = text.trimmingCharacters(in: .whitespaces).lowercased()
        if !q.isEmpty {
            return Einstellungen.katalog.filter { $0.schluessel.lowercased().contains(q) || $0.beschreibung.lowercased().contains(q) }
        }
        if gruppe == Einstellungen.gesetzt { return gesetzteEintraege() }
        return Einstellungen.katalog.filter { $0.gruppe == gruppe }
    }

    public func anzahl(_ g: String) -> Int {
        g == Einstellungen.gesetzt ? gesetzteEintraege().count : Einstellungen.katalog.filter { $0.gruppe == g }.count
    }

    // Der Koordinator des Wertfelds, das gerade bearbeitet wird: bei einem Textfeld über dessen Feldeditor.
    private static func verwerfer(_ ed: NSTextView) -> FeldVerwerfen? {
        let ueberFeld: AnyObject? = (ed.delegate as? NSTextField)?.delegate
        let direkt: AnyObject? = ed.delegate
        return (ueberFeld ?? direkt) as? FeldVerwerfen
    }

    // Esc verwirft eine laufende Eingabe im Wertfeld (der halbe Wert wird nicht gespeichert). Sonst schließt es das Menü, auch wenn kein Feld den Fokus hat.
    public func taste(_ e: NSEvent) -> Bool {
        guard offen else { return false }
        if e.keyCode == 53 {
            if let ed = (e.window ?? feld?.window)?.firstResponder as? NSTextView,
               let k = Einstellungen.verwerfer(ed) {
                // Geänderter Text: nur die Eingabe verwerfen. Unverändert: Esc schließt wie sonst das Menü.
                if MainActor.assumeIsolated({ k.verwerfen(ed) }) { return true }
            }
            schliessen()
            return true
        }
        if e.modifierFlags.contains(.command), e.charactersIgnoringModifiers == "f" { fokus(); return true }
        return false
    }
}

// MARK: - Ansicht

public struct EinstellungenAnsicht: View {
    @ObservedObject var z: Einstellungen
    public init(_ z: Einstellungen) { self.z = z }

    public var body: some View {
        GeometryReader { g in
            ZStack {
                Farbe.schatten.opacity(Design.t.dunkel ? 0.35 : 0.12)
                    .contentShape(Rectangle())
                    .onTapGesture { z.schliessen() }
                karte
                    .frame(width: min(1000, g.size.width - 48), height: max(300, g.size.height - 48))
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .foregroundColor(Farbe.text)
    }

    var karte: some View {
        VStack(spacing: 0) {
            HStack(spacing: 14) {
                Text("Einstellungen").font(.system(size: 16, weight: .semibold))
                HStack(spacing: 8) {
                    Image(systemName: "magnifyingglass").font(.system(size: 12, weight: .regular)).foregroundColor(Farbe.dezent)
                    EinstellSuche(z: z).frame(height: 22)
                }
                .padding(.horizontal, 10).frame(width: 300, height: 32)
                .flaeche(Farbe.flaecheTief)
                Spacer(minLength: 8)
                Text(z.pfadAnzeige ?? (z.datei as NSString).abbreviatingWithTildeInPath)
                    .font(.system(size: 11.5, design: .monospaced)).foregroundColor(Farbe.dezent).lineLimit(1)
                Image(systemName: "xmark")
                    .font(.system(size: 12, weight: .medium)).foregroundColor(Farbe.leise)
                    .frame(width: 28, height: 28).contentShape(Rectangle())
                    .onTapGesture { z.schliessen() }
            }
            .padding(.horizontal, 18).frame(height: 60)
            Rectangle().fill(Farbe.linie).frame(height: 1)
            if let f = z.lesefehler {
                Text("\((z.datei as NSString).lastPathComponent) \(f)")
                    .font(Schrift.zeile).foregroundColor(Farbe.warn)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, 18).frame(height: 34)
                    .background(Farbe.toenung(Farbe.warn, 1.2))
            }
            HStack(spacing: 0) {
                seitenleiste.frame(width: 290)
                Rectangle().fill(Farbe.linie).frame(width: 1)
                zeilen
            }
        }
        .background(Farbe.karteHoch)
        .clipShape(RoundedRectangle(cornerRadius: 14))
        .overlay(RoundedRectangle(cornerRadius: 14).strokeBorder(Farbe.linie))
        .kartenSchatten(true)
    }

    var seitenleiste: some View {
        let suche = !z.text.trimmingCharacters(in: .whitespaces).isEmpty
        return ScrollView(.vertical) {
            VStack(alignment: .leading, spacing: 2) {
                ForEach([AppEinstellungen.gruppe, Einstellungen.gesetzt] + Einstellungen.gruppen, id: \.self) { g in
                    let aktiv = !suche && z.gruppe == g
                    HStack(spacing: 8) {
                        Text(g).font(.system(size: 13, weight: aktiv ? .medium : .regular)).foregroundColor(aktiv ? Farbe.text : Farbe.leise).lineLimit(1)
                        Spacer(minLength: 4)
                        Text("\(g == AppEinstellungen.gruppe ? AppEinstellungen.anzahl : z.anzahl(g))").font(Schrift.zahl).foregroundColor(Farbe.dezent)
                    }
                    .padding(.horizontal, 10).frame(height: 30)
                    .background(aktiv ? Farbe.karte : (z.hover == "g:" + g ? Farbe.hover : Color.clear))
                    .overlay(RoundedRectangle(cornerRadius: Radius.klein).strokeBorder(aktiv ? Farbe.linie : Color.clear))
                    .overlay(alignment: .leading) { if aktiv { Capsule().fill(Farbe.akzent).frame(width: 2, height: 14).padding(.leading, 3) } }
                    .clipShape(RoundedRectangle(cornerRadius: Radius.klein))
                    .contentShape(Rectangle())
                    .onHover { drin in z.hover = drin ? "g:" + g : (z.hover == "g:" + g ? nil : z.hover) }
                    .onTapGesture {
                        z.text = ""
                        z.feld?.stringValue = ""
                        z.gruppe = g
                    }
                    if g == Einstellungen.gesetzt || g == AppEinstellungen.gruppe { Rectangle().fill(Farbe.linie).frame(height: 1).padding(.vertical, 6) }
                }
            }
            .padding(10)
        }
        .background(Farbe.flaeche)
    }

    var zeilen: some View {
        let l = z.eintraege()
        let suche = !z.text.trimmingCharacters(in: .whitespaces).isEmpty
        return ScrollView(.vertical) {
            LazyVStack(alignment: .leading, spacing: 0) {
                if !suche && z.gruppe == AppEinstellungen.gruppe {
                    AppEinstellungenListe()
                } else if l.isEmpty {
                    Text(suche ? "Keine Treffer" : "Keine Einstellung gesetzt")
                        .font(Schrift.zeile).foregroundColor(Farbe.dezent)
                        .frame(maxWidth: .infinity).frame(height: 80)
                }
                ForEach(l) { e in
                    EinstellZeile(z: z, e: e, gruppeZeigen: suche || z.gruppe == Einstellungen.gesetzt)
                    Rectangle().fill(Farbe.linie).frame(height: 1)
                }
            }
            .padding(.horizontal, 22)
        }
        .id(suche ? "suche" : z.gruppe)
    }
}

struct EinstellZeile: View {
    @ObservedObject var z: Einstellungen
    let e: Einstellung
    let gruppeZeigen: Bool

    var body: some View {
        let ist = z.wert(e)
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 8) {
                Text(e.schluessel).font(.system(size: 12.5, weight: .medium, design: .monospaced)).textSelection(.enabled)
                if !e.schreibbar { marke(e.status == "unbekannt" ? "unbekannt" : e.status == "entfernt" ? "entfernt" : e.sensibel ? "sensibel" : "nur lesen") }
                if e.status == "veraltet" { marke("veraltet") }
                if gruppeZeigen, e.gruppe != Einstellungen.gesetzt {
                    Text(e.gruppe).font(.system(size: 11)).foregroundColor(Farbe.dezent)
                }
            }
            if !e.beschreibung.isEmpty {
                Text(e.beschreibung).font(.system(size: 12.5)).foregroundColor(Farbe.leise)
                    .fixedSize(horizontal: false, vertical: true)
            }
            steuerung(ist).disabled(z.lesefehler != nil)
            if let f = z.fehler[e.id] {
                Text(f).font(Schrift.kleinMittel).foregroundColor(Farbe.warn)
            }
        }
        .padding(.vertical, 12)
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    func marke(_ t: String) -> some View {
        Text(t).font(.system(size: 10.5, weight: .medium)).foregroundColor(Farbe.leise)
            .padding(.horizontal, 7).frame(height: 18)
            .background(Farbe.flaecheTief).clipShape(Capsule())
    }

    @ViewBuilder
    func steuerung(_ ist: JWert?) -> some View {
        if !e.schreibbar {
            if e.sensibel {
                Text(ist == nil ? "nicht gesetzt" : "gesetzt").font(.system(size: 12.5, weight: .medium)).foregroundColor(Farbe.leise)
            } else {
                Text(ist?.schreiben() ?? e.standard.map { "Standard: " + $0.anzeige } ?? "nicht gesetzt")
                    .font(.system(size: 12, design: .monospaced)).foregroundColor(ist == nil ? Farbe.leise : Farbe.text)
                    .lineLimit(8).textSelection(.enabled)
            }
        } else if e.typ == "bool", ist == nil || { if case .bool = ist! { return true }; return false }() {
            knoepfe([("an", .bool(true)), ("aus", .bool(false))], ist)
        } else if e.typ == "auswahl", ist == nil || { if case .text = ist! { return true }; return false }() {
            VStack(alignment: .leading, spacing: 8) {
                knoepfe(e.knoepfe.map { ($0, JWert.text($0)) }, ist)
                if e.freieEingabe {
                    let frei: String = { if case .text(let t) = ist, !e.knoepfe.contains(t) { return t }; return "" }()
                    EinstellFeld(text: frei, platzhalter: "eigener Wert") { z.eingabe(e, $0) }.frame(width: 320, height: 28)
                }
            }
        } else if e.typ == "zahl" || e.typ == "text", ist == nil || { switch ist! { case .zahl, .text: return true; default: return false } }() {
            EinstellFeld(text: ist?.anzeige ?? "", platzhalter: e.standard?.anzeige ?? "nicht gesetzt") { z.eingabe(e, $0) }
                .frame(width: 420, height: 28)
        } else {
            // Listen, Objekte und Werte anderer Art als erwartet: als JSON.
            let typ = (e.typ == "liste" || e.typ == "objekt") ? e : Einstellung(schluessel: e.schluessel, typ: "json", werte: [], freieEingabe: false, standard: e.standard, gruppe: e.gruppe, beschreibung: e.beschreibung, ebene: e.ebene, status: e.status, sensibel: e.sensibel, nurLesen: e.nurLesen, quelle: e.quelle)
            let t = ist?.schreiben() ?? ""
            JSONFeld(text: t, platzhalter: e.standard?.schreiben() ?? "nicht gesetzt") { z.eingabe(typ, $0) }
                .padding(1)
                .overlay(RoundedRectangle(cornerRadius: Radius.klein).strokeBorder(Farbe.linie))
                .frame(maxWidth: 620)
                .frame(height: CGFloat(min(12, max(1, t.components(separatedBy: "\n").count))) * 17 + 14)
        }
    }

    // Knöpfe je Wert. Gesetzter Wert mit Akzentkontur. Nicht gesetzt: der Standard grau.
    func knoepfe(_ l: [(String, JWert)], _ ist: JWert?) -> some View {
        let ohneStandard = e.standard == nil || !l.contains { JWert.gleich($0.1, e.standard!) }
        return Fluss(abstand: 6) {
            ForEach(Array(l.enumerated()), id: \.offset) { _, p in
                knopf(p.0, gesetzt: ist.map { JWert.gleich($0, p.1) } ?? false,
                      standard: ist == nil && e.standard.map { JWert.gleich($0, p.1) } == true) { z.setzen(e, p.1) }
            }
            if ohneStandard {
                knopf("nicht gesetzt", gesetzt: false, standard: ist == nil) { z.setzen(e, nil) }
            }
        }
    }

    func knopf(_ t: String, gesetzt: Bool, standard: Bool, _ aktion: @escaping () -> Void) -> some View {
        let id = e.id + "|" + t
        let hover = z.hover == id
        return Text(t)
            .font(.system(size: 12.5, weight: .medium))
            .foregroundColor(gesetzt ? Farbe.akzent : standard ? Farbe.leise : Farbe.text)
            .padding(.horizontal, 11).frame(height: 26)
            .background(gesetzt ? Farbe.toenung(Farbe.akzent) : standard ? Farbe.flaecheTief : (hover ? Farbe.hover : Farbe.karte))
            .overlay(RoundedRectangle(cornerRadius: Radius.klein).strokeBorder(gesetzt ? Farbe.akzent.opacity(0.75) : hover ? Farbe.linieStark : standard ? Farbe.linieStark : Farbe.linie, lineWidth: 1))
            .clipShape(RoundedRectangle(cornerRadius: Radius.klein))
            .contentShape(Rectangle())
            .onHover { drin in z.hover = drin ? id : (z.hover == id ? nil : z.hover) }
            .onTapGesture(perform: aktion)
    }
}

// Zeilenumbruch für Knöpfe: so viele nebeneinander, wie passen.
struct Fluss: Layout {
    var abstand: CGFloat

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let breite = proposal.width ?? 10_000
        var x: CGFloat = 0, y: CGFloat = 0, zeile: CGFloat = 0, maxX: CGFloat = 0
        for s in subviews {
            let g = s.sizeThatFits(.unspecified)
            if x > 0, x + g.width > breite { x = 0; y += zeile + abstand; zeile = 0 }
            x += g.width + abstand
            maxX = max(maxX, x - abstand)
            zeile = max(zeile, g.height)
        }
        return CGSize(width: maxX, height: y + zeile)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        var x = bounds.minX, y = bounds.minY, zeile: CGFloat = 0
        for s in subviews {
            let g = s.sizeThatFits(.unspecified)
            if x > bounds.minX, x + g.width > bounds.maxX { x = bounds.minX; y += zeile + abstand; zeile = 0 }
            s.place(at: CGPoint(x: x, y: y), proposal: ProposedViewSize(g))
            x += g.width + abstand
            zeile = max(zeile, g.height)
        }
    }
}

// MARK: - Felder

// Suchfeld des Menüs. Esc schließt das Menü.
struct EinstellSuche: NSViewRepresentable {
    @ObservedObject var z: Einstellungen

    func makeCoordinator() -> Koordinator { Koordinator(z) }

    func makeNSView(context: Context) -> NSTextField {
        let t = NSTextField(frame: .zero)
        t.isBordered = false
        t.isBezeled = false
        t.drawsBackground = false
        t.focusRingType = .none
        t.font = .systemFont(ofSize: 14)
        t.cell?.usesSingleLineMode = true
        t.cell?.isScrollable = true
        t.placeholderString = "Suchen"
        t.delegate = context.coordinator
        z.feld = t
        return t
    }

    func updateNSView(_ t: NSTextField, context: Context) {
        if t.currentEditor() == nil, t.stringValue != z.text { t.stringValue = z.text }
    }

    @MainActor
    final class Koordinator: NSObject, NSTextFieldDelegate {
        let z: Einstellungen
        init(_ z: Einstellungen) { self.z = z }
        func controlTextDidChange(_ n: Notification) {
            if let t = n.object as? NSTextField { z.text = t.stringValue }
        }
        func control(_ c: NSControl, textView: NSTextView, doCommandBy sel: Selector) -> Bool {
            if sel == #selector(NSResponder.cancelOperation(_:)) { z.schliessen(); return true }
            return false
        }
    }
}

// Felder, die eine laufende Eingabe auf Esc zurücksetzen können.
@MainActor
protocol FeldVerwerfen: AnyObject { func verwerfen(_ editor: NSTextView) -> Bool }

// Einzeiliges Feld: speichert bei Enter und beim Verlassen.
struct EinstellFeld: NSViewRepresentable {
    let text: String
    let platzhalter: String
    let fertig: (String) -> Void

    func makeCoordinator() -> Koordinator { Koordinator() }

    func makeNSView(context: Context) -> NSTextField {
        let t = NSTextField(frame: .zero)
        t.font = .monospacedSystemFont(ofSize: 12.5, weight: .regular)
        t.textColor = Design.ns(Design.t.text)
        t.isBezeled = true
        t.bezelStyle = .roundedBezel
        t.focusRingType = .none
        t.cell?.usesSingleLineMode = true
        t.cell?.isScrollable = true
        t.delegate = context.coordinator
        return t
    }

    func updateNSView(_ t: NSTextField, context: Context) {
        context.coordinator.fertig = fertig
        context.coordinator.stand = text
        t.placeholderString = platzhalter
        t.isEnabled = context.environment.isEnabled
        if t.currentEditor() == nil, t.stringValue != text { t.stringValue = text }
    }

    @MainActor
    final class Koordinator: NSObject, NSTextFieldDelegate, FeldVerwerfen {
        var fertig: (String) -> Void = { _ in }
        var stand = ""
        // Esc: Text im Feldeditor zurück auf den gespeicherten Wert, sonst übernimmt das Feld beim Verlassen den halben Text.
        @discardableResult
        func verwerfen(_ editor: NSTextView) -> Bool {
            guard editor.string != stand else { return false }
            editor.string = stand
            (editor.delegate as? NSTextField)?.stringValue = stand
            editor.window?.makeFirstResponder(nil)
            return true
        }
        func controlTextDidEndEditing(_ n: Notification) {
            guard let t = n.object as? NSTextField, t.stringValue != stand else { return }
            fertig(t.stringValue)
        }
        func control(_ c: NSControl, textView: NSTextView, doCommandBy sel: Selector) -> Bool {
            if sel == #selector(NSResponder.cancelOperation(_:)) {
                if !verwerfen(textView) { c.window?.makeFirstResponder(nil) }
                return true
            }
            return false
        }
    }
}

// Mehrzeiliges Feld für Listen und Objekte als JSON: speichert beim Verlassen.
struct JSONFeld: NSViewRepresentable {
    let text: String
    let platzhalter: String
    let fertig: (String) -> Void

    func makeCoordinator() -> Koordinator { Koordinator() }

    func makeNSView(context: Context) -> NSScrollView {
        let s = NSTextView.scrollableTextView()
        s.borderType = .noBorder
        s.hasVerticalScroller = true
        s.autohidesScrollers = true
        s.drawsBackground = true
        s.backgroundColor = Design.ns(Design.t.karte)
        if let t = s.documentView as? NSTextView {
            t.font = .monospacedSystemFont(ofSize: 12, weight: .regular)
            t.backgroundColor = Design.ns(Design.t.karte)
            t.textColor = Design.ns(Design.t.text)
            t.insertionPointColor = Design.ns(Design.t.akzent)
            t.isRichText = false
            t.isAutomaticQuoteSubstitutionEnabled = false
            t.isAutomaticDashSubstitutionEnabled = false
            t.isAutomaticTextReplacementEnabled = false
            t.isAutomaticSpellingCorrectionEnabled = false
            t.textContainerInset = NSSize(width: 4, height: 6)
            t.delegate = context.coordinator
        }
        return s
    }

    func updateNSView(_ s: NSScrollView, context: Context) {
        context.coordinator.fertig = fertig
        context.coordinator.stand = text
        guard let t = s.documentView as? NSTextView else { return }
        t.isEditable = context.environment.isEnabled
        t.setValue(NSAttributedString(string: platzhalter, attributes: [
            .font: NSFont.monospacedSystemFont(ofSize: 12, weight: .regular),
            .foregroundColor: Design.ns(Design.t.dezent),
        ]), forKey: "placeholderAttributedString")
        if t.window?.firstResponder !== t, t.string != text { t.string = text }
    }

    @MainActor
    final class Koordinator: NSObject, NSTextViewDelegate, FeldVerwerfen {
        var fertig: (String) -> Void = { _ in }
        var stand = ""
        // Esc: Text zurück auf den gespeicherten Wert, dann Fokus abgeben. Nichts wird gespeichert.
        @discardableResult
        func verwerfen(_ editor: NSTextView) -> Bool {
            guard editor.string != stand else { return false }
            editor.string = stand
            editor.window?.makeFirstResponder(nil)
            return true
        }
        func textDidEndEditing(_ n: Notification) {
            guard let t = n.object as? NSTextView, t.string != stand else { return }
            fertig(t.string)
        }
    }
}
