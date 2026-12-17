import SwiftUI
import AppKit

// Reiter über dem Terminal: Chat, Log, Befehle, Agents aus Claudes Verlauf, dazu das echte Terminal.
// Das Terminal bleibt für Claudes Dialoge (Freigaben, Auswahlfragen): dann schaltet das Fenster selbst dorthin.

public enum Reiter: String, CaseIterable {
    case chat, befehle, agents, log, terminal

    public var titel: String {
        switch self {
        case .chat: return "Chat"
        case .log: return "Log"
        case .befehle: return "Befehle"
        case .agents: return "Agents"
        case .terminal: return "Terminal"
        }
    }
}

// Zustand der Listen, der ein Neuzeichnen überdauert (ohne @State, das braucht Makros).
public final class AnsichtZustand: ObservableObject {
    @Published var offen: Set<String> = []     // aufgeklappte Befehle
    @Published var kopiert: Int? = nil
    @Published var agentTeil: Reiter = .log    // Detail eines Subagenten: Log oder Befehle
    @Published var auftragOffen = false
    @Published var grossBild: String? = nil   // Bild in groß über dem Chat
    var unten: [String: Bool] = [:]            // je Liste: Nutzer steht unten (löst kein Neuzeichnen aus)
    var zaehler: [String: Int] = [:]           // je Liste: letzte Anzahl der Einträge (andere Session = weniger Einträge)
}

public final class ReiterZustand: ObservableObject {
    @Published public private(set) var aktiv: Reiter = .chat
    @Published public private(set) var dialog = false   // Claude zeigt im Terminal einen Dialog
    var vorDialog: Reiter? = nil
    public var gewechselt: ((Reiter) -> Void)?
    public let ansicht = AnsichtZustand()

    public init() {}

    func setzen(_ r: Reiter) {
        guard r != aktiv else { return }
        aktiv = r
        gewechselt?(r)
    }

    // Wahl des Nutzers: danach kein automatisches Zurück mehr.
    public func waehlen(_ r: Reiter) {
        vorDialog = nil
        setzen(r)
    }

    // Dialog erscheint: aufs Terminal. Dialog weg: zurück zum Reiter davor, wenn der Nutzer inzwischen nichts gewählt hat.
    public func dialogSetzen(_ an: Bool) {
        guard an != dialog else { return }
        dialog = an
        if an {
            if aktiv != .terminal {
                vorDialog = aktiv
                setzen(.terminal)
            }
        } else if let v = vorDialog {
            vorDialog = nil
            if aktiv == .terminal { setzen(v) }
        }
    }

    // Andere Session im Fenster: ein offener Dialog-Wechsel gilt nicht mehr.
    public func zuruecksetzen() {
        dialog = false
        if let v = vorDialog {
            vorDialog = nil
            setzen(v)
        }
    }
}

// MARK: - Reiterleiste

public struct ReiterLeiste: View {
    @ObservedObject var r: ReiterZustand
    @ObservedObject var m: Mitschrift
    public init(_ r: ReiterZustand, _ m: Mitschrift) {
        self.r = r
        self.m = m
    }

    public var body: some View {
        HStack(spacing: 2) {
            ForEach(Reiter.allCases.filter { $0 != .terminal }, id: \.self) { knopf($0) }
            Spacer(minLength: 0)
            knopf(.terminal)   // ganz rechts am Rand
        }
        .padding(.leading, 8).padding(.trailing, 0)
        .frame(height: 34)
        .background(Farbe.karte)
        .overlay(Rectangle().fill(Farbe.linie).frame(height: 1), alignment: .bottom)
    }

    func knopf(_ x: Reiter) -> some View {
        let an = r.aktiv == x
        let arbeiten = x == .agents ? m.arbeitendeAgents : 0
        return HStack(spacing: 5) {
            Text(x.titel).font(.system(size: 13, weight: an ? .semibold : .regular))
            if arbeiten > 0 {
                Text("\(arbeiten)")
                    .font(.system(size: 10, weight: .bold, design: .rounded))
                    .foregroundColor(.white)
                    .padding(.horizontal, 5).frame(minWidth: 16, minHeight: 16)
                    .background(Status.arbeitet)
                    .clipShape(Capsule())
            }
            if x == .terminal, r.dialog, !an {
                Circle().fill(Status.wartet).frame(width: 8, height: 8)
            }
        }
        .foregroundColor(an ? Farbe.text : Farbe.leise)
        .padding(.horizontal, 10)
        .frame(height: 33)
        .overlay(Rectangle().fill(an ? Farbe.text : Color.clear).frame(height: 2), alignment: .bottom)
        .contentShape(Rectangle())
        .onTapGesture { r.waehlen(x) }
    }
}

// Inhalt des gewählten Reiters. Im Reiter Terminal ist diese Fläche ausgeblendet.
public struct ReiterInhalt: View {
    @ObservedObject var r: ReiterZustand
    @ObservedObject var m: Mitschrift
    public init(_ r: ReiterZustand, _ m: Mitschrift) {
        self.r = r
        self.m = m
    }

