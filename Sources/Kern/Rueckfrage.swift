import SwiftUI
import AppKit
import Combine

// Rückfragen aus Claude Code per Klick beantworten: Freigabe eines Werkzeugs, Auswahlfrage (AskUserQuestion), Plan-Freigabe.
// Der Mod session-pane legt ~/.claude/leitstand/<session-id>.frage.json ab, solange ein Fenster die Session zeigt,
// frischt sie alle 10 s auf und wartet auf <session-id>.antwort.json mit derselben id. Danach räumt er beide Dateien weg.
// Ohne Antwort (App weg, „Im Terminal“, Zeitlimit) zeigt Claude Code seinen normalen Dialog im Terminal.

public struct Rueckfrage: Equatable {
    public struct Option: Equatable {
        public let id: String
        public let label: String
        public let hinweis: String   // Zusatzzeile unter der Option, leer = keine
        public let modus: String     // Plan freigeben: Berechtigungsmodus danach
        public let mitText: Bool     // vor dem Senden ein Textfeld (Weiter planen)
        public init(id: String, label: String, hinweis: String = "", modus: String = "", mitText: Bool = false) {
            self.id = id; self.label = label; self.hinweis = hinweis; self.modus = modus; self.mitText = mitText
        }
    }
    public struct Wahl: Equatable {
        public let label: String
        public let beschreibung: String
        public init(_ label: String, _ beschreibung: String = "") { self.label = label; self.beschreibung = beschreibung }
    }
    public struct Teilfrage: Equatable {
        public let frage: String
        public let kopf: String
        public let optionen: [Wahl]
        public let mehrfach: Bool
        public init(frage: String, kopf: String, optionen: [Wahl], mehrfach: Bool) {
            self.frage = frage; self.kopf = kopf; self.optionen = optionen; self.mehrfach = mehrfach
        }
    }

    public let id: String
    public let art: String           // freigabe | auswahl | plan
    public let werkzeug: String
    public let beschreibung: String  // Bash-Befehl, Dateipfad, URL; beim Plan der Pfad der Plandatei
    public let details: String       // Bash: Beschreibung; Plan: der Plantext
    public let agent: String         // Subagent, der fragt
    public let optionen: [Option]
    public let fragen: [Teilfrage]

    public init(id: String, art: String, werkzeug: String, beschreibung: String = "", details: String = "", agent: String = "",
                optionen: [Option] = [], fragen: [Teilfrage] = []) {
        self.id = id; self.art = art; self.werkzeug = werkzeug; self.beschreibung = beschreibung; self.details = details
        self.agent = agent; self.optionen = optionen; self.fragen = fragen
    }

    public static func lesen(_ daten: Data) -> Rueckfrage? {
        guard let j = (try? JSONSerialization.jsonObject(with: daten)) as? [String: Any],
              let id = j["id"] as? String, !id.isEmpty, let art = j["art"] as? String else { return nil }
        func s(_ d: [String: Any], _ k: String) -> String { (d[k] as? String) ?? "" }
        let optionen = ((j["optionen"] as? [[String: Any]]) ?? []).compactMap { o -> Option? in
            guard let oid = o["id"] as? String, let l = o["label"] as? String else { return nil }
            return Option(id: oid, label: l, hinweis: s(o, "hinweis"), modus: s(o, "modus"), mitText: (o["text"] as? Bool) ?? false)
        }
        let fragen = ((j["fragen"] as? [[String: Any]]) ?? []).compactMap { f -> Teilfrage? in
            guard let t = f["frage"] as? String, !t.isEmpty else { return nil }
            let w = ((f["optionen"] as? [[String: Any]]) ?? []).compactMap { o in (o["label"] as? String).map { Wahl($0, s(o, "beschreibung")) } }
            return Teilfrage(frage: t, kopf: s(f, "kopf"), optionen: w, mehrfach: (f["mehrfach"] as? Bool) ?? false)
        }
        if art == "auswahl" ? fragen.isEmpty : optionen.isEmpty { return nil }
        return Rueckfrage(id: id, art: art, werkzeug: s(j, "werkzeug"), beschreibung: s(j, "beschreibung"),
                          details: s(j, "details"), agent: s(j, "agent"), optionen: optionen, fragen: fragen)
    }

