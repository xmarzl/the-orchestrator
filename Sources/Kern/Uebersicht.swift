import SwiftUI
import AppKit
import UniformTypeIdentifiers

// Startansicht: Projekte als Karten (ein Projekt = ein Ordner). Im Projekt die Claude-Sessions untereinander,
// angepinnt, in eigenen Gruppen oder lose. Quelle der Sessions: `claude agents --json --all`.

public struct AgentSession: Identifiable, Equatable {
    public let id: String       // volle Session-ID
    public let kurz: String     // kurze ID für `claude attach`
    public let name: String
    public let cwd: String
    public let kind: String     // background | interactive
    public let state: String    // working | blocked | done | …
    public let startedAt: Double

    public init(id: String, kurz: String, name: String, cwd: String, kind: String, state: String, startedAt: Double) {
        self.id = id; self.kurz = kurz; self.name = name; self.cwd = cwd
        self.kind = kind; self.state = state; self.startedAt = startedAt
    }

    public var wartet: Bool { state == "blocked" }
    public var beendet: Bool { kind == "beendet" }
    public var arbeitet: Bool { state == "working" }
    var rang: Int { wartet ? 0 : arbeitet ? 1 : 2 }
    public var titel: String { name.isEmpty ? "Session \(kurz)" : name }

    public static func lesen(_ daten: Data) -> [AgentSession] {
        // Die Shell kann vor dem JSON etwas ausgeben: ab der ersten eckigen Klammer lesen.
        guard let anfang = daten.firstIndex(of: UInt8(ascii: "[")),
              let liste = (try? JSONSerialization.jsonObject(with: daten[anfang...])) as? [[String: Any]] else { return [] }
        return liste.compactMap { e in
            guard let id = e["sessionId"] as? String, let cwd = e["cwd"] as? String else { return nil }
            let start = (e["startedAt"] as? NSNumber)?.doubleValue ?? Double((e["startedAt"] as? String) ?? "") ?? 0
            return AgentSession(
                id: id, kurz: (e["id"] as? String) ?? String(id.prefix(8)), name: (e["name"] as? String) ?? "",
                cwd: cwd, kind: (e["kind"] as? String) ?? "", state: (e["state"] as? String) ?? "",
                startedAt: start / 1000)
        }
    }
}

// Eigene Gruppe in einem Projekt, zum Beispiel „Sprint 12“. Kein Ordner auf der Platte.
public struct Gruppe: Codable, Equatable, Identifiable {
    public var id: String
    public var name: String
    public var zu: Bool
    public var sessions: [String]
}

public final class Projekte: ObservableObject {
    @Published public var sessions: [AgentSession] = []
    @Published public var reihenfolge: [String]
    @Published public var offen: String? = nil      // geöffnetes Projekt, nil = Karten
    @Published public var hover: String? = nil
    @Published public var zieht: String? = nil
    @Published public var geladen = false
    @Published public var sessionFolge: [String: [String]] = [:]   // lose Sessions je Projekt in eigener Reihenfolge
    @Published public var gruppen: [String: [Gruppe]] = [:]
    @Published public var angepinnt: [String: [String]] = [:]
    @Published public var benennt: String? = nil    // Gruppe, deren Name gerade getippt wird
    @Published public var meldungOffen: Set<String> = []
    @Published public var ablage: String? = nil     // Gruppe, über der gerade eine Session schwebt
    // Reiter oben in der Übersicht: alle Projekte oder nur Sessions, die warten oder arbeiten.
    @Published public var ansicht: Ansicht = .projekte
    // Markierte Session: die zuletzt offene, Pfeiltasten wandern weiter, Enter öffnet.
    @Published public var markiert: String? = nil
    // Reiter im Projekt: alle Sessions oder nur die, die warten oder arbeiten.
    @Published public var nurAktivImProjekt = false

    public enum Ansicht: String { case projekte, aktiv }

    public var sessionOeffnen: ((AgentSession) -> Void)?
    public var neueSession: ((String, String?) -> Void)?             // Ordner, Name
    public var neueSessionInGruppe: ((String, String, String?) -> Void)?   // Ordner, Gruppe, Name
    // Neue Session erst benennen: Platzhalter-Zeile oben im Projekt oder unter der Gruppe. Enter startet sie.
    @Published public var entwurfPfad: String? = nil
    @Published public var entwurfGruppe: String? = nil
    @Published public var entwurfText = ""
    public var entwurfVorgabe = ""

    // In einer Gruppe steht der Gruppenname mit Bindestrich schon im Feld.
    public func entwurfBeginnen(_ pfad: String, gruppe: String?) {
        nurAktivImProjekt = false
        if let gruppe { gruppeAendern(gruppe, pfad: pfad) { $0.zu = false } }
        let name = gruppe.flatMap { g in gruppen[pfad]?.first { $0.id == g }?.name } ?? ""
        entwurfVorgabe = name.isEmpty ? "" : name + "-"
        entwurfText = entwurfVorgabe
        entwurfGruppe = gruppe
        entwurfPfad = pfad
    }

    // Ohne eigenen Namen startet nichts.
    public func entwurfFertig() {
        guard let pfad = entwurfPfad else { return }
        let name = entwurfText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty, name != entwurfVorgabe.trimmingCharacters(in: .whitespaces) else { return NSSound.beep() }
        let g = entwurfGruppe
        entwurfAbbrechen()
        if let g { neueSessionInGruppe?(pfad, g, name) } else { neueSession?(pfad, name) }
    }

    public func entwurfAbbrechen() {
        entwurfPfad = nil
        entwurfGruppe = nil
        entwurfText = ""
    }

    // Name der Gruppe, in der die Session liegt.
    public func gruppenName(_ id: String, pfad: String) -> String? {
        (gruppen[pfad] ?? []).first { $0.sessions.contains(id) }.map { $0.name.isEmpty ? "Gruppe" : $0.name }
    }
    @Published public var beendetOffen: Set<String> = []
    // Umbenennen: Session, deren Name gerade getippt wird, der Entwurf und neue Namen bis zur nächsten Abfrage.
    @Published public var umbenennt: String? = nil
    @Published public var umbenennText = ""
    @Published public var namen: [String: String] = [:]
    public var umbenennen: ((AgentSession, String) -> Void)?
    public var beenden: ((AgentSession) -> Void)?
    // Skill in einer Session starten: Session öffnen, dann „/<skill>“ an Claude schicken.
    public var skillStarten: ((AgentSession, String) -> Void)?
    public var skillsLesen: (AgentSession) -> [String] = { SkillListe.lesen(id: $0.id, cwd: $0.cwd) }
    // Aus der Liste entfernte Sessions. Der Verlauf bleibt, Claude Code kann sie weiter fortsetzen.
    @Published public var ausgeblendet: Set<String> = []

    public func ausblenden(_ id: String) {
        ausgeblendet.insert(id)
        if speichern { UserDefaults.standard.set(Array(ausgeblendet), forKey: "sessionAusgeblendet") }
    }

    public func einblenden(_ id: String) {
        ausgeblendet.remove(id)
        if speichern { UserDefaults.standard.set(Array(ausgeblendet), forKey: "sessionAusgeblendet") }
    }

    public func titel(_ s: AgentSession) -> String { namen[s.id] ?? s.titel }