    public var body: some View {
        Group {
            switch r.aktiv {
            case .chat: ChatAnsicht(m: m, z: r.ansicht)
            case .log: LogListe(schluessel: "log", eintraege: m.log, z: r.ansicht)
            case .befehle: BefehlListe(schluessel: "befehle", eintraege: m.befehle, z: r.ansicht)
            case .agents: AgentsAnsicht(m: m, z: r.ansicht)
            case .terminal: Color.white
            }
        }
        .id(m.sitzungID + "/" + r.aktiv.rawValue)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Color.white)
        .foregroundColor(Farbe.text)
    }
}

// MARK: - Liste, die unten bleibt

struct EndeY: PreferenceKey {
    // Ohne Meldung (Ende nicht geladen) gilt: nicht unten.
    static var defaultValue: CGFloat = .greatestFiniteMagnitude
    static func reduce(value: inout CGFloat, nextValue: () -> CGFloat) { value = nextValue() }
}

// Neue Einträge scrollen mit, solange der Nutzer unten ist. Wer hochscrollt, bleibt stehen.
struct FolgeListe<Inhalt: View>: View {
    let schluessel: String
    let anzahl: Int
    var abstand: CGFloat = 12
    let z: AnsichtZustand
    @ViewBuilder var inhalt: () -> Inhalt

    var unten: Bool {
        get { z.unten[schluessel] ?? true }
        nonmutating set { z.unten[schluessel] = newValue }
    }

    // Die Liste baut ihre Zeilen erst beim Scrollen auf: der erste Sprung ans Ende landet davor. Weitere Sprünge treffen genau.
    func nachUnten(_ leser: ScrollViewProxy, erzwingen: Bool) {
        let pausen: [Double] = erzwingen ? [0, 0.1, 0.3, 0.7, 1.2, 2, 3.5] : [0]   // große Verläufe brauchen länger, bis die Zeilen stehen
        for p in pausen {
            DispatchQueue.main.asyncAfter(deadline: .now() + p) {
                if erzwingen || unten { leser.scrollTo("ende", anchor: .bottom) }
            }
        }
        if erzwingen { DispatchQueue.main.asyncAfter(deadline: .now() + 3.6) { unten = true } }
    }

    var body: some View {
        GeometryReader { aussen in
            ScrollViewReader { leser in
                ScrollView(.vertical) {
                    LazyVStack(alignment: .leading, spacing: abstand) {
                        inhalt()
                        Color.clear.frame(height: 1).id("ende")
                            .background(GeometryReader { g in
                                Color.clear.preference(key: EndeY.self, value: g.frame(in: .named("folge")).maxY)
                            })
                    }
                    .padding(.horizontal, 16).padding(.vertical, 12)
                }
                .coordinateSpace(name: "folge")
                .onPreferenceChange(EndeY.self) { y in
                    let u = y <= aussen.size.height + 60
                    if u != unten { unten = u }
                }
                .onChange(of: anzahl) { neu in
                    let alt = z.zaehler[schluessel] ?? 0
                    z.zaehler[schluessel] = neu
                    // Leere Liste füllt sich oder weniger Einträge als vorher: andere Session geladen, also ans Ende.
                    if alt == 0 || neu < alt { unten = true; nachUnten(leser, erzwingen: true) }
                    else if unten { nachUnten(leser, erzwingen: false) }
                }
                .onAppear {
                    z.zaehler[schluessel] = anzahl
                    unten = true
                    nachUnten(leser, erzwingen: true)
                }
            }
        }
    }
}

enum Uhr {
    static let format: DateFormatter = {
        let f = DateFormatter()
        f.dateFormat = "HH:mm"
        return f
    }()
    static func text(_ d: Date?) -> String { d.map { format.string(from: $0) } ?? "" }
}

// MARK: - Chat

struct ChatAnsicht: View {
    @ObservedObject var m: Mitschrift
    @ObservedObject var z: AnsichtZustand

    var wartende: [Ausstehend] { m.ausstehend.filter { $0.sitzung == m.sitzungID } }
    // Der Chat zeigt Arbeit, sobald der Verlauf, das Terminal oder eine eben gesendete Nachricht darauf hinweist.
    // Beendete Sessions (kein Prozess) zeigen kein „arbeitet“, auch wenn der Verlauf mitten in einer Runde endet.
    var arbeitet: Bool { !m.beendet && (m.laeuft || m.terminalStatus != nil || !wartende.isEmpty) }