    // Der Mod frischt die Datei alle 10 s auf. Älter = niemand wartet mehr (Session abgestürzt).
    static let frist: TimeInterval = 45

    public static func pfad(_ sessionID: String, _ endung: String) -> String { "\(Sitzung.basis)/\(sessionID).\(endung)" }

    static func alter(_ pfad: String) -> TimeInterval? {
        ((try? FileManager.default.attributesOfItem(atPath: pfad)[.modificationDate]) as? Date).map { -$0.timeIntervalSinceNow }
    }

    public static func istOffen(_ sessionID: String) -> Bool {
        guard !sessionID.isEmpty, let a = alter(pfad(sessionID, "frage.json")) else { return false }
        return a < frist
    }

    // Eine offene Frage zählt als „wartet auf dich“: Session-Zeile und Glühbirne werden orange.
    public static func wartend(_ liste: [AgentSession]) -> [AgentSession] {
        liste.map { s in
            s.wartet || s.beendet || !istOffen(s.id) ? s
                : AgentSession(id: s.id, kurz: s.kurz, name: s.name, cwd: s.cwd, kind: s.kind, state: "blocked", startedAt: s.startedAt,
                               eigenerTitel: s.eigenerTitel)
        }
    }

    // Die App läuft: der Mod wartet dann weiter auf eine Antwort, auch wenn gerade die Übersicht offen ist.
    public static func lebenszeichen() {
        try? FileManager.default.createDirectory(atPath: Sitzung.basis, withIntermediateDirectories: true)
        FileManager.default.createFile(atPath: "\(Sitzung.basis)/app.lebt", contents: Data())
    }

    static func antworten(_ sessionID: String, _ j: [String: Any]) {
        guard !sessionID.isEmpty, let d = try? JSONSerialization.data(withJSONObject: j) else { return }
        try? d.write(to: URL(fileURLWithPath: pfad(sessionID, "antwort.json")), options: .atomic)
    }
}

// Zustand der Karte im Session-Fenster.
@MainActor
public final class RueckfrageZustand: ObservableObject {
    @Published public private(set) var frage: Rueckfrage?
    @Published public var gewaehlt: [Int: [String]] = [:]   // je Teilfrage die gewählten Labels
    @Published public var anders: [Int: String] = [:]       // je Teilfrage der freie Text
    @Published public var andersOffen: Set<Int> = []
    @Published public var textFuer: String? = nil           // Option mit offenem Textfeld
    @Published public var text = ""
    @Published var hoehe: CGFloat = 0
    @Published var hover: String? = nil
    public private(set) var sessionID = ""
    // Plan freigegeben: das Fenster schaltet den Berechtigungsmodus (Shift+Tab), der Mod wartet darauf.
    public var modusSetzen: ((String) -> Void)?
    private var erledigt: Set<String> = []
    private var stand: Date? = nil
    private var beobachter: [AnyCancellable] = []

    public init() {}

    // Vom Fenster je Sekunde gerufen. Leere ID = keine Session zu sehen.
    public func laden(_ id: String) {
        if id != sessionID {
            sessionID = id
            stand = nil
            setzen(nil)
        }
        let p = Rueckfrage.pfad(id, "frage.json")
        guard !id.isEmpty, let a = Rueckfrage.alter(p), a < Rueckfrage.frist,
              let m = (try? FileManager.default.attributesOfItem(atPath: p)[.modificationDate]) as? Date else {
            if frage != nil { setzen(nil) }
            stand = nil
            return
        }
        if m == stand { return }
        stand = m
        let f = FileManager.default.contents(atPath: p).flatMap(Rueckfrage.lesen)
        let neu = f.flatMap { erledigt.contains($0.id) ? nil : $0 }
        if neu?.id != frage?.id { setzen(neu) }
    }