    func umbenennenFertig(_ s: AgentSession) {
        let neu = umbenennText.trimmingCharacters(in: .whitespacesAndNewlines)
        umbenennt = nil
        guard !neu.isEmpty, neu != s.name else { return }
        namen[s.id] = neu
        umbenennen?(s, neu)
    }
    public var ordnerWaehlen: (() -> Void)?

    let speichern: Bool

    public init(reihenfolge: [String]? = nil) {
        speichern = reihenfolge == nil
        let d = UserDefaults.standard
        self.reihenfolge = reihenfolge ?? (d.stringArray(forKey: "projektReihenfolge") ?? [])
        guard speichern else { return }
        sessionFolge = (d.dictionary(forKey: "sessionReihenfolge") as? [String: [String]]) ?? [:]
        angepinnt = (d.dictionary(forKey: "sessionAngepinnt") as? [String: [String]]) ?? [:]
        ausgeblendet = Set(d.stringArray(forKey: "sessionAusgeblendet") ?? [])
        if let roh = d.data(forKey: "sessionGruppen"), let g = try? JSONDecoder().decode([String: [Gruppe]].self, from: roh) { gruppen = g }
    }

    func sichern() {
        guard speichern else { return }
        let d = UserDefaults.standard
        d.set(reihenfolge, forKey: "projektReihenfolge")
        d.set(sessionFolge, forKey: "sessionReihenfolge")
        d.set(angepinnt, forKey: "sessionAngepinnt")
        if let roh = try? JSONEncoder().encode(gruppen) { d.set(roh, forKey: "sessionGruppen") }
    }

    // Neue Ordner aus der Session-Liste hängen hinten an. Die eigene Reihenfolge bleibt.
    public func setzen(_ neu: [AgentSession]) {
        if neu != sessions { sessions = neu }
        // Eigener Name gilt, bis Claude Code ihn selbst meldet.
        for s in neu where namen[s.id] == s.name { namen[s.id] = nil }
        var r = reihenfolge
        for s in neu where !r.contains(s.cwd) { r.append(s.cwd) }
        if r != reihenfolge { reihenfolge = r; sichern() }
        if !geladen { geladen = true }
    }

    public func hinzufuegen(_ pfad: String) {
        if !reihenfolge.contains(pfad) { reihenfolge.insert(pfad, at: 0); sichern() }
    }

    public func entfernen(_ pfad: String) {
        reihenfolge.removeAll { $0 == pfad }
        sichern()
    }

    // Drag and Drop der Karten: die gezogene Karte rückt an die Stelle der Karte unter dem Zeiger.
    public func verschieben(_ pfad: String, zu ziel: String) {
        guard pfad != ziel, let von = reihenfolge.firstIndex(of: pfad), let nach = reihenfolge.firstIndex(of: ziel) else { return }
        reihenfolge.move(fromOffsets: IndexSet(integer: von), toOffset: nach > von ? nach + 1 : nach)
        sichern()
    }

    // MARK: Sessions eines Projekts

    // Laufende Sessions (Karten, Zahlen, lose Liste). Beendete stehen in einem eigenen, zugeklappten Abschnitt.
    public func alle(in pfad: String) -> [AgentSession] {
        sessions.filter { $0.cwd == pfad && !$0.beendet && !ausgeblendet.contains($0.id) }.sorted { ($0.rang, -$0.startedAt) < ($1.rang, -$1.startedAt) }
    }

    func mitBeendeten(in pfad: String) -> [AgentSession] {
        sessions.filter { $0.cwd == pfad && !ausgeblendet.contains($0.id) }.sorted { ($0.beendet ? 1 : 0, $0.rang, -$0.startedAt) < ($1.beendet ? 1 : 0, $1.rang, -$1.startedAt) }
    }

    // Beendete Sessions, die weder angepinnt noch in einer Gruppe sind. Neueste zuerst.
    public func beendete(in pfad: String) -> [AgentSession] {
        let weg = Set(angepinnt[pfad] ?? []).union((gruppen[pfad] ?? []).flatMap(\.sessions))
        return sessions.filter { $0.cwd == pfad && $0.beendet && !weg.contains($0.id) && !ausgeblendet.contains($0.id) }.sorted { $0.startedAt > $1.startedAt }
    }

    public func gepinnt(in pfad: String) -> [AgentSession] {
        let a = mitBeendeten(in: pfad)
        return (angepinnt[pfad] ?? []).compactMap { id in a.first { $0.id == id } }
    }

    public func inGruppe(_ g: Gruppe, pfad: String) -> [AgentSession] {
        let a = mitBeendeten(in: pfad), pins = Set(angepinnt[pfad] ?? [])
        return g.sessions.compactMap { id in a.first { $0.id == id && !pins.contains(id) } }
    }

    // Lose Sessions: weder angepinnt noch in einer Gruppe. Ohne eigene Anordnung nach Status, sonst die eigene Reihenfolge.
    public func lose(in pfad: String) -> [AgentSession] {
        let weg = Set(angepinnt[pfad] ?? []).union((gruppen[pfad] ?? []).flatMap(\.sessions))
        let auto = alle(in: pfad).filter { !weg.contains($0.id) }
        guard let folge = sessionFolge[pfad], !folge.isEmpty else { return auto }
        let platz = Dictionary(folge.enumerated().map { ($1, $0) }, uniquingKeysWith: { a, _ in a })
        return auto.filter { platz[$0.id] == nil } + auto.filter { platz[$0.id] != nil }.sorted { platz[$0.id]! < platz[$1.id]! }
    }

    func gruppeVon(_ id: String, pfad: String) -> String? {
        (gruppen[pfad] ?? []).first { $0.sessions.contains(id) }?.id
    }

    // Session in eine Gruppe legen (nil = wieder lose). Optional vor eine bestimmte Session.
    public func legen(_ id: String, inGruppe ziel: String?, vor: String? = nil, ansEnde: Bool = false, pfad: String) {
        var g = gruppen[pfad] ?? []
        for i in g.indices { g[i].sessions.removeAll { $0 == id } }
        if let ziel, let i = g.firstIndex(where: { $0.id == ziel }) {
            let stelle = vor.flatMap { g[i].sessions.firstIndex(of: $0) } ?? g[i].sessions.count
            g[i].sessions.insert(id, at: stelle)
            g[i].zu = false
        } else {
            var folge = lose(in: pfad).map(\.id).filter { $0 != id }
            let stelle = vor.flatMap { folge.firstIndex(of: $0) } ?? (ansEnde ? folge.count : 0)
            folge.insert(id, at: stelle)
            sessionFolge[pfad] = folge
        }
        gruppen[pfad] = g
        sichern()
    }

    public func gruppeAnlegen(_ pfad: String) {
        let g = Gruppe(id: UUID().uuidString, name: "", zu: false, sessions: [])
        gruppen[pfad, default: []].insert(g, at: 0)
        benennt = g.id
        sichern()
    }

    public func gruppeAendern(_ id: String, pfad: String, _ tun: (inout Gruppe) -> Void) {
        guard var g = gruppen[pfad], let i = g.firstIndex(where: { $0.id == id }) else { return }
        tun(&g[i])
        gruppen[pfad] = g
        sichern()
    }