    var body: some View {
        FolgeListe(schluessel: "chat", anzahl: (m.chat.count + wartende.count) * 2 + (arbeitet ? 1 : 0), abstand: 16, z: z) {
            if m.abMitte {
                HStack(spacing: 6) {
                    Image(systemName: "arrow.up.circle").font(.system(size: 12, weight: .semibold))
                    Text(m.laedtAeltere ? "lädt …" : "Ältere Nachrichten laden").font(.system(size: 12, weight: .semibold))
                }
                .foregroundColor(Farbe.leise)
                .padding(.vertical, 4)
                .contentShape(Rectangle())
                .onTapGesture { m.aeltereLaden() }
                // Ganz oben angekommen: automatisch weiter zurück, aber nur wenn du hochgescrollt hast.
                // Direkt nach dem Öffnen (Liste steht noch unten) lädt nichts nach, sonst springt die Ansicht in die Mitte.
                .onAppear { DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) { if z.unten["chat"] == false { m.aeltereLaden() } } }
            }
            ForEach(m.chat) { e in ChatZeile(e: e, z: z) }
            ForEach(wartende) { p in
                VStack(alignment: .trailing, spacing: 2) {
                    ChatZeile(e: ChatEintrag(id: p.id, vonNutzer: true, text: p.text, zeit: p.zeit), z: z)
                    Text("wartet auf Claude").font(.system(size: 10, weight: .semibold)).foregroundColor(Farbe.leise)
                }
                .frame(maxWidth: .infinity, alignment: .trailing)
            }
            if arbeitet { ArbeitetZeile(text: m.zwischen ?? (m.terminalStatus == nil && !wartende.isEmpty ? "wartet auf Claude" : nil), status: m.terminalStatus) }
        }
        .overlay { grossAnsicht }
        .onChange(of: m.sitzungID) { _ in z.offen = z.offen.filter { !$0.hasPrefix("zw") && !$0.hasPrefix("pj") } }   // ID-Nummern gelten je Session
    }

    // Klick auf eine Vorschau: das Bild groß über dem Chat, Klick schließt.
    @ViewBuilder var grossAnsicht: some View {
        if let pfad = z.grossBild, let bild = BildCache.gross(pfad) {
            ZStack(alignment: .topTrailing) {
                Color.black.opacity(0.6).onTapGesture { z.grossBild = nil }
                Image(nsImage: bild).resizable().scaledToFit()
                    .padding(36)
                    .shadow(color: .black.opacity(0.35), radius: 14)
                    .onTapGesture { z.grossBild = nil }
                Image(systemName: "xmark.circle.fill")
                    .font(.system(size: 24)).foregroundColor(.white)
                    .padding(14)
                    .contentShape(Rectangle())
                    .onTapGesture { z.grossBild = nil }
            }
        }
    }
}

// Kleine Vorschau eines Bildes in einer Nachricht. Klick zeigt es groß.
struct BildVorschau: View {
    let pfad: String
    @ObservedObject var z: AnsichtZustand
    var body: some View {
        if let b = BildCache.vorschau(pfad) {
            Image(nsImage: b).resizable().scaledToFit()
                .frame(maxHeight: 84)
                .clipShape(RoundedRectangle(cornerRadius: 8))
                .overlay(RoundedRectangle(cornerRadius: 8).stroke(Farbe.linie))
                .contentShape(Rectangle())
                .onTapGesture { z.grossBild = pfad }
                .help("Groß anzeigen")
        }
    }
}

struct ChatZeile: View {
    let e: ChatEintrag
    @ObservedObject var z: AnsichtZustand
    var kopiert: Bool { z.kopiert == e.id }
    var schluessel: String { "zw\(e.id)" }

    var body: some View {
        if e.vonNutzer {
            let teile = PanelAnhang.trennen(e.text)
            let bilder = BildPfade.gefunden(teile.text).filter { FileManager.default.fileExists(atPath: $0) }
            let text = bilder.isEmpty ? teile.text : BildPfade.ohne(bilder, in: teile.text)
            HStack {
                Spacer(minLength: 90)
                VStack(alignment: .trailing, spacing: 3) {
                    if !text.isEmpty || (teile.json == nil && bilder.isEmpty) {
                        Text(text)
                            .font(.system(size: 13))
                            .textSelection(.enabled)
                            .fixedSize(horizontal: false, vertical: true)
                            .padding(.horizontal, 12).padding(.vertical, 8)
                            .background(Farbe.hex(0xE6ECF8))
                            .clipShape(RoundedRectangle(cornerRadius: 12))
                    }
                    if !bilder.isEmpty {
                        HStack(spacing: 6) { ForEach(bilder, id: \.self) { BildVorschau(pfad: $0, z: z) } }
                    }
                    if let json = teile.json { panelJSON(json) }
                    Text(Uhr.text(e.zeit)).font(.system(size: 10, design: .monospaced)).foregroundColor(Farbe.leise)
                }
            }
        } else if e.zwischen && !z.offen.contains(schluessel) {
            // Zwischennachricht mitten in der Runde: eine Zeile, Klick klappt auf.
            HStack(spacing: 6) {
                Image(systemName: "chevron.right").font(.system(size: 9, weight: .bold))
                Text((e.text.split(separator: "\n").first.map(String.init) ?? "").replacingOccurrences(of: "**", with: "").replacingOccurrences(of: "`", with: "").trimmingCharacters(in: CharacterSet(charactersIn: "# "))).font(.system(size: 12)).lineLimit(1).truncationMode(.tail)
            }
            .foregroundColor(Farbe.leise)
            .padding(.trailing, 40)
            .frame(maxWidth: .infinity, alignment: .leading)
            .contentShape(Rectangle())
            .onTapGesture { z.offen.insert(schluessel) }
        } else {
            VStack(alignment: .leading, spacing: 5) {
                if e.zwischen {
                    HStack(spacing: 6) {
                        Image(systemName: "chevron.down").font(.system(size: 9, weight: .bold))
                        Text("Zwischennachricht").font(.system(size: 11, weight: .semibold))
                    }
                    .foregroundColor(Farbe.leise)
                    .contentShape(Rectangle())
                    .onTapGesture { z.offen.remove(schluessel) }
                }
                MarkdownAnsicht(e.text)
                HStack(spacing: 8) {
                    Text(Uhr.text(e.zeit)).font(.system(size: 10, design: .monospaced))
                    Image(systemName: kopiert ? "checkmark" : "doc.on.doc")
                        .font(.system(size: 10, weight: .semibold))
                        .frame(width: 18, height: 16)
                        .contentShape(Rectangle())
                        .onTapGesture(perform: kopieren)
                        .help("Kopieren")
                }
                .foregroundColor(Farbe.leise)
            }
            .padding(.trailing, 40)
        }
    }