    // Nur für die Bildprüfung.
    public func zeigen(_ f: Rueckfrage, gewaehlt g: [Int: [String]] = [:], anders a: [Int: String] = [:], textFuer t: String? = nil) {
        setzen(f)
        gewaehlt = g
        anders = a
        andersOffen = Set(a.keys)
        textFuer = t
    }

    private func setzen(_ f: Rueckfrage?) {
        frage = f
        gewaehlt = [:]; anders = [:]; andersOffen = []; textFuer = nil; text = ""
    }

    private func senden(_ j: [String: Any]) {
        guard let f = frage else { return }
        var d = j
        d["id"] = f.id
        Rueckfrage.antworten(sessionID, d)
        erledigt.insert(f.id)
        setzen(nil)
    }

    public func waehlen(_ o: Rueckfrage.Option) {
        if o.mitText, textFuer != o.id {
            textFuer = o.id
            text = ""
            return
        }
        let t = text.trimmingCharacters(in: .whitespacesAndNewlines)
        senden(o.mitText && !t.isEmpty ? ["wahl": o.id, "text": t] : ["wahl": o.id])
        if !o.modus.isEmpty { modusSetzen?(o.modus) }
    }

    public func textSenden() {
        guard let id = textFuer, let o = frage?.optionen.first(where: { $0.id == id }) else { return }
        waehlen(o)
    }

    public func imTerminal() { senden(["terminal": true]) }

    // Eine einzelne Frage mit Einfachauswahl geht mit dem Klick ab. Sonst sammeln, dann „Bestätigen“.
    public var sofort: Bool { (frage?.fragen.count ?? 0) == 1 && frage?.fragen.first?.mehrfach == false }

    public func antippen(_ i: Int, _ label: String) {
        guard let f = frage, i < f.fragen.count else { return }
        if f.fragen[i].mehrfach {
            var l = gewaehlt[i] ?? []
            if let k = l.firstIndex(of: label) { l.remove(at: k) } else { l.append(label) }
            gewaehlt[i] = l
            return
        }
        gewaehlt[i] = [label]
        andersOffen.remove(i)
        if sofort { bestaetigen() }
    }

    public func andersUmschalten(_ i: Int) {
        guard let f = frage, i < f.fragen.count else { return }
        if andersOffen.contains(i) {
            andersOffen.remove(i)
        } else {
            andersOffen.insert(i)
            if !f.fragen[i].mehrfach { gewaehlt[i] = [] }
        }
    }

    public func antwort(_ i: Int) -> String {
        guard let f = frage, i < f.fragen.count else { return "" }
        let frei = andersOffen.contains(i) ? (anders[i] ?? "").trimmingCharacters(in: .whitespacesAndNewlines) : ""
        let labels = f.fragen[i].optionen.map(\.label).filter { (gewaehlt[i] ?? []).contains($0) }
        return (labels + (frei.isEmpty ? [] : [frei])).joined(separator: ", ")
    }

    public var bereit: Bool { (frage?.fragen.indices ?? 0..<0).allSatisfy { !antwort($0).isEmpty } }

    public func bestaetigen() {
        guard let f = frage, bereit else { return }
        var a: [String: String] = [:]
        for (i, t) in f.fragen.enumerated() { a[t.frage] = antwort(i) }
        senden(["antworten": a])
    }

    // Karte als eigene Fläche fürs Fenster: Höhe nach Inhalt, ausgeblendet ohne offene Frage.
    public func flaeche() -> NSView {
        let h = Huelle(rootView: RueckfrageKarte(self))
        h.sizingOptions = []
        h.translatesAutoresizingMaskIntoConstraints = false
        h.isHidden = frage == nil
        let c = h.heightAnchor.constraint(equalToConstant: 0)
        c.priority = .defaultHigh
        c.isActive = true
        beobachter = [
            $frage.sink { [weak h] f in h?.isHidden = f == nil },
            $hoehe.sink { [weak c] x in c?.constant = x },
        ]
        return h
    }
}

// MARK: - Karte

struct KartenHoehe: PreferenceKey {
    static let defaultValue: CGFloat = 0
    static func reduce(value: inout CGFloat, nextValue: () -> CGFloat) { value = max(value, nextValue()) }
}