    // Drag and Drop der Gruppen: die gezogene Gruppe rückt an die Stelle der Gruppe unter dem Zeiger.
    public func gruppeVerschieben(_ id: String, zu ziel: String, pfad: String) {
        guard id != ziel, var g = gruppen[pfad], let von = g.firstIndex(where: { $0.id == id }),
              let nach = g.firstIndex(where: { $0.id == ziel }) else { return }
        g.move(fromOffsets: IndexSet(integer: von), toOffset: nach > von ? nach + 1 : nach)
        gruppen[pfad] = g
        sichern()
    }

    public static let gruppenZug = "gruppe:"

    // Reiter „Aktiv“: Sessions aller Projekte, die warten oder arbeiten. Wartende zuerst.
    public func aktive() -> [AgentSession] {
        sessions.filter { ($0.wartet || $0.arbeitet) && !$0.beendet && !ausgeblendet.contains($0.id) }
            .sorted { ($0.rang, -$0.startedAt) < ($1.rang, -$1.startedAt) }
    }

    public func aktive(in pfad: String) -> [AgentSession] { alle(in: pfad).filter { $0.wartet || $0.arbeitet } }

    // Sessions in der Reihenfolge, in der sie auf dem Bildschirm stehen. Pfeiltasten folgen ihr.
    public func sichtbareFolge() -> [AgentSession] {
        guard let pfad = offen else { return ansicht == .aktiv ? aktive() : [] }
        if nurAktivImProjekt { return aktive(in: pfad) }
        var l = gepinnt(in: pfad)
        for g in gruppen[pfad] ?? [] where !g.zu { l += inGruppe(g, pfad: pfad) }
        l += lose(in: pfad)
        if beendetOffen.contains(pfad) { l += beendete(in: pfad).prefix(60) }
        return l
    }

    // Pfeil hoch und runter bewegen die Markierung, Enter öffnet die markierte Session.
    public func taste(_ code: UInt16) -> Bool {
        let folge = sichtbareFolge()
        guard !folge.isEmpty else { return false }
        switch code {
        case 125, 126:
            let i = markiert.flatMap { m in folge.firstIndex { $0.id == m } }
            let n = i.map { code == 125 ? min($0 + 1, folge.count - 1) : max($0 - 1, 0) } ?? (code == 125 ? 0 : folge.count - 1)
            markiert = folge[n].id
            return true
        case 36, 76:
            guard let m = markiert, let s = folge.first(where: { $0.id == m }) else { return false }
            sessionOeffnen?(s)
            return true
        default:
            return false
        }
    }

    public func gruppeLoeschen(_ id: String, pfad: String) {
        gruppen[pfad]?.removeAll { $0.id == id }
        sichern()
    }

    public func pinUmschalten(_ id: String, pfad: String) {
        var p = angepinnt[pfad] ?? []
        if p.contains(id) { p.removeAll { $0 == id } } else { p.insert(id, at: 0) }
        angepinnt[pfad] = p
        sichern()
    }

    public func istGepinnt(_ id: String, pfad: String) -> Bool { (angepinnt[pfad] ?? []).contains(id) }

    // Abgebrochenes Ziehen: SwiftUI meldet kein Ende, also nach dem Loslassen der Maustaste aufräumen.
    public func ziehenAufraeumen() {
        if (zieht != nil || ablage != nil), NSEvent.pressedMouseButtons == 0 {
            zieht = nil
            ablage = nil
        }
    }

    // Rechtsklick-Menü einer Session.
    public func menue(fuer s: AgentSession, pfad: String) -> [MenuePunkt] {
        let pin = istGepinnt(s.id, pfad: pfad)
        let gruppe = gruppeVon(s.id, pfad: pfad)
        var gruppenPunkte = [MenuePunkt("Neue Gruppe", symbol: "plus") { [weak self] in
            guard let self else { return }
            self.gruppeAnlegen(pfad)
            if let g = self.gruppen[pfad]?.first { self.legen(s.id, inGruppe: g.id, pfad: pfad) }
        }]
        for g in gruppen[pfad] ?? [] where g.id != gruppe {
            gruppenPunkte.append(MenuePunkt(g.name.isEmpty ? "Gruppe" : g.name, symbol: "folder") { [weak self] in
                self?.legen(s.id, inGruppe: g.id, pfad: pfad)
            })
        }
        var punkte: [MenuePunkt] = []
        // Skills der Session, auch aus Plugins. Klick startet den Skill in dieser Session.
        let skills = skillsLesen(s)
        if !skills.isEmpty {
            punkte.append(MenuePunkt("Skills", symbol: "sparkles", unter: skills.map { n in
                MenuePunkt(n, symbol: "") { [weak self] in self?.skillStarten?(s, n) }
            }))
        }
        punkte += [
            MenuePunkt("Session-ID kopieren", symbol: "doc.on.doc") {
                NSPasteboard.general.clearContents()
                NSPasteboard.general.setString(s.id, forType: .string)
            },
            MenuePunkt("Umbenennen", symbol: "pencil") { [weak self] in
                self?.umbenennText = self?.titel(s) ?? s.titel
                self?.umbenennt = s.id
            },
            MenuePunkt(pin ? "Lösen" : "Anpinnen", symbol: pin ? "pin.slash" : "pin") { [weak self] in self?.pinUmschalten(s.id, pfad: pfad) },
            MenuePunkt("In Gruppe hinzufügen", symbol: "folder.badge.plus", unter: gruppenPunkte),
        ]
        if gruppe != nil {
            punkte.append(MenuePunkt("Aus der Gruppe nehmen", symbol: "arrow.uturn.left") { [weak self] in
                self?.legen(s.id, inGruppe: nil, pfad: pfad)
            })
        }
        // Beenden: Hintergrund-Session anhalten, sie steht danach unter „Beendet“.
        if s.kind == "background" {
            punkte.append(MenuePunkt("Beenden", symbol: "stop.circle") { [weak self] in self?.beenden?(s) })
        }
        // Aus der Liste entfernen: läuft sie noch, wird sie vorher beendet. Der Verlauf bleibt.
        punkte.append(MenuePunkt("Aus der Liste entfernen", symbol: "xmark.circle", gefahr: true) { [weak self] in
            if s.kind == "background" { self?.beenden?(s) }
            self?.ausblenden(s.id)
        })
        return punkte
    }

    public static func name(_ pfad: String) -> String { (pfad as NSString).lastPathComponent }
    public static func kurzPfad(_ pfad: String) -> String {
        pfad.hasPrefix(NSHomeDirectory()) ? "~" + pfad.dropFirst(NSHomeDirectory().count) : pfad
    }
}

enum Status {
    static let wartet = Farbe.hex(0xF08A24)     // die eine Signalfarbe: wartet auf Antwort
    static let arbeitet = Farbe.hex(0x3DA35D)   // grün = hier wird gearbeitet
    static let ruhig = Farbe.hex(0x9AA1AD)

    static func farbe(_ s: AgentSession) -> Color { s.wartet ? wartet : s.arbeitet ? arbeitet : ruhig }
    static func text(_ s: AgentSession) -> String {
        s.beendet ? "beendet" : s.wartet ? "wartet auf dich" : s.arbeitet ? "arbeitet" : s.state == "done" ? "fertig" : (s.state.isEmpty ? "bereit" : s.state)
    }
}