    // Panel-Rückmeldungen als JSON: standardmäßig eine Zeile, Klick klappt auf.
    @ViewBuilder func panelJSON(_ json: String) -> some View {
        let k = "pj\(e.id)"
        let n = PanelAnhang.anzahl(json)
        let offen = z.offen.contains(k)
        VStack(alignment: .trailing, spacing: 4) {
            HStack(spacing: 6) {
                Image(systemName: offen ? "chevron.down" : "chevron.right").font(.system(size: 9, weight: .bold))
                Text(n > 0 ? "Rückmeldungen aus dem Panel (\(n))" : "Rückmeldungen aus dem Panel").font(.system(size: 11, weight: .semibold))
            }
            .foregroundColor(Farbe.leise)
            .contentShape(Rectangle())
            .onTapGesture { if offen { z.offen.remove(k) } else { z.offen.insert(k) } }
            if offen {
                Text(json)
                    .font(.system(size: 11.5, design: .monospaced))
                    .textSelection(.enabled)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.horizontal, 10).padding(.vertical, 8)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(Farbe.flaeche)
                    .clipShape(RoundedRectangle(cornerRadius: 8))
            }
        }
    }

    func kopieren() {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(e.text, forType: .string)
        z.kopiert = e.id
        let id = e.id
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.2) { [z] in if z.kopiert == id { z.kopiert = nil } }
    }
}

// Runde läuft: grüner Punkt, dazu die Arbeitszeile des Terminals (Status) und der Text, den Claude zuletzt geschrieben hat.
struct ArbeitetZeile: View {
    let text: String?
    var status: String? = nil
    var body: some View {
        if let st = status {
            VStack(alignment: .leading, spacing: 4) {
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    Circle().fill(Status.arbeitet).frame(width: 8, height: 8)
                    Text("arbeitet").font(.system(size: 12, weight: .semibold)).foregroundColor(Status.arbeitet)
                    Text(st).font(.system(size: 12)).foregroundColor(Farbe.leise).lineLimit(1).truncationMode(.tail)
                }
                if let t = text {
                    // Der laufende Text bleibt lesbar, auch während ein langer Befehl läuft.
                    Text(t).font(.system(size: 12)).foregroundColor(Farbe.leise).lineLimit(12).truncationMode(.tail).padding(.leading, 16)
                }
            }
        } else {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Circle().fill(Status.arbeitet).frame(width: 8, height: 8)
                Text("arbeitet").font(.system(size: 12, weight: .semibold)).foregroundColor(Status.arbeitet)
                if let t = text {
                    Text(t).font(.system(size: 12)).foregroundColor(Farbe.leise).lineLimit(12).truncationMode(.tail)
                }
            }
        }
    }
}

// MARK: - Log

struct LogListe: View {
    let schluessel: String
    let eintraege: [LogEintrag]
    let z: AnsichtZustand
    var body: some View {
        FolgeListe(schluessel: schluessel, anzahl: eintraege.count, abstand: 10, z: z) {
            ForEach(eintraege) { LogZeile(e: $0) }
        }
    }
}

struct LogZeile: View {
    let e: LogEintrag
    var body: some View {
        if e.vonNutzer {
            HStack(alignment: .top, spacing: 8) {
                Image(systemName: "chevron.right").font(.system(size: 10, weight: .heavy)).padding(.top, 3)
                Text(e.text).font(.system(size: 12, weight: .medium)).lineLimit(2).truncationMode(.tail)
                Spacer(minLength: 0)
                Text(Uhr.text(e.zeit)).font(.system(size: 10, design: .monospaced))
            }
            .foregroundColor(Farbe.leise)
            .padding(.horizontal, 10).padding(.vertical, 7)
            .background(Farbe.flaeche)
            .clipShape(RoundedRectangle(cornerRadius: 8))
            .padding(.top, 6)
        } else {
            HStack(alignment: .top, spacing: 10) {
                Text(Uhr.text(e.zeit))
                    .font(.system(size: 11, design: .monospaced)).foregroundColor(Farbe.leise)
                    .frame(width: 38, alignment: .leading).padding(.top, 1)
                MarkdownAnsicht(e.text)
            }
        }
    }
}

// MARK: - Befehle

struct BefehlListe: View {
    let schluessel: String
    let eintraege: [BefehlEintrag]
    @ObservedObject var z: AnsichtZustand