public struct RueckfrageKarte: View {
    @ObservedObject var z: RueckfrageZustand
    public init(_ z: RueckfrageZustand) { self.z = z }

    public var body: some View {
        VStack(spacing: 0) {
            if let f = z.frage {
                VStack(alignment: .leading, spacing: 10) {
                    kopf(f)
                    switch f.art {
                    case "auswahl": auswahl(f)
                    case "plan": plan(f)
                    default: freigabe(f)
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

    func kopf(_ f: Rueckfrage) -> some View {
        HStack(spacing: 8) {
            Text(f.art == "auswahl" ? "Frage" : f.art == "plan" ? "Plan" : "Freigabe")
                .font(.system(size: 12, weight: .bold))
                .foregroundColor(.white)
                .padding(.horizontal, 9).frame(height: 22)
                .background(Status.wartet)
                .clipShape(Capsule())
            if f.art == "freigabe" { Text(f.werkzeug).font(.system(size: 14, weight: .semibold)) }
            if !f.agent.isEmpty {
                Text(f.agent).font(.system(size: 11, weight: .semibold)).foregroundColor(Farbe.leise)
                    .padding(.horizontal, 7).frame(height: 20)
                    .background(Farbe.flaeche).clipShape(Capsule())
            }
            Spacer(minLength: 8)
            Text("Im Terminal")
                .font(.system(size: 12, weight: .medium))
                .foregroundColor(Farbe.leise)
                .contentShape(Rectangle())
                .onTapGesture { z.imTerminal() }
        }
    }

    // MARK: Freigabe

    func freigabe(_ f: Rueckfrage) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            if !f.beschreibung.isEmpty {
                Text(f.beschreibung)
                    .font(.system(size: 12.5, design: .monospaced))
                    .lineLimit(8)
                    .textSelection(.enabled)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.horizontal, 10).padding(.vertical, 8)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(Farbe.flaeche)
                    .clipShape(RoundedRectangle(cornerRadius: 8))
            }
            if !f.details.isEmpty {
                Text(f.details).font(.system(size: 12)).foregroundColor(Farbe.leise).fixedSize(horizontal: false, vertical: true)
            }
            knoepfe(f.optionen)
        }
    }

    func knoepfe(_ liste: [Rueckfrage.Option]) -> some View {
        HStack(alignment: .top, spacing: 8) {
            ForEach(liste, id: \.id) { o in
                KartenKnopf(z: z, titel: o.label, hinweis: o.hinweis, stil: KartenKnopf.stil(o.id), aktiv: z.textFuer == o.id) { z.waehlen(o) }
            }
            Spacer(minLength: 0)
        }
    }

    // MARK: Plan

    func plan(_ f: Rueckfrage) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            if !f.beschreibung.isEmpty {
                Text(f.beschreibung).font(.system(size: 11, design: .monospaced)).foregroundColor(Farbe.leise)
                    .lineLimit(1).truncationMode(.middle)
            }
            if !f.details.isEmpty {
                ScrollView(.vertical) {
                    Text(f.details)
                        .font(.system(size: 12.5))
                        .lineSpacing(2)
                        .textSelection(.enabled)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(10)
                }
                .frame(height: planHoehe(f.details))
                .background(Farbe.flaeche)
                .clipShape(RoundedRectangle(cornerRadius: 8))
            }
            knoepfe(f.optionen)
            if z.textFuer != nil {
                HStack(alignment: .bottom, spacing: 8) {
                    RueckfrageFeld(text: $z.text, abschicken: { z.textSenden() })
                    KartenKnopf(z: z, titel: "Senden", stil: .haupt) { z.textSenden() }
                }
            }
        }
    }

    func planHoehe(_ t: String) -> CGFloat {
        let zeilen = t.split(separator: "\n", omittingEmptySubsequences: false).reduce(0) { $0 + 1 + $1.count / 90 }
        return min(240, max(48, CGFloat(zeilen) * 18 + 20))
    }

    // MARK: Auswahlfrage