public struct UebersichtAnsicht: View {
    @ObservedObject var p: Projekte
    public init(_ p: Projekte) { self.p = p }

    public var body: some View {
        Group {
            if let offen = p.offen { ProjektAnsicht(p: p, pfad: offen) } else { KartenAnsicht(p: p) }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Farbe.flaeche)
        .foregroundColor(Farbe.text)
    }
}

struct PlusKnopf: View {
    let aktion: () -> Void
    var body: some View {
        Image(systemName: "plus")
            .font(.system(size: 15, weight: .heavy))
            .foregroundColor(Farbe.hex(0x0F4A1C))
            .frame(width: 32, height: 32)
            .background(Farbe.hex(0x62C466))
            .clipShape(RoundedRectangle(cornerRadius: 8))
            .contentShape(Rectangle())
            .onTapGesture(perform: aktion)
            .help("Ordner hinzufügen")
    }
}

// MARK: - Glühbirne: aus = alles ruhig, leuchtet = eine Session arbeitet, blinkt = eine Session wartet auf Antwort.

public struct Gluehbirne: View {
    @ObservedObject var p: Projekte
    public init(_ p: Projekte) { self.p = p }

    public var body: some View {
        let warten = p.sessions.filter(\.wartet).count
        let arbeiten = p.sessions.filter(\.arbeitet).count
        TimelineView(.periodic(from: .now, by: 0.55)) { zeit in
            let an = warten > 0 ? Int(zeit.date.timeIntervalSinceReferenceDate / 0.55) % 2 == 0 : arbeiten > 0
            HStack(spacing: 5) {
                Image(systemName: an ? "lightbulb.fill" : "lightbulb")
                    .font(.system(size: 17, weight: .semibold))
                    .foregroundColor(an ? (warten > 0 ? Status.wartet : Farbe.hex(0xF2B91E)) : Farbe.leise)
                if warten > 0 { Zahl(n: warten, farbe: Status.wartet) }
                if arbeiten > 0 { Zahl(n: arbeiten, farbe: Status.arbeitet) }
            }
            .padding(.horizontal, 10).frame(height: 32)
            .background(Farbe.karte)
            .overlay(RoundedRectangle(cornerRadius: 8).stroke(warten > 0 ? Status.wartet : Farbe.linie, lineWidth: warten > 0 ? 2 : 1))
            .clipShape(RoundedRectangle(cornerRadius: 8))
        }
        .contentShape(Rectangle())
        .onTapGesture { Meldungen.zeigen(p) }
        .help("Aktive Sessions")
    }
}

// Liste unter der Glühbirne: Projekte mit aktiven Sessions. Klick auf das Projekt klappt seine Sessions auf, Klick auf eine Session öffnet sie.
struct MeldungsListe: View {
    @ObservedObject var p: Projekte

    var body: some View {
        let aktiv = p.reihenfolge.filter { pfad in p.sessions.contains { $0.cwd == pfad && ($0.wartet || $0.arbeitet) } }
        ScrollView(.vertical) {
            VStack(alignment: .leading, spacing: 6) {
                if aktiv.isEmpty {
                    Text("Alles ruhig").font(.system(size: 13, weight: .semibold)).foregroundColor(Farbe.leise)
                        .frame(maxWidth: .infinity).padding(.vertical, 14)
                }
                ForEach(aktiv, id: \.self) { pfad in
                    let liste = p.alle(in: pfad).filter { $0.wartet || $0.arbeitet }
                    let warten = liste.filter(\.wartet).count
                    let auf = p.meldungOffen.contains(pfad)
                    VStack(spacing: 4) {
                        HStack(spacing: 8) {
                            Image(systemName: auf ? "chevron.down" : "chevron.right").font(.system(size: 10, weight: .bold)).frame(width: 12)
                            Text(Projekte.name(pfad)).font(.system(size: 13, weight: .bold)).lineLimit(1)
                            Spacer(minLength: 6)
                            if warten > 0 { Zahl(n: warten, farbe: Status.wartet) }
                            if liste.count - warten > 0 { Zahl(n: liste.count - warten, farbe: Status.arbeitet) }
                        }
                        .padding(.horizontal, 10).frame(height: 32)
                        .background(Farbe.karte)
                        .clipShape(RoundedRectangle(cornerRadius: 7))
                        .contentShape(Rectangle())
                        .onTapGesture { if auf { p.meldungOffen.remove(pfad) } else { p.meldungOffen.insert(pfad) } }
                        if auf {
                            ForEach(liste) { s in
                                HStack(spacing: 8) {
                                    RoundedRectangle(cornerRadius: 2).fill(Status.farbe(s)).frame(width: 5, height: 18)
                                    Text(p.titel(s)).font(.system(size: 12, weight: .semibold)).lineLimit(1)
                                    Spacer(minLength: 6)
                                    Text(Status.text(s)).font(.system(size: 10, weight: .bold)).foregroundColor(s.wartet ? Status.wartet : Farbe.leise)
                                }
                                .padding(.leading, 22).padding(.trailing, 10).frame(height: 28)
                                .background(Farbe.karte.opacity(0.7))
                                .clipShape(RoundedRectangle(cornerRadius: 7))
                                .contentShape(Rectangle())
                                .onTapGesture {
                                    Auswahl.schliessen()
                                    p.sessionOeffnen?(s)
                                }
                            }
                        }
                    }
                }
            }
            .padding(8)
        }
        .background(Farbe.flaeche)
        .overlay(RoundedRectangle(cornerRadius: 11).stroke(Farbe.linie))
        .clipShape(RoundedRectangle(cornerRadius: 11))
        .foregroundColor(Farbe.text)
    }
}

struct Zahl: View {
    let n: Int
    let farbe: Color
    var body: some View {
        Text("\(n)")
            .font(.system(size: 12, weight: .heavy, design: .monospaced))
            .foregroundColor(.white)
            .padding(.horizontal, 8).padding(.vertical, 2)
            .background(farbe)
            .clipShape(Capsule())
    }
}

public enum Meldungen {
    public static func zeigen(_ p: Projekte) {
        // Projekte mit wartenden Sessions sind gleich aufgeklappt.
        p.meldungOffen = Set(p.sessions.filter(\.wartet).map(\.cwd))
        let aktiv = Set(p.sessions.filter { $0.wartet || $0.arbeitet }.map(\.cwd)).count
        let zeilen = aktiv + p.sessions.filter { $0.wartet || $0.arbeitet }.count
        let hoehe = min(460, CGFloat(max(1, zeilen)) * 36 + 30)
        Auswahl.panelZeigen(AnyView(MeldungsListe(p: p)), breite: 340, hoehe: hoehe, nachLinks: true)
    }
}

// MARK: - Karten