    var body: some View {
        FolgeListe(schluessel: schluessel, anzahl: eintraege.count, abstand: 6, z: z) {
            ForEach(eintraege) { e in
                let k = "\(schluessel)/\(e.id)"
                BefehlZeile(e: e, offen: z.offen.contains(k)) {
                    if z.offen.contains(k) { z.offen.remove(k) } else { z.offen.insert(k) }
                }
            }
        }
        .background(Farbe.flaeche)
    }
}

struct BefehlZeile: View {
    let e: BefehlEintrag
    let offen: Bool
    let umschalten: () -> Void

    static func zeilen(_ t: String) -> Int { t.split(separator: "\n", omittingEmptySubsequences: false).count }
    // Die ersten n Zeilen mit Inhalt.
    static func anfang(_ t: String, _ n: Int) -> String {
        let z = t.split(separator: "\n").filter { !$0.trimmingCharacters(in: .whitespaces).isEmpty }
        return z.count <= n && zeilen(t) <= n ? t : z.prefix(n).joined(separator: "\n") + (z.count > n ? "\n…" : "")
    }

    // Ergebnis zeigen: Shell immer, andere Werkzeuge nur bei Fehler oder aufgeklappt.
    var ergebnis: String? {
        guard let r = e.ergebnis, !r.isEmpty else { return nil }
        if e.istShell || e.fehler { return offen ? r : BefehlZeile.anfang(r, 3) }
        return offen ? r : nil
    }
    var aufklappbar: Bool {
        BefehlZeile.zeilen(e.titel) > 3 || (e.ergebnis.map { e.istShell || e.fehler ? BefehlZeile.zeilen($0) > 3 : !$0.isEmpty } ?? false)
    }