    @ViewBuilder
    func auswahl(_ f: Rueckfrage) -> some View {
        let zeilen = f.fragen.reduce(0) { $0 + $1.optionen.count + 2 }
        VStack(alignment: .leading, spacing: 10) {
            if zeilen > 10 {
                ScrollView(.vertical) { fragenListe(f) }.frame(height: 380)
            } else {
                fragenListe(f)
            }
            if !z.sofort || !z.andersOffen.isEmpty {
                HStack {
                    Spacer()
                    KartenKnopf(z: z, titel: "Bestätigen", stil: .haupt, gesperrt: !z.bereit) { z.bestaetigen() }
                }
            }
        }
    }

    func fragenListe(_ f: Rueckfrage) -> some View {
        VStack(alignment: .leading, spacing: 14) {
            ForEach(Array(f.fragen.enumerated()), id: \.offset) { i, t in
                VStack(alignment: .leading, spacing: 6) {
                    HStack(alignment: .firstTextBaseline, spacing: 8) {
                        if !t.kopf.isEmpty {
                            Text(t.kopf).font(.system(size: 11, weight: .bold)).foregroundColor(Farbe.leise)
                                .padding(.horizontal, 7).padding(.vertical, 2)
                                .background(Farbe.flaeche).clipShape(Capsule())
                        }
                        Text(t.frage).font(.system(size: 14, weight: .semibold)).fixedSize(horizontal: false, vertical: true)
                    }
                    ForEach(t.optionen, id: \.label) { o in
                        zeile(symbol: symbol(t, gewaehlt: (z.gewaehlt[i] ?? []).contains(o.label)), titel: o.label, text: o.beschreibung,
                              an: (z.gewaehlt[i] ?? []).contains(o.label)) { z.antippen(i, o.label) }
                    }
                    zeile(symbol: "pencil", titel: "Andere Antwort", text: "", an: z.andersOffen.contains(i)) { z.andersUmschalten(i) }
                    if z.andersOffen.contains(i) {
                        RueckfrageFeld(text: Binding(get: { z.anders[i] ?? "" }, set: { z.anders[i] = $0 }),
                                       abschicken: { z.bestaetigen() })
                            .padding(.leading, 30)
                    }
                }
            }
        }
    }

    func symbol(_ t: Rueckfrage.Teilfrage, gewaehlt: Bool) -> String {
        t.mehrfach ? (gewaehlt ? "checkmark.square.fill" : "square") : (gewaehlt ? "largecircle.fill.circle" : "circle")
    }

    func zeile(symbol: String, titel: String, text: String, an: Bool, _ aktion: @escaping () -> Void) -> some View {
        HStack(alignment: .top, spacing: 10) {
            Image(systemName: symbol).font(.system(size: 15)).foregroundColor(an ? Farbe.text : Farbe.leise).frame(width: 18)
            VStack(alignment: .leading, spacing: 2) {
                Text(titel).font(.system(size: 13, weight: .semibold))
                if !text.isEmpty {
                    Text(text).font(.system(size: 12)).foregroundColor(Farbe.leise).fixedSize(horizontal: false, vertical: true)
                }
            }
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 10).padding(.vertical, 7)
        .background(Farbe.karte)
        .overlay(RoundedRectangle(cornerRadius: 8).stroke(an ? Farbe.text : Farbe.linie, lineWidth: an ? 1.5 : 1))
        .clipShape(RoundedRectangle(cornerRadius: 8))
        .contentShape(Rectangle())
        .onTapGesture(perform: aktion)
    }
}

struct KartenKnopf: View {
    enum Stil { case haupt, normal, gefahr }
    @ObservedObject var z: RueckfrageZustand
    let titel: String
    var hinweis = ""
    let stil: Stil
    var aktiv = false
    var gesperrt = false
    let aktion: () -> Void

    var hover: Bool { z.hover == titel && !gesperrt }

    static func stil(_ id: String) -> Stil { id == "erlauben" || id == "auto" ? .haupt : id == "ablehnen" ? .gefahr : .normal }