struct KartenAnsicht: View {
    @ObservedObject var p: Projekte

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 12) {
                PlusKnopf { p.ordnerWaehlen?() }
                reiter("Projekte", .projekte, zahl: nil)
                reiter("Aktiv", .aktiv, zahl: p.aktive().count)
                Spacer()
                Gluehbirne(p)
            }
            .padding(.horizontal, 24).padding(.top, 20).padding(.bottom, 16)

            if p.ansicht == .aktiv { AktivAnsicht(p: p) } else { karten }
        }
    }

    // Reiter im Stil der Hauptleiste: fett und unterstrichen, wenn aktiv.
    func reiter(_ t: String, _ a: Projekte.Ansicht, zahl: Int?) -> some View {
        let aktiv = p.ansicht == a
        let warten = a == .aktiv && p.aktive().contains { $0.wartet }
        return HStack(spacing: 7) {
            Text(t).font(.system(size: 22, weight: .bold)).foregroundColor(aktiv ? Farbe.text : Farbe.leise)
            if let zahl, zahl > 0 {
                Text("\(zahl)").font(.system(size: 12, weight: .bold, design: .monospaced)).foregroundColor(.white)
                    .padding(.horizontal, 7).frame(height: 20)
                    .background(warten ? Status.wartet : Status.arbeitet)
                    .clipShape(Capsule())
            }
        }
        .padding(.horizontal, 4).frame(height: 38)
        .overlay(Rectangle().fill(aktiv ? Farbe.text : Color.clear).frame(height: 3), alignment: .bottom)
        .contentShape(Rectangle())
        .onTapGesture {
            p.ansicht = a
            if a == .aktiv, !(p.markiert.map { m in p.aktive().contains { $0.id == m } } ?? false) { p.markiert = p.aktive().first?.id }
        }
    }

    var karten: some View {
        VStack(spacing: 0) {
            ScrollView(.vertical) {
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 240, maximum: 340), spacing: 16)], alignment: .leading, spacing: 16) {
                    ForEach(p.reihenfolge, id: \.self) { pfad in
                        ProjektKarte(p: p, pfad: pfad)
                            .onDrag {
                                p.zieht = pfad
                                return NSItemProvider(object: pfad as NSString)
                            }
                            .onDrop(of: [UTType.text], delegate: KartenAblage(ziel: pfad, p: p))
                    }
                }
                .padding(.horizontal, 24).padding(.bottom, 24)
            }
        }
    }
}

// Reiter „Aktiv“: nur Sessions, die warten oder arbeiten, über alle Projekte.
struct AktivAnsicht: View {
    @ObservedObject var p: Projekte

    var body: some View {
        let l = p.aktive()
        ScrollViewReader { leser in
            ScrollView(.vertical) {
                VStack(spacing: 5) {
                    if l.isEmpty {
                        Text("Keine Session wartet oder arbeitet")
                            .font(.system(size: 14, weight: .semibold)).foregroundColor(Farbe.leise)
                            .frame(maxWidth: .infinity).frame(height: 80)
                    }
                    ForEach(l) { s in
                        SessionZeile(p: p, s: s, pfad: s.cwd, pin: false, projekt: true, gruppeZeigen: true).id(s.id)
                    }
                }
                .padding(.horizontal, 24).padding(.bottom, 24)
            }
            .onAppear { if let m = p.markiert { leser.scrollTo(m) } }
            .onChange(of: p.markiert) { m in if let m { withAnimation(.easeInOut(duration: 0.15)) { leser.scrollTo(m) } } }
        }
    }
}

struct KartenAblage: DropDelegate {
    let ziel: String
    let p: Projekte
    func dropEntered(info: DropInfo) {
        if let z = p.zieht, p.reihenfolge.contains(z) { withAnimation(.easeInOut(duration: 0.15)) { p.verschieben(z, zu: ziel) } }
    }
    func dropUpdated(info: DropInfo) -> DropProposal? { DropProposal(operation: .move) }
    func performDrop(info: DropInfo) -> Bool {
        p.zieht = nil
        return true
    }
}

struct ProjektKarte: View {
    @ObservedObject var p: Projekte
    let pfad: String

    var body: some View {
        let liste = p.alle(in: pfad)
        let warten = liste.filter(\.wartet).count
        let arbeiten = liste.filter(\.arbeitet).count
        let oben = p.hover == pfad

        // Kein Button: ein Button schluckt das Ziehen. Tippen öffnet, Ziehen ordnet um.
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .top, spacing: 6) {
                Image(systemName: "folder.fill")
                    .font(.system(size: 20))
                    .foregroundColor(warten > 0 ? Status.wartet : Farbe.hex(0x5B8DEF))
                Spacer()
                // Farbige Zahlen nur, wenn es sie gibt: orange = warten, grün = arbeiten. Grau = alle Sessions.
                if warten > 0 { Zahl(n: warten, farbe: Status.wartet) }
                if arbeiten > 0 { Zahl(n: arbeiten, farbe: Status.arbeitet) }
                Text("\(liste.count)")
                    .font(.system(size: 12, weight: .bold, design: .monospaced))
                    .foregroundColor(Farbe.leise)
                    .padding(.horizontal, 8).padding(.vertical, 2)
                    .background(Farbe.flaeche)
                    .clipShape(Capsule())
            }
            Text(Projekte.name(pfad))
                .font(.system(size: 17, weight: .bold))
                .lineLimit(2)
                .multilineTextAlignment(.leading)
                .frame(maxWidth: .infinity, alignment: .leading)
            // Der Pfad erscheint erst unter dem Mauszeiger. Die Zeile ist immer reserviert, nichts springt.
            Text(Projekte.kurzPfad(pfad))
                .font(.system(size: 11, design: .monospaced))
                .foregroundColor(Farbe.leise)
                .lineLimit(1).truncationMode(.head)
                .frame(maxWidth: .infinity, alignment: .leading)
                .opacity(oben ? 1 : 0)
            HStack(spacing: 6) {
                if warten > 0 { marke("\(warten) warten", Status.wartet, voll: true) }
                if arbeiten > 0 { marke("\(arbeiten) arbeiten", Status.arbeitet, voll: false) }
                if warten == 0 && arbeiten == 0 { marke(liste.isEmpty ? "leer" : "ruhig", Status.ruhig, voll: false) }
                Spacer(minLength: 0)
            }
        }
        .padding(16)
        .frame(maxWidth: .infinity, minHeight: 150, alignment: .topLeading)
        .background(Farbe.karte)
        .overlay(
            RoundedRectangle(cornerRadius: 14)
                .stroke(warten > 0 ? Status.wartet : (oben ? Farbe.text.opacity(0.45) : Farbe.linie), lineWidth: warten > 0 || oben ? 2 : 1)
        )
        .clipShape(RoundedRectangle(cornerRadius: 14))
        .shadow(color: .black.opacity(oben ? 0.12 : 0.04), radius: oben ? 10 : 3, y: oben ? 4 : 1)
        .contentShape(Rectangle())
        .onTapGesture { p.offen = pfad }
        .onHover { drin in p.hover = drin ? pfad : (p.hover == pfad ? nil : p.hover) }
        .help(pfad)
        .rechtsKlick {
            var punkte = [MenuePunkt("Im Finder zeigen", symbol: "folder") { NSWorkspace.shared.open(URL(fileURLWithPath: pfad)) }]
            if liste.isEmpty { punkte.append(MenuePunkt("Karte entfernen", symbol: "trash", gefahr: true) { p.entfernen(pfad) }) }
            Menue.zeigen(punkte)
        }
        .opacity(p.zieht == pfad ? 0.45 : 1)
    }

    func marke(_ t: String, _ f: Color, voll: Bool) -> some View {
        HStack(spacing: 5) {
            if !voll { Circle().fill(f).frame(width: 8, height: 8) }
            Text(t).font(.system(size: 12, weight: .semibold)).foregroundColor(voll ? .white : Farbe.text)
        }
        .padding(.horizontal, voll ? 9 : 0).padding(.vertical, 3)
        .background(voll ? f : Color.clear)
        .clipShape(Capsule())
    }
}