    var body: some View {
        HStack(alignment: .top, spacing: 9) {
            zustand.frame(width: 16, height: 18)
            VStack(alignment: .leading, spacing: 5) {
                if e.istShell {
                    if !e.beschreibung.isEmpty {
                        Text(e.beschreibung).font(.system(size: 13, weight: .semibold)).fixedSize(horizontal: false, vertical: true)
                    }
                    Text(e.titel)
                        .font(.system(size: 12, design: .monospaced))
                        .lineLimit(offen ? nil : 3)
                        .fixedSize(horizontal: false, vertical: true)
                        .padding(.horizontal, 8).padding(.vertical, 5)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .background(Farbe.flaeche)
                        .clipShape(RoundedRectangle(cornerRadius: 6))
                } else {
                    HStack(alignment: .firstTextBaseline, spacing: 7) {
                        Text(e.name)
                            .font(.system(size: 11, weight: .semibold))
                            .padding(.horizontal, 6).padding(.vertical, 2)
                            .background(Farbe.flaeche)
                            .clipShape(RoundedRectangle(cornerRadius: 5))
                        Text(e.titel)
                            .font(.system(size: 12, design: .monospaced))
                            .lineLimit(offen ? nil : 2)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
                if let r = ergebnis {
                    Text(r)
                        .font(.system(size: 11, design: .monospaced))
                        .foregroundColor(e.fehler ? Farbe.warn : Farbe.leise)
                        .fixedSize(horizontal: false, vertical: true)
                        .padding(.leading, 8)
                        .overlay(Rectangle().fill(e.fehler ? Farbe.warn : Farbe.linie).frame(width: 2), alignment: .leading)
                }
            }
            .textSelection(.enabled)
            Spacer(minLength: 0)
            HStack(spacing: 2) {
                Text(Uhr.text(e.zeit)).font(.system(size: 10, design: .monospaced)).foregroundColor(Farbe.leise)
                Image(systemName: offen ? "chevron.up" : "chevron.down")
                    .font(.system(size: 10, weight: .bold))
                    .foregroundColor(Farbe.leise)
                    .frame(width: 22, height: 18)
                    .contentShape(Rectangle())
                    .onTapGesture(perform: umschalten)
                    .opacity(aufklappbar ? 1 : 0)
                    .allowsHitTesting(aufklappbar)
            }
        }
        .padding(.horizontal, 10).padding(.vertical, e.istShell ? 10 : 7)
        .background(Farbe.karte)
        .overlay(RoundedRectangle(cornerRadius: 8).stroke(e.fehler ? Farbe.warn.opacity(0.55) : Farbe.linie))
        .clipShape(RoundedRectangle(cornerRadius: 8))
    }

    @ViewBuilder var zustand: some View {
        if e.ergebnis == nil {
            Circle().fill(Status.arbeitet).frame(width: 8, height: 8)
        } else if e.fehler {
            Image(systemName: "xmark").font(.system(size: 11, weight: .heavy)).foregroundColor(Farbe.warn)
        } else {
            Image(systemName: "checkmark").font(.system(size: 11, weight: .bold)).foregroundColor(Status.ruhig)
        }
    }
}

// MARK: - Agents

struct AgentsAnsicht: View {
    @ObservedObject var m: Mitschrift
    let z: AnsichtZustand

    var body: some View {
        if let id = m.agentOffen, let a = m.agents.first(where: { $0.id == id }) {
            AgentDetail(a: a, z: z) { m.agentOffen = nil }.id(a.id)
        } else {
            ScrollView(.vertical) {
                LazyVStack(spacing: 8) {
                    ForEach(m.agents) { a in
                        AgentKarte(a: a)
                            .contentShape(Rectangle())
                            .onTapGesture {
                                z.agentTeil = .log
                                z.auftragOffen = false
                                m.agentOffen = a.id
                            }
                    }
                }
                .padding(14)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(Farbe.flaeche)
        }
    }
}

enum AgentFarbe {
    static func farbe(_ z: AgentInfo.Zustand) -> Color { z == .arbeitet ? Status.arbeitet : Status.ruhig }
}

struct AgentKarte: View {
    let a: AgentInfo
    var body: some View {
        HStack(spacing: 11) {
            Circle().fill(AgentFarbe.farbe(a.zustand)).frame(width: 10, height: 10)
            VStack(alignment: .leading, spacing: 4) {
                Text(a.beschreibung).font(.system(size: 13, weight: .semibold)).lineLimit(1).truncationMode(.tail)
                HStack(spacing: 7) {
                    Text(a.zustand.rawValue).font(.system(size: 11, weight: .semibold)).foregroundColor(AgentFarbe.farbe(a.zustand))
                    if !a.typ.isEmpty {
                        Text(a.typ).font(.system(size: 11, weight: .medium))
                            .padding(.horizontal, 6).padding(.vertical, 1)
                            .background(Farbe.flaeche)
                            .clipShape(RoundedRectangle(cornerRadius: 5))
                    }
                    if !a.modell.isEmpty { Text(a.modell).font(.system(size: 11)).foregroundColor(Farbe.leise) }
                }
            }
            Spacer(minLength: 8)
            VStack(alignment: .trailing, spacing: 4) {
                Text(a.befehle.count == 1 ? "1 Befehl" : "\(a.befehle.count) Befehle").font(.system(size: 11, weight: .semibold))
                Text("\(Uhr.text(a.start)) – \(Uhr.text(a.letzte))").font(.system(size: 11, design: .monospaced)).foregroundColor(Farbe.leise)
            }
            Image(systemName: "chevron.right").font(.system(size: 11, weight: .bold)).foregroundColor(Farbe.leise)
        }
        .padding(.horizontal, 12).padding(.vertical, 10)
        .background(Farbe.karte)
        .overlay(RoundedRectangle(cornerRadius: 10).stroke(Farbe.linie))
        .clipShape(RoundedRectangle(cornerRadius: 10))
    }
}

struct AgentDetail: View {
    let a: AgentInfo
    @ObservedObject var z: AnsichtZustand
    let zurueck: () -> Void

    var teil: Reiter {
        get { z.agentTeil }
        nonmutating set { z.agentTeil = newValue }
    }
    var auftragOffen: Bool {
        get { z.auftragOffen }
        nonmutating set { z.auftragOffen = newValue }
    }

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 10) {
                Image(systemName: "chevron.left")
                    .font(.system(size: 13, weight: .bold))
                    .frame(width: 28, height: 28)
                    .contentShape(Rectangle())
                    .onTapGesture(perform: zurueck)
                Circle().fill(AgentFarbe.farbe(a.zustand)).frame(width: 9, height: 9)
                Text(a.beschreibung).font(.system(size: 13, weight: .semibold)).lineLimit(1).truncationMode(.tail)
                if !a.modell.isEmpty { Text(a.modell).font(.system(size: 11)).foregroundColor(Farbe.leise) }
                Spacer(minLength: 8)
                // Gleiches Design wie die Reiterleiste oben: aktiver Reiter fett und unterstrichen.
                HStack(spacing: 2) {
                    ForEach([Reiter.log, .befehle], id: \.self) { t in
                        let an = teil == t
                        HStack(spacing: 5) {
                            Text(t == .log ? "Log" : "Befehle").font(.system(size: 13, weight: an ? .semibold : .regular))
                            if t == .befehle, !a.befehle.isEmpty {
                                Text("\(a.befehle.count)")
                                    .font(.system(size: 10, weight: .bold, design: .rounded))
                                    .foregroundColor(an ? Farbe.text : Farbe.leise)
                                    .padding(.horizontal, 5).frame(minWidth: 16, minHeight: 16)
                                    .background(Farbe.flaeche)
                                    .clipShape(Capsule())
                            }
                        }
                        .foregroundColor(an ? Farbe.text : Farbe.leise)
                        .padding(.horizontal, 10)
                        .frame(height: 42)
                        .overlay(Rectangle().fill(an ? Farbe.text : Color.clear).frame(height: 2), alignment: .bottom)
                        .contentShape(Rectangle())
                        .onTapGesture { teil = t }
                    }
                }
            }
            .padding(.leading, 10)
            .padding(.trailing, 8)
            .frame(height: 42)
            .overlay(Rectangle().fill(Farbe.linie).frame(height: 1), alignment: .bottom)

            if !a.auftrag.isEmpty {
                VStack(alignment: .leading, spacing: 4) {
                    HStack(spacing: 5) {
                        Text("Auftrag").font(.system(size: 11, weight: .semibold))
                        Image(systemName: auftragOffen ? "chevron.up" : "chevron.down").font(.system(size: 9, weight: .bold))
                        Spacer()
                    }
                    .foregroundColor(Farbe.leise)
                    .contentShape(Rectangle())
                    .onTapGesture { auftragOffen.toggle() }
                    if auftragOffen {
                        ScrollView(.vertical) {
                            Text(a.auftrag).font(.system(size: 12)).textSelection(.enabled)
                                .frame(maxWidth: .infinity, alignment: .leading)
                        }
                        .frame(maxHeight: 220)
                    } else {
                        Text(a.auftrag).font(.system(size: 12)).lineLimit(2).truncationMode(.tail)
                            .frame(maxWidth: .infinity, alignment: .leading)
                    }
                }
                .padding(.horizontal, 16).padding(.vertical, 8)
                .background(Farbe.flaeche)
                .overlay(Rectangle().fill(Farbe.linie).frame(height: 1), alignment: .bottom)
            }

            if teil == .log {
                LogListe(schluessel: "agent-log/\(a.id)", eintraege: a.log, z: z)
            } else {
                BefehlListe(schluessel: "agent-befehle/\(a.id)", eintraege: a.befehle, z: z)
            }
        }
    }
}