    var body: some View {
        VStack(alignment: .leading, spacing: 1) {
            Text(titel).font(.system(size: 13, weight: .semibold))
            if !hinweis.isEmpty {
                Text(hinweis).font(.system(size: 10.5, design: .monospaced)).opacity(0.75).lineLimit(1).truncationMode(.middle)
            }
        }
        .foregroundColor(stil == .haupt ? .white : stil == .gefahr ? Farbe.warn : Farbe.text)
        .padding(.horizontal, 14).padding(.vertical, hinweis.isEmpty ? 0 : 4)
        .frame(minWidth: 96, minHeight: 32)
        .frame(maxWidth: 320)
        .fixedSize()
        .background(stil == .haupt ? Farbe.text : Farbe.karte)
        .overlay(RoundedRectangle(cornerRadius: 8).stroke(
            stil == .gefahr ? Farbe.warn.opacity(hover ? 1 : 0.6) : (aktiv || hover ? Farbe.text : Farbe.linie),
            lineWidth: aktiv || hover ? 2 : 1))
        .clipShape(RoundedRectangle(cornerRadius: 8))
        .opacity(gesperrt ? 0.35 : 1)
        .contentShape(Rectangle())
        .onHover { drin in z.hover = drin ? titel : (z.hover == titel ? nil : z.hover) }
        .onTapGesture { if !gesperrt { aktion() } }
    }
}

// Textfeld der Karte (NSTextView wie das Antwortfeld im Panel). Enter schickt ab, Shift+Enter macht eine neue Zeile.
struct RueckfrageFeld: NSViewRepresentable {
    @Binding var text: String
    let abschicken: () -> Void

    func makeCoordinator() -> Koordinator { Koordinator(self) }

    func makeNSView(context: Context) -> AntwortText {
        let t = AntwortText(frame: NSRect(x: 0, y: 0, width: 200, height: 30))
        t.string = text
        t.isRichText = false
        t.allowsUndo = true
        t.font = .systemFont(ofSize: 13)
        t.textColor = NSColor(calibratedWhite: 0.09, alpha: 1)
        t.backgroundColor = .white
        t.insertionPointColor = NSColor(calibratedWhite: 0.09, alpha: 1)
        t.textContainerInset = NSSize(width: 5, height: 7)
        t.textContainer?.widthTracksTextView = true
        t.textContainer?.lineFragmentPadding = 2
        t.isVerticallyResizable = false
        t.isHorizontallyResizable = false
        t.isAutomaticQuoteSubstitutionEnabled = false
        t.isAutomaticDashSubstitutionEnabled = false
        t.wantsLayer = true
        t.layer?.cornerRadius = 7
        t.layer?.borderWidth = 1.5
        t.layer?.borderColor = NSColor(calibratedRed: 0.94, green: 0.54, blue: 0.14, alpha: 1).cgColor
        t.delegate = context.coordinator
        DispatchQueue.main.async {
            t.window?.makeFirstResponder(t)
            t.setSelectedRange(NSRange(location: (t.string as NSString).length, length: 0))
        }
        return t
    }

    func updateNSView(_ t: AntwortText, context: Context) {
        context.coordinator.eltern = self
        if t.string != text, t.window?.firstResponder !== t { t.string = text }
    }

    func sizeThatFits(_ vorschlag: ProposedViewSize, nsView t: AntwortText, context: Context) -> CGSize? {
        let b = vorschlag.width ?? 240
        return CGSize(width: b, height: t.hoehe(fuer: b))
    }

    final class Koordinator: NSObject, NSTextViewDelegate {
        var eltern: RueckfrageFeld
        init(_ e: RueckfrageFeld) { eltern = e }

        func textDidChange(_ n: Notification) {
            if let t = n.object as? NSTextView {
                eltern.text = t.string
                t.invalidateIntrinsicContentSize()
            }
        }

        func textView(_ t: NSTextView, doCommandBy sel: Selector) -> Bool {
            guard sel == #selector(NSResponder.insertNewline(_:)) else { return false }
            if NSApp.currentEvent?.modifierFlags.contains(.shift) == true {
                t.insertNewlineIgnoringFieldEditor(nil)
                return true
            }
            eltern.abschicken()
            return true
        }
    }
}