// MARK: - Projekt mit Sessions

struct ProjektAnsicht: View {
    @ObservedObject var p: Projekte
    let pfad: String

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 12) {
                knopf("chevron.left", "Projekte") { p.offen = nil }
                VStack(alignment: .leading, spacing: 1) {
                    Text(Projekte.name(pfad)).font(.system(size: 20, weight: .bold)).lineLimit(1)
                    Text(Projekte.kurzPfad(pfad)).font(.system(size: 11, design: .monospaced)).foregroundColor(Farbe.leise)
                        .lineLimit(1).truncationMode(.head)
                }
                reiter("Alle", false, p.alle(in: pfad)).padding(.leading, 10)
                reiter("Aktiv", true, p.aktive(in: pfad))
                Spacer()
                Gluehbirne(p)
                knopf("folder.badge.plus", "Gruppe") { p.gruppeAnlegen(pfad) }
                HStack(spacing: 6) {
                    Image(systemName: "plus").font(.system(size: 13, weight: .heavy))
                    Text("Neue Session").font(.system(size: 13, weight: .bold))
                }
                .foregroundColor(Farbe.hex(0x0F4A1C))
                .padding(.horizontal, 14).frame(height: 32)
                .background(Farbe.hex(0x62C466))
                .clipShape(RoundedRectangle(cornerRadius: 8))
                .contentShape(Rectangle())
                .onTapGesture { p.entwurfBeginnen(pfad, gruppe: nil) }
            }
            .padding(.horizontal, 24).padding(.top, 20).padding(.bottom, 16)

            ScrollViewReader { leser in
            ScrollView(.vertical) {
                VStack(spacing: 5) {
                    if p.nurAktivImProjekt { nurAktiv } else { alleSessions }
                }
                .padding(.horizontal, 24).padding(.bottom, 24)
            }
            .onAppear { if let m = p.markiert { leser.scrollTo(m) } }
            .onChange(of: p.markiert) { m in if let m { withAnimation(.easeInOut(duration: 0.15)) { leser.scrollTo(m) } } }
            }
        }
    }

    // Reiter im Projekt: fett und unterstrichen, wenn aktiv. Die Zahl zeigt die Sessions im Reiter.
    func reiter(_ t: String, _ aktivFilter: Bool, _ liste: [AgentSession]) -> some View {
        let an = p.nurAktivImProjekt == aktivFilter
        let farbe = !aktivFilter || liste.isEmpty ? Farbe.leise : liste.contains { $0.wartet } ? Status.wartet : Status.arbeitet
        return HStack(spacing: 6) {
            Text(t).font(.system(size: 15, weight: .bold)).foregroundColor(an ? Farbe.text : Farbe.leise)
            Text("\(liste.count)").font(.system(size: 11, weight: .bold, design: .monospaced))
                .foregroundColor(aktivFilter && !liste.isEmpty ? .white : Farbe.leise)
                .padding(.horizontal, 7).frame(height: 18)
                .background(aktivFilter && !liste.isEmpty ? farbe : Farbe.karte)
                .clipShape(Capsule())
        }
        .padding(.horizontal, 3).frame(height: 32)
        .overlay(Rectangle().fill(an ? Farbe.text : Color.clear).frame(height: 2), alignment: .bottom)
        .contentShape(Rectangle())
        .onTapGesture {
            p.nurAktivImProjekt = aktivFilter
            let folge = p.sichtbareFolge()
            if !(p.markiert.map { m in folge.contains { $0.id == m } } ?? false) { p.markiert = folge.first?.id }
        }
    }

    // Reiter „Aktiv“ im Projekt: nur wartende und arbeitende Sessions, wartende zuerst, ohne Gruppen.
    @ViewBuilder var nurAktiv: some View {
        let l = p.aktive(in: pfad)
        if l.isEmpty {
            Text("Keine Session wartet oder arbeitet")
                .font(.system(size: 14, weight: .semibold)).foregroundColor(Farbe.leise)
                .frame(maxWidth: .infinity).frame(height: 80)
        }
        ForEach(l) { s in SessionZeile(p: p, s: s, pfad: pfad, pin: p.istGepinnt(s.id, pfad: pfad), gruppeZeigen: true).id(s.id) }
    }

    @ViewBuilder var alleSessions: some View {
                    if p.entwurfPfad == pfad, p.entwurfGruppe == nil { EntwurfZeile(p: p) }
                    ForEach(p.gepinnt(in: pfad)) { s in zeile(s, gruppe: nil, pin: true) }
                    ForEach(p.gruppen[pfad] ?? []) { g in
                        let drin = p.inGruppe(g, pfad: pfad)
                        GruppenKopf(p: p, pfad: pfad, g: g, liste: drin)
                            .onDrag {
                                p.zieht = Projekte.gruppenZug + g.id
                                return NSItemProvider(object: (Projekte.gruppenZug + g.id) as NSString)
                            }
                            .onDrop(of: [UTType.text], delegate: GruppenAblage(gruppe: g.id, pfad: pfad, p: p))
                        if !g.zu {
                            if p.entwurfPfad == pfad, p.entwurfGruppe == g.id { EntwurfZeile(p: p).padding(.leading, 26) }
                            ForEach(drin) { s in zeile(s, gruppe: g.id, pin: false).padding(.leading, 26) }
                            // Leere Gruppe: sichtbare Fläche zum Hineinziehen.
                            if drin.isEmpty, p.entwurfGruppe != g.id {
                                AblageFlaeche(text: "Session hierher ziehen", aktiv: p.ablage == g.id)
                                    .padding(.leading, 26)
                                    .onDrop(of: [UTType.text], delegate: GruppenAblage(gruppe: g.id, pfad: pfad, p: p))
                            }
                        }
                    }
                    ForEach(p.lose(in: pfad)) { s in zeile(s, gruppe: nil, pin: false) }
                    let ende = p.beendete(in: pfad)
                    if !ende.isEmpty {
                        let auf = p.beendetOffen.contains(pfad)
                        HStack(spacing: 8) {
                            Image(systemName: auf ? "chevron.down" : "chevron.right").font(.system(size: 11, weight: .bold)).frame(width: 14)
                            Text("Beendet · letzte 7 Tage").font(.system(size: 13, weight: .bold)).foregroundColor(Farbe.leise)
                            Spacer()
                            Text("\(ende.count)").font(.system(size: 12, weight: .bold, design: .monospaced)).foregroundColor(Farbe.leise)
                        }
                        .padding(.horizontal, 10).frame(height: 32)
                        .contentShape(Rectangle())
                        .onTapGesture { if auf { p.beendetOffen.remove(pfad) } else { p.beendetOffen.insert(pfad) } }
                        .padding(.top, 8)
                        if auf { ForEach(ende.prefix(60)) { s in zeile(s, gruppe: nil, pin: false) } }
                    }
                    // Beim Ziehen: Fläche, um eine Session aus ihrer Gruppe zu nehmen.
                    if let z = p.zieht, p.gruppeVon(z, pfad: pfad) != nil {
                        AblageFlaeche(text: "Ohne Gruppe", aktiv: p.ablage == "lose")
                            .onDrop(of: [UTType.text], delegate: LoseAblage(pfad: pfad, p: p))
                    }
    }

    func zeile(_ s: AgentSession, gruppe: String?, pin: Bool) -> some View {
        SessionZeile(p: p, s: s, pfad: pfad, pin: pin)
            .id(s.id)
            .onDrag {
                p.zieht = s.id
                return NSItemProvider(object: s.id as NSString)
            }
            .onDrop(of: [UTType.text], delegate: SessionAblage(ziel: s.id, gruppe: gruppe, pin: pin, pfad: pfad, p: p))
    }

    func knopf(_ bild: String, _ text: String, _ aktion: @escaping () -> Void) -> some View {
        HStack(spacing: 5) {
            Image(systemName: bild).font(.system(size: 12, weight: .bold))
            Text(text).font(.system(size: 13, weight: .semibold))
        }
        .padding(.horizontal, 12).frame(height: 32)
        .background(Farbe.karte)
        .overlay(RoundedRectangle(cornerRadius: 8).stroke(Farbe.linie))
        .clipShape(RoundedRectangle(cornerRadius: 8))
        .contentShape(Rectangle())
        .onTapGesture(perform: aktion)
    }
}