// MARK: - Einfaches Markdown: Fett, Kursiv, Code, Links, Überschriften, Listen, Zitate, Tabellen, Codeblöcke.
// Zeilen mit &1 … &6 am Anfang bekommen links einen Streifen in der Blockfarbe.

struct MdBlock: Equatable {
    enum Art { case absatz, ueberschrift, punkt, code, zitat, tabelle, linie }
    var art: Art
    var text = ""
    var ebene = 0              // Überschrift: 1–6, Punkt: Einrückung
    var marke = ""             // Punkt: „•“ oder „1.“
    var zeilen: [[String]] = []
    var farbe: String? = nil
}

enum Markdown {
    static func bloecke(_ text: String) -> [MdBlock] {
        var aus: [MdBlock] = []
        var absatz: [String] = []
        var absatzFarbe: String? = nil
        var code: [String]? = nil
        var codeFarbe: String? = nil
        var tabelle: [[String]] = []
        var tabelleFarbe: String? = nil

        func absatzFertig() {
            if !absatz.isEmpty { aus.append(MdBlock(art: .absatz, text: absatz.joined(separator: "\n"), farbe: absatzFarbe)) }
            absatz = []
        }
        func tabelleFertig() {
            let z = tabelle.filter { !$0.allSatisfy { c in !c.isEmpty && c.allSatisfy { ":-".contains($0) } } }
            if !z.isEmpty { aus.append(MdBlock(art: .tabelle, zeilen: z, farbe: tabelleFarbe)) }
            tabelle = []
        }

        for roh in text.components(separatedBy: "\n") {
            var z = roh
            var farbe: String? = nil
            if z.hasPrefix("&"), let c = z.dropFirst().first, "123456".contains(c) {
                farbe = String(c)
                z = String(z.dropFirst(2))
            }
            let t = z.trimmingCharacters(in: .whitespaces)
            if code != nil {
                if t.hasPrefix("```") {
                    aus.append(MdBlock(art: .code, text: code!.joined(separator: "\n"), farbe: codeFarbe))
                    code = nil
                } else {
                    code!.append(z)
                }
                continue
            }
            if t.hasPrefix("|") {
                absatzFertig()
                if tabelle.isEmpty { tabelleFarbe = farbe }
                tabelle.append(zellen(t))
                continue
            }
            tabelleFertig()
            if t.hasPrefix("```") {
                absatzFertig()
                code = []
                codeFarbe = farbe
                continue
            }
            if t.isEmpty {
                absatzFertig()
                continue
            }
            if var h = ueberschrift(t) {
                absatzFertig()
                h.farbe = farbe
                aus.append(h)
                continue
            }
            if t == "---" || t == "***" || t == "___" {
                absatzFertig()
                aus.append(MdBlock(art: .linie))
                continue
            }
            if var p = punkt(z) {
                absatzFertig()
                p.farbe = farbe
                aus.append(p)
                continue
            }
            if t.hasPrefix(">") {
                absatzFertig()
                aus.append(MdBlock(art: .zitat, text: t.dropFirst().trimmingCharacters(in: .whitespaces), farbe: farbe))
                continue
            }
            if farbe != absatzFarbe { absatzFertig() }
            if absatz.isEmpty { absatzFarbe = farbe }
            absatz.append(t)
        }
        absatzFertig()
        tabelleFertig()
        if let c = code { aus.append(MdBlock(art: .code, text: c.joined(separator: "\n"), farbe: codeFarbe)) }
        return aus
    }

    static func zellen(_ t: String) -> [String] {
        var s = Substring(t)
        if s.hasPrefix("|") { s = s.dropFirst() }
        if s.hasSuffix("|") { s = s.dropLast() }
        return s.split(separator: "|", omittingEmptySubsequences: false).map { $0.trimmingCharacters(in: .whitespaces) }
    }