struct GruppenKopf: View {
    @ObservedObject var p: Projekte
    let pfad: String
    let g: Gruppe
    let liste: [AgentSession]

    var body: some View {
        let warten = liste.filter(\.wartet).count
        let arbeiten = liste.filter(\.arbeitet).count
        let ziel = p.ablage == g.id
        HStack(spacing: 8) {
            Image(systemName: g.zu ? "chevron.right" : "chevron.down").font(.system(size: 11, weight: .bold)).frame(width: 14)
            Image(systemName: ziel ? "folder.fill.badge.plus" : "folder.fill").font(.system(size: 13))
                .foregroundColor(warten > 0 ? Status.wartet : Farbe.hex(0x5B8DEF))
            if p.benennt == g.id {
                FokusFeld(text: g.name, platzhalter: "Name der Gruppe", allesMarkieren: true,
                          aendern: { neu in p.gruppeAendern(g.id, pfad: pfad) { $0.name = neu } },
                          fertig: { p.benennt = nil }, abbrechen: { p.benennt = nil })
                    .frame(height: 22)
            } else {
                Text(g.name.isEmpty ? "Gruppe" : g.name).font(.system(size: 13, weight: .bold)).lineLimit(1)
            }
            Spacer(minLength: 8)
            // Wie auf den Projektkarten: orange = warten, grün = arbeiten, nur wenn > 0. Grau = alle.
            if warten > 0 { Zahl(n: warten, farbe: Status.wartet) }
            if arbeiten > 0 { Zahl(n: arbeiten, farbe: Status.arbeitet) }
            Text("\(liste.count)")
                .font(.system(size: 12, weight: .bold, design: .monospaced))
                .foregroundColor(Farbe.leise)
                .padding(.horizontal, 8).padding(.vertical, 2)
                .background(Farbe.karte)
                .clipShape(Capsule())
        }
        .padding(.horizontal, 10).frame(height: 34)
        .background(ziel ? Farbe.hex(0xDCE6FB) : Farbe.hex(0xE6EAF2))
        .overlay(RoundedRectangle(cornerRadius: 9).stroke(ziel ? Farbe.hex(0x5B8DEF) : Color.clear, lineWidth: 2))
        .clipShape(RoundedRectangle(cornerRadius: 9))
        .contentShape(Rectangle())
        .onTapGesture { if p.benennt != g.id { p.gruppeAendern(g.id, pfad: pfad) { $0.zu.toggle() } } }
        .opacity(p.zieht == Projekte.gruppenZug + g.id ? 0.45 : 1)
        .rechtsKlick {
            Menue.zeigen([
                MenuePunkt("Neue Session in dieser Gruppe", symbol: "plus") { p.entwurfBeginnen(pfad, gruppe: g.id) },
                MenuePunkt("Umbenennen", symbol: "pencil") { p.benennt = g.id },
                MenuePunkt("Gruppe auflösen", symbol: "folder.badge.minus", gefahr: true) { p.gruppeLoeschen(g.id, pfad: pfad) },
            ])
        }
    }
}

struct AblageFlaeche: View {
    let text: String
    let aktiv: Bool
    var body: some View {
        HStack {
            Image(systemName: "arrow.down.to.line").font(.system(size: 11, weight: .bold))
            Text(text).font(.system(size: 12, weight: .semibold))
            Spacer()
        }
        .foregroundColor(aktiv ? Farbe.hex(0x2F5FCB) : Farbe.leise)
        .padding(.horizontal, 12).frame(height: 34)
        .background(aktiv ? Farbe.hex(0xDCE6FB) : Color.clear)
        .overlay(RoundedRectangle(cornerRadius: 10).stroke(aktiv ? Farbe.hex(0x5B8DEF) : Farbe.linie, style: StrokeStyle(lineWidth: aktiv ? 2 : 1.5, dash: [5, 4])))
        .clipShape(RoundedRectangle(cornerRadius: 10))
        .contentShape(Rectangle())
    }
}

struct SessionZeile: View {
    // Projekt und Gruppe vor dem Namen. Die Gruppe entfällt, wenn der Name schon mit ihr beginnt.
    var vorne: String? {
        let titel = p.titel(s).lowercased()
        let g = gruppeZeigen ? p.gruppenName(s.id, pfad: s.cwd).flatMap { titel.hasPrefix($0.lowercased()) ? nil : $0 } : nil
        let teile = [projekt ? Projekte.name(s.cwd) : nil, g].compactMap { $0 }
        return teile.isEmpty ? nil : teile.joined(separator: " - ")
    }

    @ObservedObject var p: Projekte
    let s: AgentSession
    let pfad: String
    let pin: Bool
    var projekt = false        // Reiter „Aktiv“ oben: Projektname vor dem Namen
    var gruppeZeigen = false   // Reiter „Aktiv“: Gruppenname vor dem Namen