    static func ueberschrift(_ t: String) -> MdBlock? {
        let n = t.prefix(while: { $0 == "#" }).count
        guard (1...6).contains(n), t.dropFirst(n).first == " " else { return nil }
        return MdBlock(art: .ueberschrift, text: t.dropFirst(n).trimmingCharacters(in: .whitespaces), ebene: n)
    }

    static func punkt(_ z: String) -> MdBlock? {
        let leer = z.prefix(while: { $0 == " " || $0 == "\t" }).count
        let rest = z.dropFirst(leer)
        let ebene = min(4, leer / 2)
        for m in ["- ", "* ", "+ "] where rest.hasPrefix(m) {
            return MdBlock(art: .punkt, text: rest.dropFirst(2).trimmingCharacters(in: .whitespaces), ebene: ebene, marke: "•")
        }
        let ziffern = rest.prefix(while: { $0.isNumber })
        guard (1...3).contains(ziffern.count) else { return nil }
        let danach = rest.dropFirst(ziffern.count)
        guard let p = danach.first, p == "." || p == ")", danach.dropFirst().first == " " else { return nil }
        return MdBlock(art: .punkt, text: danach.dropFirst(2).trimmingCharacters(in: .whitespaces), ebene: ebene, marke: ziffern + ".")
    }

    // Inline: Fett, Kursiv, Code, Links. Code bekommt Schreibmaschinenschrift auf grauem Grund.
    static func zeile(_ s: String, _ groesse: CGFloat) -> AttributedString {
        var opt = AttributedString.MarkdownParsingOptions(interpretedSyntax: .inlineOnlyPreservingWhitespace)
        opt.failurePolicy = .returnPartiallyParsedIfPossible
        var a = (try? AttributedString(markdown: s, options: opt)) ?? AttributedString(s)
        for lauf in a.runs where lauf.inlinePresentationIntent?.contains(.code) == true {
            a[lauf.range].font = .system(size: groesse - 1, design: .monospaced)
            a[lauf.range].backgroundColor = Farbe.hex(0xECEEF2)
        }
        return a
    }
}

struct MarkdownAnsicht: View {
    let bloecke: [MdBlock]
    let groesse: CGFloat

    init(_ text: String, groesse: CGFloat = 13) {
        bloecke = Markdown.bloecke(text)
        self.groesse = groesse
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 5) {
            ForEach(Array(bloecke.enumerated()), id: \.offset) { _, b in
                if let f = b.farbe {
                    block(b)
                        .padding(.leading, 11)
                        .background(alignment: .leading) {
                            RoundedRectangle(cornerRadius: 1.5).fill(Farbe.block[f] ?? Farbe.linie).frame(width: 3)
                        }
                } else {
                    block(b)
                }
            }
        }
        .textSelection(.enabled)
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    @ViewBuilder func block(_ b: MdBlock) -> some View {
        switch b.art {
        case .absatz:
            Text(Markdown.zeile(b.text, groesse)).font(.system(size: groesse)).fixedSize(horizontal: false, vertical: true)
        case .ueberschrift:
            Text(Markdown.zeile(b.text, groesse + 1))
                .font(.system(size: b.ebene <= 2 ? groesse + 2 : groesse + 1, weight: .bold))
                .fixedSize(horizontal: false, vertical: true)
                .padding(.top, 3)
        case .punkt:
            HStack(alignment: .firstTextBaseline, spacing: 6) {
                Text(b.marke).font(.system(size: groesse, weight: b.marke == "•" ? .bold : .regular)).foregroundColor(Farbe.leise)
                Text(Markdown.zeile(b.text, groesse)).font(.system(size: groesse)).fixedSize(horizontal: false, vertical: true)
            }
            .padding(.leading, CGFloat(b.ebene) * 16)
        case .code:
            Text(b.text)
                .font(.system(size: groesse - 1, design: .monospaced))
                .fixedSize(horizontal: false, vertical: true)
                .padding(.horizontal, 10).padding(.vertical, 7)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(Farbe.flaeche)
                .clipShape(RoundedRectangle(cornerRadius: 6))
        case .zitat:
            Text(Markdown.zeile(b.text, groesse)).font(.system(size: groesse)).foregroundColor(Farbe.leise)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.leading, 10)
                .overlay(Rectangle().fill(Farbe.linie).frame(width: 3), alignment: .leading)
        case .tabelle:
            Grid(alignment: .leading, horizontalSpacing: 14, verticalSpacing: 5) {
                ForEach(Array(b.zeilen.enumerated()), id: \.offset) { i, z in
                    GridRow {
                        ForEach(Array(z.enumerated()), id: \.offset) { _, c in
                            Text(Markdown.zeile(c, groesse - 1))
                                .font(.system(size: groesse - 1, weight: i == 0 ? .semibold : .regular))
                                .fixedSize(horizontal: false, vertical: true)
                        }
                    }
                    if i == 0, b.zeilen.count > 1 { Rectangle().fill(Farbe.linie).frame(height: 1) }
                }
            }
            .padding(.horizontal, 10).padding(.vertical, 7)
            .background(Farbe.flaeche.opacity(0.7))
            .clipShape(RoundedRectangle(cornerRadius: 6))
        case .linie:
            Rectangle().fill(Farbe.linie).frame(height: 1).padding(.vertical, 3)
        }
    }
}