    var body: some View {
        let oben = p.hover == s.id
        let mark = p.markiert == s.id
        HStack(spacing: 10) {
            RoundedRectangle(cornerRadius: 3).fill(Status.farbe(s)).frame(width: 6, height: 22)
            if pin { Image(systemName: "pin.fill").font(.system(size: 10)).foregroundColor(Farbe.leise) }
            if p.umbenennt == s.id {
                FokusFeld(text: p.umbenennText, platzhalter: "Name der Session", allesMarkieren: true,
                          aendern: { p.umbenennText = $0 }, fertig: { p.umbenennenFertig(s) }, abbrechen: { p.umbenennt = nil })
                    .padding(.horizontal, 6).frame(height: 24)
                    .background(Farbe.flaeche)
                    .overlay(RoundedRectangle(cornerRadius: 6).stroke(Farbe.hex(0x5B8DEF), lineWidth: 1.5))
                    .clipShape(RoundedRectangle(cornerRadius: 6))
                    .frame(maxWidth: 420)
            } else {
                (Text(vorne.map { $0 + " - " } ?? "").foregroundColor(Farbe.leise) + Text(p.titel(s)))
                    .font(.system(size: 13, weight: .semibold)).lineLimit(1)
            }
            Text(Zeit.wann(s.startedAt)).font(.system(size: 11)).foregroundColor(Farbe.leise).lineLimit(1)
            Spacer(minLength: 8)
            Text(Status.text(s))
                .font(.system(size: 11, weight: .bold))
                .foregroundColor(s.wartet || s.arbeitet ? .white : Farbe.text)
                .padding(.horizontal, 9).frame(height: 20)
                .background(s.wartet ? Status.wartet : s.arbeitet ? Status.arbeitet : Status.ruhig.opacity(0.2))
                .clipShape(Capsule())
            Image(systemName: "chevron.right").font(.system(size: 10, weight: .bold)).foregroundColor(Farbe.leise)
        }
        .padding(.horizontal, 10).padding(.vertical, 6)
        .background(mark ? Farbe.hex(0xE8EFFD) : Farbe.karte)
        .overlay(
            RoundedRectangle(cornerRadius: 10)
                .stroke(mark ? Farbe.hex(0x5B8DEF) : s.wartet ? Status.wartet : (oben ? Farbe.text.opacity(0.45) : Farbe.linie),
                        lineWidth: mark || s.wartet || oben ? 2 : 1)
        )
        .clipShape(RoundedRectangle(cornerRadius: 10))
        .contentShape(Rectangle())
        .onTapGesture { if p.umbenennt != s.id { p.sessionOeffnen?(s) } }
        .onHover { drin in p.hover = drin ? s.id : (p.hover == s.id ? nil : p.hover) }
        .opacity(p.zieht == s.id ? 0.45 : (s.beendet ? 0.7 : 1))
        .help(s.id)
        .rechtsKlick { Menue.zeigen(p.menue(fuer: s, pfad: pfad)) }
    }
}

// Session auf eine Session ziehen: sie rückt an deren Stelle, in deren Gruppe oder zu den losen.
struct SessionAblage: DropDelegate {
    let ziel: String
    let gruppe: String?
    let pin: Bool
    let pfad: String
    let p: Projekte
    func dropEntered(info: DropInfo) {
        guard let z = p.zieht, z != ziel, !z.hasPrefix(Projekte.gruppenZug), !pin, !p.istGepinnt(z, pfad: pfad) else { return }
        withAnimation(.easeInOut(duration: 0.15)) { p.legen(z, inGruppe: gruppe, vor: ziel, pfad: pfad) }
    }
    func dropUpdated(info: DropInfo) -> DropProposal? { DropProposal(operation: .move) }
    func performDrop(info: DropInfo) -> Bool {
        p.zieht = nil
        return true
    }
}

// Session auf den Kopf oder die leere Fläche einer Gruppe ziehen: Kopf leuchtet blau, beim Loslassen wandert sie hinein.
struct GruppenAblage: DropDelegate {
    let gruppe: String
    let pfad: String
    let p: Projekte
    func dropEntered(info: DropInfo) {
        // Gezogene Gruppe: rückt an diese Stelle. Gezogene Session: Kopf leuchtet als Ziel.
        if let z = p.zieht, z.hasPrefix(Projekte.gruppenZug) {
            withAnimation(.easeInOut(duration: 0.15)) { p.gruppeVerschieben(String(z.dropFirst(Projekte.gruppenZug.count)), zu: gruppe, pfad: pfad) }
            return
        }
        p.ablage = gruppe
    }
    func dropExited(info: DropInfo) { if p.ablage == gruppe { p.ablage = nil } }
    func dropUpdated(info: DropInfo) -> DropProposal? { DropProposal(operation: .move) }
    func performDrop(info: DropInfo) -> Bool {
        if let z = p.zieht, !z.hasPrefix(Projekte.gruppenZug), !p.istGepinnt(z, pfad: pfad) {
            withAnimation(.easeInOut(duration: 0.15)) { p.legen(z, inGruppe: gruppe, pfad: pfad) }
        }
        p.zieht = nil
        p.ablage = nil
        return true
    }
}

// Session auf „Ohne Gruppe“ ziehen: sie verlässt ihre Gruppe und steht unten bei den losen Sessions.
struct LoseAblage: DropDelegate {
    let pfad: String
    let p: Projekte
    func dropEntered(info: DropInfo) { if !(p.zieht ?? "").hasPrefix(Projekte.gruppenZug) { p.ablage = "lose" } }
    func dropExited(info: DropInfo) { if p.ablage == "lose" { p.ablage = nil } }
    func dropUpdated(info: DropInfo) -> DropProposal? { DropProposal(operation: .move) }
    func performDrop(info: DropInfo) -> Bool {
        if let z = p.zieht, !z.hasPrefix(Projekte.gruppenZug) { withAnimation(.easeInOut(duration: 0.15)) { p.legen(z, inGruppe: nil, ansEnde: true, pfad: pfad) } }
        p.zieht = nil
        p.ablage = nil
        return true
    }
}

// Platzhalter für eine neue Session: erst den Namen tippen, Enter oder „Starten“ startet sie und öffnet sie.
struct EntwurfZeile: View {
    @ObservedObject var p: Projekte

    var body: some View {
        HStack(spacing: 10) {
            RoundedRectangle(cornerRadius: 3).fill(Status.ruhig).frame(width: 6, height: 22)
            FokusFeld(text: p.entwurfText, platzhalter: "Name der Session",
                      aendern: { p.entwurfText = $0 }, fertig: { p.entwurfFertig() }, abbrechen: { p.entwurfAbbrechen() })
                .padding(.horizontal, 6).frame(height: 24)
                .background(Farbe.flaeche)
                .overlay(RoundedRectangle(cornerRadius: 6).stroke(Farbe.hex(0x5B8DEF), lineWidth: 1.5))
                .clipShape(RoundedRectangle(cornerRadius: 6))
                .frame(maxWidth: 420)
            Spacer(minLength: 8)
            HStack(spacing: 5) {
                Image(systemName: "play.fill").font(.system(size: 10, weight: .bold))
                Text("Starten").font(.system(size: 12, weight: .bold))
            }
            .foregroundColor(Farbe.hex(0x0F4A1C))
            .padding(.horizontal, 10).frame(height: 24)
            .background(Farbe.hex(0x62C466))
            .clipShape(RoundedRectangle(cornerRadius: 6))
            .contentShape(Rectangle())
            .onTapGesture { p.entwurfFertig() }
            Image(systemName: "xmark").font(.system(size: 11, weight: .bold)).foregroundColor(Farbe.leise)
                .frame(width: 24, height: 24).contentShape(Rectangle())
                .onTapGesture { p.entwurfAbbrechen() }
        }
        .padding(.horizontal, 10).padding(.vertical, 6)
        .background(Farbe.karte)
        .overlay(RoundedRectangle(cornerRadius: 10).stroke(Farbe.hex(0x5B8DEF), style: StrokeStyle(lineWidth: 1.5, dash: [5, 4])))
        .clipShape(RoundedRectangle(cornerRadius: 10))
    }
}
