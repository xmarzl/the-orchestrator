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
    // name ist der eigene Titel aus dem Verlauf (--name, /rename), nicht der Agent-Name aus `claude agents` (EigenerTitel.anwenden).
    public let eigenerTitel: Bool
    // Eine Frage von Claude steht offen: Erlaubnis für einen Befehl oder eine Datei, Auswahl, Plan. Immer zusammen mit state „blocked“.
    public let fragt: Bool

    public init(id: String, kurz: String, name: String, cwd: String, kind: String, state: String, startedAt: Double, eigenerTitel: Bool = false,
                fragt: Bool = false) {
        self.fragt = fragt
        self.id = id; self.kurz = kurz; self.name = name; self.cwd = cwd
        self.kind = kind; self.state = state; self.startedAt = startedAt; self.eigenerTitel = eigenerTitel
    }

    public var wartet: Bool { state == "blocked" }
    public var beendet: Bool { kind == "beendet" }
    public var arbeitet: Bool { state == "working" }
    // Dieselbe Session mit anderem Zustand. Jede Änderung hebt eine offene Frage auf, außer sie wird mitgegeben.
    func mit(state: String, fragt: Bool = false) -> AgentSession {
        AgentSession(id: id, kurz: kurz, name: name, cwd: cwd, kind: kind, state: state, startedAt: startedAt, eigenerTitel: eigenerTitel, fragt: fragt)
    }
    var rang: Int { wartet ? 0 : arbeitet ? 1 : 2 }
    public var titel: String { name.isEmpty ? "Session \(kurz)" : name }

    // Projektordner. Ein Worktree unter `<projekt>/.claude/worktrees/<name>` gehört zu `<projekt>`, nicht zu einem eigenen Projekt.
    public var projekt: String { AgentSession.projekt(von: cwd) }

    public static func projekt(von pfad: String) -> String {
        guard let r = pfad.range(of: "/.claude/worktrees/") else { return pfad }
        return String(pfad[..<r.lowerBound])
    }

    public static func lesen(_ daten: Data) -> [AgentSession] { geprueft(daten) ?? [] }

    // Wie `lesen`, aber nil, wenn die Ausgabe keine gültige Liste war (Fehler, Absturz, leere Antwort). Eine gültige leere
    // Liste `[]` ist dagegen ein echtes „keine Session“: dann gilt der Stand als leer, die Anzeige darf nicht einfrieren.
    public static func geprueft(_ daten: Data) -> [AgentSession]? {
        // Die Shell kann vor dem JSON etwas ausgeben: ab der ersten eckigen Klammer lesen.
        guard let anfang = daten.firstIndex(of: UInt8(ascii: "[")),
              let liste = (try? JSONSerialization.jsonObject(with: daten[anfang...])) as? [[String: Any]] else { return nil }
        return liste.compactMap { e -> AgentSession? in
            guard let id = e["sessionId"] as? String, let cwd = e["cwd"] as? String else { return nil }
            let start = (e["startedAt"] as? NSNumber)?.doubleValue ?? Double((e["startedAt"] as? String) ?? "") ?? 0
            // „waiting“ heißt: im Terminal steht ein Dialog (waitingFor, z. B. „permission prompt“). Fertig und wartend ist dagegen „idle“.
            let fragt = (e["status"] as? String) == "waiting"
            return AgentSession(
                id: id, kurz: (e["id"] as? String) ?? String(id.prefix(8)), name: (e["name"] as? String) ?? "",
                cwd: cwd, kind: (e["kind"] as? String) ?? "", state: fragt ? "blocked" : (e["state"] as? String) ?? "",
                startedAt: start / 1000, fragt: fragt)
        }
    }
}

// Eigene Gruppe in einem Projekt, zum Beispiel „Sprint 12“. Kein Ordner auf der Platte.
public struct Gruppe: Codable, Equatable, Identifiable {
    public var id: String
    public var name: String
    public var zu: Bool
    public var sessions: [String]
    public var angepinnt: Bool   // angepinnte Ordner stehen vor den anderen

    public init(id: String, name: String, zu: Bool, sessions: [String], angepinnt: Bool = false) {
        self.id = id; self.name = name; self.zu = zu; self.sessions = sessions; self.angepinnt = angepinnt
    }

    // Altes JSON ohne „angepinnt“ bleibt lesbar.
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(String.self, forKey: .id)
        name = try c.decode(String.self, forKey: .name)
        zu = try c.decode(Bool.self, forKey: .zu)
        sessions = try c.decode([String].self, forKey: .sessions)
        angepinnt = try c.decodeIfPresent(Bool.self, forKey: .angepinnt) ?? false
    }
}

// Senkrechtes Scrollen in der Übersicht (Mausrad und Trackpad). Mitten in der Liste wandert die Markierung von Ziel zu Ziel,
// die Liste folgt ihr, das Ereignis wird verschluckt. Steht die Markierung schon auf dem letzten Ziel und es geht weiter nach unten
// (oder auf dem ersten und weiter nach oben), geht das Ereignis an die Liste: sie scrollt normal bis ganz unten, z. B. zu den
// leeren Ordnern. Die Markierung bleibt dabei stehen, also springt die Liste nicht zurück (sie folgt nur einer neuen Markierung).
// Trackpad: einmal frei, bleibt der Rest der Geste samt Nachlauf frei. Sonst bliebe die Liste am Gummiband hängen.
public struct UebersichtScroll {
    public private(set) var summe: CGFloat = 0
    public private(set) var frei = false
    public init() {}

    // Neue Trackpad-Geste (Phase began oder mayBegin).
    public mutating func neueGeste() { summe = 0; frei = false }

    // true = Ereignis an die Liste weiterreichen. amEnde(runter) fragt, ob die Markierung in der Richtung schon am Ende steht,
    // schritt(runter) bewegt sie um ein Ziel.
    public mutating func ereignis(deltaY: CGFloat, praezise: Bool, trackpad: Bool, nachlauf: Bool,
                                  amEnde: (Bool) -> Bool, schritt: (Bool) -> Void) -> Bool {
        if trackpad, frei { return true }
        // Nachlauf nach dem Loslassen: verschluckt, sonst ruckelt die Liste weiter.
        if nachlauf { return false }
        // Inhalt nach oben (negativ) heißt: weiter nach unten in der Liste.
        if deltaY != 0, amEnde(deltaY < 0) {
            summe = 0
            frei = trackpad
            return true
        }
        summe += deltaY
        let schwelle: CGFloat = praezise ? 28 : 1
        while abs(summe) >= schwelle {
            let runter = summe < 0
            // Ende erreicht: der Rest dieses Ereignisses verfällt, erst das nächste scrollt die Liste.
            if amEnde(runter) { summe = 0; break }
            schritt(runter)
            summe += runter ? schwelle : -schwelle
        }
        return false
    }
}

public final class Projekte: ObservableObject {
    @Published public var sessions: [AgentSession] = []
    @Published public var reihenfolge: [String]
    // geöffnetes Projekt, nil = Karten. Beim Betreten bleibt keine Markierung aus einem anderen Projekt stehen
    // (Klick, Wischen, Suche). Die Rückkehr aus einer Session markiert danach ihre Session neu (zurProjekt).
    @Published public var offen: String? = nil {
        didSet {
            guard offen != oldValue else { return }
            // Die Mehrfachauswahl gilt nur im Projekt, in dem sie gemacht wurde: sonst trifft „Entfernen“ im neuen Projekt
            // auch Sessions aus dem alten.
            if !auswahl.isEmpty { auswahl = [] }
            guard let pfad = offen, let m = markiert else { return }
            if sessions.first(where: { $0.id == m })?.projekt != pfad { markiert = nil }
        }
    }
    @Published public var hover: String? = nil
    @Published public var zieht: String? = nil
    @Published public var geladen = false
    @Published public var sessionFolge: [String: [String]] = [:]   // lose Sessions je Projekt in eigener Reihenfolge
    @Published public var gruppen: [String: [Gruppe]] = [:]
    @Published public var angepinnt: [String: [String]] = [:]
    // Gruppe, deren Name gerade getippt wird. Ist die Gruppe beim Benennen noch ohne Namen (gerade angelegt), tragen ihre Sessions
    // den Namen erst nach dem Benennen: sonst holt ordnerAusNamen sie schon beim ersten Buchstaben wieder aus der Gruppe.
    @Published public var benennt: String? = nil {
        didSet {
            guard oldValue != benennt else { return }
            if let alt = oldValue, benenntLeerStart == alt { gruppeBenannt(alt) }
            if let neu = benennt, let g = gruppen.values.joined().first(where: { $0.id == neu }),
               g.name.trimmingCharacters(in: .whitespaces).isEmpty { benenntLeerStart = neu }
        }
    }
    var benenntLeerStart: String? = nil

    // Nach dem Benennen einer neuen Gruppe: die Sessions in ihr bekommen den Gruppennamen in den Namen („<Projekt> - <Ordner> - <Name>“).
    func gruppeBenannt(_ id: String) {
        for (pfad, liste) in gruppen {
            guard let g = liste.first(where: { $0.id == id }) else { continue }
            guard !g.name.trimmingCharacters(in: .whitespaces).isEmpty else { return }   // noch ohne Namen: Zustand bleibt für das nächste Benennen
            benenntLeerStart = nil
            for sid in g.sessions { ordnerImNamen(sid, ziel: id, pfad: pfad) }
            return
        }
    }
    @Published public var popupZu: Set<String> = []   // zugeklappte Reiter in den Popups oben rechts, Schlüssel aus `Meldungen.schluessel`
    @Published public var aktivZu: Set<String> = []   // zugeklappte Reiter im Reiter „Aktiv“ (oben und im Projekt), getrennt von den Popups
    @Published public var ablage: String? = nil     // Gruppe, über der gerade eine Session schwebt
    // Reiter oben in der Übersicht: alle Projekte oder nur Sessions, die warten oder arbeiten.
    @Published public var ansicht: Ansicht = .projekte
    // Markierte Session: die zuletzt offene, Pfeiltasten wandern weiter, Enter öffnet.
    @Published public var markiert: String? = nil
    @Published public var markiertProjekt: String? = nil   // markierte Karte in der Projektliste
    public var kartenSpalten = 1   // Spalten im Kartenraster der Projektliste, misst die KartenAnsicht (Pfeiltasten hoch und runter)
    // Reiter im Projekt: alle Sessions, nur die wartenden und arbeitenden, oder beendete zum Fortsetzen.
    public enum ProjektReiter: String { case alle, aktiv, resume }
    @Published public var imProjekt: ProjektReiter = .alle
    public var nurAktivImProjekt: Bool {
        get { imProjekt == .aktiv }
        set { imProjekt = newValue ? .aktiv : .alle }
    }

    // Mehrfachauswahl: Cmd+Klick nimmt eine Session dazu oder heraus, Shift+Klick einen Bereich. Esc leert sie.
    // Der Anker ist die zuletzt per Cmd+Klick gewählte Session. Shift+Klick wählt von ihm bis zur geklickten, dazu die Basis.
    @Published public var auswahl: [String] = [] { didSet { if auswahl.isEmpty { auswahlAnker = nil; auswahlBasis = [] } } }
    var auswahlAnker: String? = nil
    var auswahlBasis: [String] = []
    // Skill-Favoriten: stehen im Skills-Menü oben.
    @Published public var favoriten: [String] = []
    // Ungesendeter Prompt je Session. Bleibt beim Wechsel in die Übersicht, dort steht dann „Entwurf“.
    @Published public var entwuerfe: [String: String] = [:]
    public var entwurfBilder: [String: (pfade: [Int: String], zaehler: Int)] = [:]
    // Kontext in Prozent und Zeit der letzten Antwort je Session.
    @Published public var kontext: [String: Int] = [:]
    @Published public var aktivSekunden: [String: Int] = [:]   // Aktivzeit je Session-ID, aus den Dateien der App
    @Published public var antwort: [String: Double] = [:]
    // Wann eine Session zuletzt offen war. Neuere Antwort = Punkt „ungelesen“.
    @Published public var gesehen: [String: Double] = [:]
    public var gesehenBasis = Date().timeIntervalSince1970
    // Sessions, die gerade in einem Fenster offen sind: dort gibt es nichts Ungelesenes.
    @Published public var sichtbar: Set<String> = []

    public enum Ansicht: String { case projekte, aktiv }

    public var sessionOeffnen: ((AgentSession) -> Void)?
    public var neueSession: ((String, String?) -> Void)?             // Ordner, Name
    public var neueSessionInGruppe: ((String, String, String?) -> Void)?   // Ordner, Gruppe, Name
    // Neue Session erst benennen: Platzhalter-Zeile oben im Projekt oder unter der Gruppe. Enter startet sie.
    @Published public var entwurfPfad: String? = nil
    @Published public var entwurfGruppe: String? = nil
    @Published public var entwurfText = ""
    public var entwurfVorgabe = ""
    // Leeres Feld mit Enter: roter Rahmen an der Zeile für 1 Sekunde. Maus auf „Starten“: Fokusverlust verwirft den Entwurf dann nicht.
    @Published public var entwurfFehler = false
    public var entwurfAufKnopf = false

    // Das Feld nimmt nur den Namen der Session. Projekt und Ordner setzt die App davor: „<Projekt> - <Ordner> - <Name>“.
    public func entwurfBeginnen(_ pfad: String, gruppe: String?) {
        nurAktivImProjekt = false
        if let gruppe { gruppeAendern(gruppe, pfad: pfad) { $0.zu = false } }
        entwurfVorgabe = ""
        entwurfText = ""
        entwurfGruppe = gruppe
        entwurfPfad = pfad
    }

    // Ohne eigenen Namen startet nichts. Ohne Ordner (Plus oben) gilt ein Anfang „<Ordnername> - “ als Wahl dieses Ordners.
    public func entwurfFertig() {
        guard let pfad = entwurfPfad else { return }
        var name = entwurfText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty else {
            entwurfFehler = true
            DispatchQueue.main.asyncAfter(deadline: .now() + 1) { [weak self] in self?.entwurfFehler = false }
            NSSound.beep()
            return
        }
        var g = entwurfGruppe
        if g == nil, let m = SessionName.gruppenPraefix(name, gruppen: gruppenNamen(pfad)),
           let treffer = gruppen[pfad]?.first(where: { SessionName.gleich($0.name, m.gruppe) }) {
            g = treffer.id
            name = m.rest
        }
        let gName = g.flatMap { id in gruppen[pfad]?.first { $0.id == id }?.name }
        let voll = SessionName.voll(projekt: Projekte.name(pfad), gruppe: gName, name: name)
        entwurfAbbrechen()
        if let g { neueSessionInGruppe?(pfad, g, voll) } else { neueSession?(pfad, voll) }
    }

    public func entwurfAbbrechen() {
        entwurfPfad = nil
        entwurfGruppe = nil
        entwurfText = ""
        entwurfFehler = false
    }

    // Fokus oder Klick außerhalb der Zeile: verwerfen, außer die Maus steht auf „Starten“.
    func entwurfFokusVerloren() {
        guard entwurfPfad != nil, !entwurfAufKnopf else { return }
        entwurfAbbrechen()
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
    // „Aus der Liste entfernen“ bei Sessions, die nicht im Hintergrund laufen (Vordergrund, Chat): den Prozess beenden, nicht nur ausblenden.
    public var vordergrundBeenden: ((AgentSession) -> Void)?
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

    // Teile des Namens, wenn er dem Schema folgt und zum Projekt der Session passt.
    public func teile(_ s: AgentSession) -> SessionName.Teile? {
        SessionName.teile(titel(s), projekt: Projekte.name(s.projekt), gruppen: gruppenNamen(s.projekt))
    }

    // Nicht leere Gruppennamen des Projekts, damit Namen mit „ - “ in der Gruppe richtig zerlegt werden.
    func gruppenNamen(_ pfad: String) -> [String] {
        (gruppen[pfad] ?? []).map(\.name).filter { !$0.trimmingCharacters(in: .whitespaces).isEmpty }
    }

    // Beim Umbenennen steht nur der Name im Feld. Projekt und Ordner bleiben.
    public func umbenennStart(_ s: AgentSession) -> String { teile(s)?.name ?? titel(s) }
    // Ganzer Name „<Projekt> - <Ordner> - <Name>“ für Listen außerhalb des Projekts. Alte Namen ohne Schema werden umgerechnet, Projekt und Ordner stehen nie doppelt.
    public func vollerName(_ s: AgentSession) -> String { teile(s) != nil ? titel(s) : normiert(s).voll }

    func umbenennenFertig(_ s: AgentSession) {
        var neu = umbenennText.trimmingCharacters(in: .whitespacesAndNewlines)
        umbenennt = nil
        guard !neu.isEmpty else { return }
        if let t = teile(s), SessionName.teile(neu, projekt: Projekte.name(s.projekt)) == nil {
            neu = SessionName.voll(projekt: Projekte.name(s.projekt), gruppe: t.gruppe, name: neu)
        }
        guard neu != titel(s), neu != s.name else { return }
        namen[s.id] = neu
        umbenennen?(s, neu)
    }

    // Name nach einem Wechsel des Ordners anpassen: Ordner ersetzt, eingesetzt oder (nil) durch den Platzhalter ersetzt.
    func ordnerImNamen(_ id: String, ziel: String?, pfad: String) {
        guard let s = sessions.first(where: { $0.id == id }) ?? verlaufAlle[pfad]?.first(where: { $0.id == id }) else { return }
        let projekt = Projekte.name(pfad)
        let zielGruppe = ziel.flatMap { z in gruppen[pfad]?.first { $0.id == z } }
        // Gruppe ohne Namen (gerade angelegt): der Name bleibt, bis sie einen hat.
        if let zielGruppe, zielGruppe.name.trimmingCharacters(in: .whitespaces).isEmpty { return }
        let gName = zielGruppe?.name
        let aktuell = titel(s)
        var basis = aktuell
        if let t = SessionName.teile(aktuell, projekt: projekt, gruppen: gruppenNamen(pfad)) {
            basis = t.name
        } else if let m = SessionName.gruppenPraefix(aktuell, gruppen: gruppenNamen(pfad)) {
            basis = m.rest   // alter Name „<Ordner> - <Name>“
        }
        let neu = SessionName.voll(projekt: projekt, gruppe: gName, name: basis)
        guard neu != aktuell else { return }
        namen[id] = neu
        umbenennen?(s, neu)
    }

    // Fallback für Namen ohne Schema („<Ordner> - <Name>“ oder frei): Ordner aus dem alten Namensanfang oder der bisherigen Gruppe, sonst Platzhalter.
    public func normiert(_ s: AgentSession) -> (voll: String, gruppe: String?) {
        let pfad = s.projekt
        let aktuell = titel(s)
        var gruppe: Gruppe? = nil
        var name = aktuell
        let alle = gruppen[pfad] ?? []
        if let id = gruppeVon(s.id, pfad: pfad), let g = alle.first(where: { $0.id == id }) {
            // Liegt die Session schon in einer Gruppe, bleibt sie dort. Nur deren eigener Namensanfang wird abgeschnitten.
            gruppe = g
            if let m = SessionName.gruppenPraefix(aktuell, gruppen: [g.name]) { name = m.rest }
        } else if let m = SessionName.gruppenPraefix(aktuell, gruppen: gruppenNamen(pfad)),
                  let g = alle.first(where: { SessionName.gleich($0.name, m.gruppe) }) {
            gruppe = g
            name = m.rest
        }
        let gName = gruppe.flatMap { $0.name.isEmpty ? nil : $0.name }
        return (SessionName.voll(projekt: Projekte.name(pfad), gruppe: gName, name: name), gName == nil ? nil : gruppe?.id)
    }

    // Nach Schema benannte Sessions wandern in ihren Ordner. Laufende Sessions ohne Schema bekommen es einmal (Name und Ordner),
    // den Namen nur, wenn sie keinen eigenen Titel haben.
    var normiertGesehen: Set<String> = []

    // Der Ordner steht im Namen: eine Session mit „<Projekt> - <Ordner> - …“ liegt wieder in diesem Ordner, auch nach Resume.
    func ordnerAusNamen(_ liste: [AgentSession]) {
        for s in liste {
            // Die gerade gezogene Session ändert ihren Ordner erst beim Ablegen (zugFertig), der Name hinkt währenddessen hinterher.
            if s.id == zieht { continue }
            guard let t = teile(s) else {
                // Beginnt der Name schon mit „<Projekt> - “ und enthält ein zweites „ - “, gilt er als Schema und wird nie erneut präfixiert.
                if let n = SessionName.nachProjekt(titel(s), projekt: Projekte.name(s.projekt)), n.rest.contains(SessionName.trenner) { continue }
                // Ohne Schema: laufende Session in einem bekannten Projekt einmal anpassen. Beendete zeigt der Resume-Reiter nur umgerechnet.
                guard !s.beendet, !s.name.isEmpty, reihenfolge.contains(s.projekt), normiertGesehen.insert(s.id).inserted else { continue }
                let n = normiert(s)
                // Umbenennen nur ohne eigenen Titel. Ein eigener Titel (--name, /rename) bleibt, auch ohne Schema: nie ein /rename.
                if !s.eigenerTitel, n.voll != titel(s) { namen[s.id] = n.voll; umbenennen?(s, n.voll) }
                if let g = n.gruppe, gruppeVon(s.id, pfad: s.projekt) != g { legen(s.id, inGruppe: g, ansEnde: true, pfad: s.projekt, umbenennen: false) }
                continue
            }
            let pfad = s.projekt
            let jetzt = gruppeVon(s.id, pfad: pfad)
            let alle = gruppen[pfad] ?? []
            let jetztGruppe = alle.first { $0.id == jetzt }
            // Liegt die Session in einer Gruppe ohne Namen (gerade angelegt), sagt der Name nichts über den Ordner: nichts anfassen.
            if let jetztGruppe, jetztGruppe.name.trimmingCharacters(in: .whitespaces).isEmpty { continue }
            // Dasselbe, solange der Name der Gruppe getippt wird: ihre Sessions bekommen den Namen erst danach (gruppeBenannt).
            if let jetzt, jetzt == benennt { continue }
            if let gn = t.gruppe {
                // Liegt sie schon in einer Gruppe dieses Namens (auch bei gleichnamigen Gruppen), bleibt sie dort.
                if let jetztGruppe, SessionName.gleich(jetztGruppe.name, gn) { continue }
                guard let g = alle.first(where: { !$0.name.isEmpty && SessionName.gleich($0.name, gn) }) else { continue }
                if jetzt != g.id { legen(s.id, inGruppe: g.id, ansEnde: true, pfad: pfad, umbenennen: false) }
            } else if jetzt != nil {
                legen(s.id, inGruppe: nil, ansEnde: true, pfad: pfad, umbenennen: false)
            }
        }
    }
    public var ordnerWaehlen: (() -> Void)?
    public var sucheOeffnen: (() -> Void)?
    public var einstellungenOeffnen: (() -> Void)?

    let speichern: Bool

    public init(reihenfolge: [String]? = nil) {
        speichern = reihenfolge == nil
        let d = UserDefaults.standard
        let roh = reihenfolge ?? (d.stringArray(forKey: "projektReihenfolge") ?? [])
        // Worktree-Pfade aus älteren Versionen auf den Projektordner abbilden, ohne Doppelte.
        var gesehenPfade = Set<String>()
        self.reihenfolge = roh.map { AgentSession.projekt(von: $0) }.filter { gesehenPfade.insert($0).inserted }
        guard speichern else { return }
        sessionFolge = (d.dictionary(forKey: "sessionReihenfolge") as? [String: [String]]) ?? [:]
        angepinnt = (d.dictionary(forKey: "sessionAngepinnt") as? [String: [String]]) ?? [:]
        if let roh = d.data(forKey: "sessionGruppen"), let g = try? JSONDecoder().decode([String: [Gruppe]].self, from: roh) { gruppen = g }
        // Worktree-Schlüssel auf das Projekt zusammenführen, Einträge des Projekts bleiben.
        let vorher = (sessionFolge, angepinnt, gruppen)
        // Projekt zuerst, dann die Worktrees nach Pfad. Arrays hängen an, Doppelte (gleiche ID) fallen weg.
        func zusammen<E>(_ m: [String: [E]], id: (E) -> String) -> [String: [E]] {
            var n: [String: [E]] = [:]
            for (k, w) in m.sorted(by: { ($0.key == AgentSession.projekt(von: $0.key) ? 0 : 1, $0.key) < ($1.key == AgentSession.projekt(von: $1.key) ? 0 : 1, $1.key) }) {
                var ids = Set((n[AgentSession.projekt(von: k)] ?? []).map(id))
                n[AgentSession.projekt(von: k), default: []] += w.filter { ids.insert(id($0)).inserted }
            }
            return n
        }
        sessionFolge = zusammen(sessionFolge) { $0 }; angepinnt = zusammen(angepinnt) { $0 }; gruppen = zusammen(gruppen) { $0.id }
        if vorher.0 != sessionFolge || vorher.1 != angepinnt || vorher.2 != gruppen { sichern() }
        if self.reihenfolge != roh { d.set(self.reihenfolge, forKey: "projektReihenfolge") }
        ausgeblendet = Set(d.stringArray(forKey: "sessionAusgeblendet") ?? [])
        favoriten = d.stringArray(forKey: "skillFavoriten") ?? []
        entwuerfe = (d.dictionary(forKey: "promptEntwuerfe") as? [String: String]) ?? [:]
        // Bildpfade der Entwürfe: Dateien, die es nicht mehr gibt, fallen weg. Der Zähler bleibt, damit neue Bilder keine Nummer doppelt belegen.
        let bilderRoh = (d.dictionary(forKey: "promptEntwurfBilder") as? [String: [String: Any]]) ?? [:]
        for (id, e) in bilderRoh where entwuerfe[id] != nil {
            guard let zaehler = e["zaehler"] as? Int, let roh = e["pfade"] as? [String: String] else { continue }
            var pfade: [Int: String] = [:]
            for (nr, pfad) in roh { if let n = Int(nr), FileManager.default.fileExists(atPath: pfad) { pfade[n] = pfad } }
            if !pfade.isEmpty { entwurfBilder[id] = (pfade: pfade, zaehler: zaehler) }
        }
        gesehen = (d.dictionary(forKey: "sessionGesehen") as? [String: Double]) ?? [:]
        if d.double(forKey: "sessionGesehenBasis") > 0 { gesehenBasis = d.double(forKey: "sessionGesehenBasis") } else { d.set(gesehenBasis, forKey: "sessionGesehenBasis") }
    }

    // MARK: Auswahl, Favoriten, Ungelesen

    public func auswaehlen(_ id: String, bereich: Bool) {
        let folge = sichtbareFolge().map(\.id)
        markiert = id
        if bereich, let a = auswahlAnker, let i = folge.firstIndex(of: a), let j = folge.firstIndex(of: id) {
            // Wie im Finder: der Bereich ersetzt den vorigen Bereich, der Anker bleibt stehen.
            auswahl = auswahlBasis + folge[min(i, j)...max(i, j)].filter { !auswahlBasis.contains($0) }
            return
        }
        // Cmd+Klick nimmt dazu oder heraus. Shift+Klick ohne Anker beginnt die Auswahl.
        if !auswahl.contains(id) { auswahl.append(id) } else if !bereich { auswahl.removeAll { $0 == id } }
        auswahlAnker = auswahl.isEmpty ? nil : id
        auswahlBasis = auswahl
    }

    public func entwurfMerken(_ id: String, text: String, bilder: [Int: String], zaehler: Int) {
        if EingabeZustand.leer(text) {
            guard entwuerfe[id] != nil else { return }
            entwuerfe[id] = nil
            entwurfBilder[id] = nil
        } else {
            guard entwuerfe[id] != text || (entwurfBilder[id]?.pfade ?? [:]) != bilder else { return }
            entwuerfe[id] = text
            entwurfBilder[id] = bilder.isEmpty ? nil : (bilder, zaehler)
        }
        entwuerfeSichern()
    }

    // Entwürfe samt Bildpfaden in UserDefaults ablegen. Das Fenster ruft es beim Beenden der App auf, entwurfMerken bei jeder Änderung.
    public func entwuerfeSichern() {
        guard speichern else { return }
        let d = UserDefaults.standard
        d.set(entwuerfe, forKey: "promptEntwuerfe")
        var roh: [String: [String: Any]] = [:]
        for (id, b) in entwurfBilder where entwuerfe[id] != nil && !b.pfade.isEmpty {
            roh[id] = ["zaehler": b.zaehler, "pfade": Dictionary(uniqueKeysWithValues: b.pfade.map { (String($0.key), $0.value) })]
        }
        d.set(roh, forKey: "promptEntwurfBilder")
    }

    public func favoritUmschalten(_ n: String) {
        if let i = favoriten.firstIndex(of: n) { favoriten.remove(at: i) } else { favoriten.append(n) }
        if speichern { UserDefaults.standard.set(favoriten, forKey: "skillFavoriten") }
    }

    // Skills als Menüpunkte mit Stern. Klick startet den Skill.
    func skillPunkte(_ skills: [String], _ starten: @escaping (String) -> Void) -> [MenuePunkt] {
        skills.map { n in
            MenuePunkt(n, favorit: favoriten.contains(n), favoritAendern: { [weak self] in self?.favoritUmschalten(n) }) { starten(n) }
        }
    }

    public func zusatzSetzen(kontext k: [String: Int], antwort a: [String: Double]) {
        if k != kontext { kontext = k }
        if a != antwort { antwort = a }
    }

    // Ungelesen: Claude hat geantwortet, nachdem die Session zuletzt offen war. Arbeitet sie noch, zählt es nicht.
    public func ungelesen(_ s: AgentSession) -> Bool {
        guard !s.arbeitet, !s.beendet, !sichtbar.contains(s.id), let a = antwort[s.id] else { return false }
        return a > (gesehen[s.id] ?? gesehenBasis) + 1
    }

    public func gesehenSetzen(_ id: String) {
        let jetzt = Date().timeIntervalSince1970
        gesehen[id] = jetzt
        guard speichern else { return }
        gesehen = gesehen.filter { $0.value > jetzt - 30 * 86400 }
        UserDefaults.standard.set(gesehen, forKey: "sessionGesehen")
    }

    func sichern() {
        guard speichern else { return }
        let d = UserDefaults.standard
        d.set(reihenfolge, forKey: "projektReihenfolge")
        d.set(sessionFolge, forKey: "sessionReihenfolge")
        d.set(angepinnt, forKey: "sessionAngepinnt")
        if let roh = try? JSONEncoder().encode(gruppen) { d.set(roh, forKey: "sessionGruppen") }
    }

    // Projekte entstehen nur von Hand (Plus, Startordner). Sessions in Ordnern ohne Projekt erscheinen nur unter „Aktiv“.
    public func setzen(_ neu: [AgentSession]) {
        if neu != sessions { sessions = neu }
        // Eigener Name gilt, bis Claude Code ihn selbst meldet.
        for s in neu where namen[s.id] == s.name { namen[s.id] = nil }
        ordnerAusNamen(neu)
        if !geladen { geladen = true }
    }

    // Projekte mit aktiven Sessions: erst die Karten in ihrer Reihenfolge, dann Ordner ohne Karte.
    public func aktiveProjekte() -> [String] {
        let pfade = Set(sessions.filter { $0.wartet || $0.arbeitet }.map(\.projekt))
        return reihenfolge.filter { pfade.contains($0) } + pfade.subtracting(reihenfolge).sorted()
    }

    public func hinzufuegen(_ ordner: String) {
        let pfad = AgentSession.projekt(von: ordner)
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
        sessions.filter { $0.projekt == pfad && !$0.beendet && !ausgeblendet.contains($0.id) }.sorted { ($0.rang, -$0.startedAt) < ($1.rang, -$1.startedAt) }
    }

    func mitBeendeten(in pfad: String) -> [AgentSession] {
        sessions.filter { $0.projekt == pfad && !ausgeblendet.contains($0.id) }.sorted { ($0.beendet ? 1 : 0, $0.rang, -$0.startedAt) < ($1.beendet ? 1 : 0, $1.rang, -$1.startedAt) }
    }

    // Beendete Sessions, die weder angepinnt noch in einer Gruppe sind. Neueste zuerst.
    public func beendete(in pfad: String) -> [AgentSession] {
        let weg = Set(angepinnt[pfad] ?? []).union((gruppen[pfad] ?? []).flatMap(\.sessions))
        return sessions.filter { $0.projekt == pfad && $0.beendet && !weg.contains($0.id) && !ausgeblendet.contains($0.id) }.sorted { $0.startedAt > $1.startedAt }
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

    // Einstellungen der App (leere Ordner unten, Wartende nach oben). Für Selbsttests austauschbar.
    public var einstellungen: AppEinstellungen = .shared

    // Ordner in Anzeigereihenfolge: angepinnte zuerst (eigene Reihenfolge), dann die übrigen, bei „Wartende nach oben“ die mit
    // wartender Session zuerst. `unten` sind bei „Leere Ordner unten“ die leeren, nicht angepinnten Ordner, alphabetisch.
    // Ohne beide Einstellungen: angepinnte zuerst, sonst die gespeicherte Reihenfolge.
    public func gruppenAnzeige(in pfad: String) -> (vorn: [Gruppe], unten: [Gruppe]) {
        let alle = gruppen[pfad] ?? []
        let pins = alle.filter(\.angepinnt)
        var rest = alle.filter { !$0.angepinnt }
        var unten: [Gruppe] = []
        if einstellungen.leereOrdnerUnten {
            unten = rest.filter { ordnerLeerUnten($0, pfad: pfad) }
                .sorted { a, b in
                    let c = a.name.localizedCaseInsensitiveCompare(b.name)
                    return c == .orderedSame ? a.id < b.id : c == .orderedAscending
                }
            let ids = Set(unten.map(\.id))
            rest = rest.filter { !ids.contains($0.id) }
        }
        if einstellungen.wartendeNachOben {
            let wartend = rest.filter { g in inGruppe(g, pfad: pfad).contains { $0.wartet && !$0.beendet } }
            let ids = Set(wartend.map(\.id))
            rest = wartend + rest.filter { !ids.contains($0.id) }
        }
        return (pins + rest, unten)
    }

    // Leerer, nicht angepinnter Ordner, der bei „Leere Ordner unten“ ganz nach unten gehört. Ein Ordner, dessen Name gerade getippt
    // wird oder in dem ein Entwurf steht, bleibt an seinem Platz.
    func ordnerLeerUnten(_ g: Gruppe, pfad: String) -> Bool {
        einstellungen.leereOrdnerUnten && !g.angepinnt && benennt != g.id && entwurfGruppe != g.id && inGruppe(g, pfad: pfad).isEmpty
    }

    // Lose Sessions in Anzeigereihenfolge. Bei „Wartende nach oben“ stehen wartende zuerst, sonst wie `lose(in:)`.
    public func loseAnzeige(in pfad: String) -> [AgentSession] {
        let l = lose(in: pfad)
        guard einstellungen.wartendeNachOben else { return l }
        return l.filter(\.wartet) + l.filter { !$0.wartet }
    }

    public func gruppeVon(_ id: String, pfad: String) -> String? {
        (gruppen[pfad] ?? []).first { $0.sessions.contains(id) }?.id
    }

    // Session in eine Gruppe legen (nil = wieder lose). Optional vor eine bestimmte Session.
    public func legen(_ id: String, inGruppe ziel: String?, vor: String? = nil, ansEnde: Bool = false, pfad: String, umbenennen: Bool = true) {
        let vorher = gruppeVon(id, pfad: pfad)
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
        // Nur bei einem Wechsel des Ordners: der Name zieht mit (Ordner ersetzt, eingesetzt oder entfernt).
        if umbenennen, vorher != ziel { ordnerImNamen(id, ziel: ziel, pfad: pfad) }
    }

    public func gruppeAnlegen(_ pfad: String) {
        let g = Gruppe(id: UUID().uuidString, name: "", zu: false, sessions: [])
        gruppen[pfad, default: []].insert(g, at: 0)
        benennt = g.id
        sichern()
    }

    public func gruppeAendern(_ id: String, pfad: String, _ tun: (inout Gruppe) -> Void) {
        guard var g = gruppen[pfad], let i = g.firstIndex(where: { $0.id == id }) else { return }
        let alt = g[i].name
        tun(&g[i])
        // Ein „ - “ im Gruppennamen würde den Session-Namen „<Projekt> - <Ordner> - <Name>“ falsch teilen: Halbgeviertstrich statt Bindestrich.
        if g[i].name != alt { g[i].name = g[i].name.replacingOccurrences(of: SessionName.trenner, with: " – ") }
        gruppen[pfad] = g
        sichern()
    }

    // Drag and Drop der Gruppen: die gezogene Gruppe rückt an die Stelle der Gruppe unter dem Zeiger.
    public func gruppeVerschieben(_ id: String, zu ziel: String, pfad: String) {
        guard id != ziel, var g = gruppen[pfad], let von = g.firstIndex(where: { $0.id == id }),
              let nach = g.firstIndex(where: { $0.id == ziel }) else { return }
        // Angepinnte und nicht angepinnte Ordner bleiben getrennt. Leere Ordner liegen unten und lassen sich nicht nach oben ziehen:
        // weder sie selbst noch ein Ablegen vor oder hinter sie ändert die Reihenfolge (sonst spränge die Anzeige).
        guard g[von].angepinnt == g[nach].angepinnt else { return }
        if ordnerLeerUnten(g[von], pfad: pfad) || ordnerLeerUnten(g[nach], pfad: pfad) { return }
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

    // Reiter „Resume“: alle beendeten Sessions des Projekts, auch aus Gruppen. Neueste zuerst.
    // Reiter Resume: Verläufe des Projekts wie claude --resume, die im Projektreiter nicht stehen (ausgeblendete, aus Claudes Liste entfernte).
    @Published public var verlaufAlle: [String: [AgentSession]] = [:]
    public var verlaufLaden: (() -> Void)?
    public var resumePfad: String? { imProjekt == .resume ? offen : nil }

    // Nur Verläufe, die der Projektreiter nicht schon führt (laufend, wartend, beendet, gepinnt, in Gruppen). Ausgeblendete und aus Claudes Liste entfernte bleiben hier.
    public func fortsetzbar(in pfad: String) -> [AgentSession] {
        let imProjekt = Set(mitBeendeten(in: pfad).map(\.id))
        let alle = verlaufAlle[pfad] ?? sessions.filter { $0.projekt == pfad && $0.beendet }.sorted { $0.startedAt > $1.startedAt }
        return alle.filter { !imProjekt.contains($0.id) }
    }

    // Sessions in der Reihenfolge, in der sie auf dem Bildschirm stehen. Pfeiltasten folgen ihr. Im Reiter „Aktiv“ die Sessions des Baums
    // ohne zugeklappte.
    public func sichtbareFolge() -> [AgentSession] {
        guard let pfad = offen else { return ansicht == .aktiv ? aktivBaum().compactMap(\.session) : [] }
        if imProjekt == .aktiv { return aktivBaum(in: pfad).compactMap(\.session) }
        if imProjekt == .resume { return fortsetzbar(in: pfad) }
        var l = gepinnt(in: pfad)
        let anzeige = gruppenAnzeige(in: pfad)
        for g in anzeige.vorn where !g.zu { l += inGruppe(g, pfad: pfad) }
        l += loseAnzeige(in: pfad)
        for g in anzeige.unten where !g.zu { l += inGruppe(g, pfad: pfad) }
        if beendetOffen.contains(pfad) { l += beendete(in: pfad).prefix(60) }
        return l
    }

    // Pfeil hoch und runter bewegen die Markierung, Enter öffnet die markierte Session. In der Projektliste öffnet Enter die markierte Karte.
    public func taste(_ code: UInt16) -> Bool {
        if offen == nil, ansicht == .projekte, code == 36 || code == 76 { return karteOeffnen() }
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
            // Wie beim Mausklick: eine fortgesetzte Session, die ausgeblendet war, steht danach wieder in der Liste.
            if ausgeblendet.contains(s.id) { einblenden(s.id) }
            sessionOeffnen?(s)
            return true
        case 53:
            guard !auswahl.isEmpty else { return false }
            auswahl = []
            return true
        default:
            return false
        }
    }

    // Scrollen und Wischen nach oben oder unten bewegt die Markierung: in der Projektliste von Karte zu Karte,
    // sonst von Session zu Session wie die Pfeiltasten.
    public func scrollSchritt(runter: Bool) -> Bool {
        if offen == nil && ansicht == .projekte {
            guard !reihenfolge.isEmpty else { return false }
            let i = markiertProjekt.flatMap { reihenfolge.firstIndex(of: $0) }
            let n = i.map { runter ? min($0 + 1, reihenfolge.count - 1) : max($0 - 1, 0) } ?? (runter ? 0 : reihenfolge.count - 1)
            markiertProjekt = reihenfolge[n]
            return true
        }
        return taste(runter ? 125 : 126)
    }

    // Steht die Markierung in dieser Richtung schon auf dem letzten Ziel (runter) oder dem ersten (hoch)? Dann bewegt
    // scrollSchritt nichts mehr. Eine leere Liste zählt als Ende. Ohne Markierung in der Liste ist es kein Ende: der Schritt setzt sie.
    public func amEnde(runter: Bool) -> Bool {
        if offen == nil && ansicht == .projekte {
            guard let i = markiertProjekt.flatMap({ reihenfolge.firstIndex(of: $0) }) else { return reihenfolge.isEmpty }
            return i == (runter ? reihenfolge.count - 1 : 0)
        }
        let folge = sichtbareFolge()
        guard let i = markiert.flatMap({ m in folge.firstIndex { $0.id == m } }) else { return folge.isEmpty }
        return i == (runter ? folge.count - 1 : 0)
    }

    // Wischen in ein Projekt: die markierte Karte, sonst die Karte unter dem Mauszeiger, sonst die vom Aufrufer genannte.
    public func hineingehen(vorgabe: String? = nil) -> Bool {
        guard offen == nil, ansicht == .projekte else { return false }
        guard let pfad = [markiertProjekt, hover, vorgabe, reihenfolge.first].compactMap({ $0 }).first(where: { reihenfolge.contains($0) }) else { return false }
        auswahl = []
        markiertProjekt = pfad
        offen = pfad
        return true
    }

    // Wischen aus einem Projekt: zurück zu den Karten, die Karte bleibt markiert.
    public func rausgehen() -> Bool {
        guard let pfad = offen else { return false }
        auswahl = []
        markiertProjekt = pfad
        offen = nil
        return true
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

    // Ziehen verschiebt schon beim Überfahren. Stand vor dem Zug, damit ein abgebrochener Zug nichts verändert.
    var zugStart: (gruppen: [String: [Gruppe]], folge: [String: [String]])? = nil
    var losSeit: Date? = nil

    public func zugBeginnen(_ id: String) {
        zieht = id
        zugStart = (gruppen, sessionFolge)
        losSeit = nil
    }

    // Abgelegt: die neue Stelle gilt.
    // Beim Überfahren wird nur verschoben (legen mit umbenennen: false). Erst hier zieht der Name mit, wenn die Session in einem
    // anderen Ordner gelandet ist: ein abgebrochener Zug (ziehenAufraeumen) benennt nie um.
    public func zugFertig() {
        let id = zieht, start = zugStart
        zieht = nil
        ablage = nil
        zugStart = nil
        losSeit = nil
        guard let id, !id.hasPrefix(Projekte.gruppenZug), let start,
              let pfad = sessions.first(where: { $0.id == id })?.projekt ?? offen else { return }
        let vorher = (start.gruppen[pfad] ?? []).first { $0.sessions.contains(id) }?.id
        let jetzt = gruppeVon(id, pfad: pfad)
        if vorher != jetzt { ordnerImNamen(id, ziel: jetzt, pfad: pfad) }
    }

    // Abgebrochenes Ziehen: SwiftUI meldet kein Ende, also nach dem Loslassen der Maustaste aufräumen.
    // Ohne Ablegen gilt nach 1,5 s wieder der Stand vor dem Zug (ein kurzer Zug beim Klicken verschob sonst Sessions in fremde Gruppen).
    public func ziehenAufraeumen(jetzt: Date = Date(), maustaste: Bool = NSEvent.pressedMouseButtons != 0) {
        guard zieht != nil || ablage != nil, !maustaste else { losSeit = nil; return }
        guard let seit = losSeit else { losSeit = jetzt; return }
        guard jetzt.timeIntervalSince(seit) >= 1.5 else { return }
        if let z = zugStart {
            gruppen = z.gruppen
            sessionFolge = z.folge
            sichern()
        }
        zieht = nil
        ablage = nil
        zugStart = nil
        losSeit = nil
    }

    // Session zur ID: aus der Liste, sonst aus den Verläufen des Reiters Resume.
    func sessionZu(_ id: String) -> AgentSession? {
        if let s = sessions.first(where: { $0.id == id }) { return s }
        for liste in verlaufAlle.values { if let s = liste.first(where: { $0.id == id }) { return s } }
        return nil
    }

    // Rechtsklick-Menü einer Session.
    // Menü für mehrere gewählte Sessions: jede Aktion gilt für alle.
    public func menueAuswahl() -> [MenuePunkt] {
        // Auch Sessions aus dem Reiter Resume: sie liegen nur in verlaufAlle, nicht in sessions (Verläufe über 7 Tage).
        let liste = auswahl.compactMap { sessionZu($0) }
        guard !liste.isEmpty else { return [] }
        var punkte: [MenuePunkt] = []
        // Skills, die alle gewählten Sessions kennen. Klick startet den Skill in jeder von ihnen.
        let je = liste.map { Set(skillsLesen($0)) }
        let gemeinsam = skillsLesen(liste[0]).filter { n in je.allSatisfy { $0.contains(n) } }
        if !gemeinsam.isEmpty {
            punkte.append(MenuePunkt("Skills", symbol: "sparkles", unter: skillPunkte(gemeinsam) { [weak self] n in
                for s in liste { self?.skillStarten?(s, n) }
                self?.auswahl = []
            }))
        }
        // Gruppen gibt es je Projekt: nur wenn alle gewählten Sessions im selben Projekt liegen.
        if Set(liste.map(\.projekt)).count == 1, let pfad = liste.first?.projekt {
            var gruppenPunkte = [MenuePunkt("Neue Gruppe", symbol: "plus") { [weak self] in
                guard let self else { return }
                self.gruppeAnlegen(pfad)
                if let g = self.gruppen[pfad]?.first { for s in liste { self.legen(s.id, inGruppe: g.id, pfad: pfad) } }
                self.auswahl = []
            }]
            for g in gruppen[pfad] ?? [] {
                gruppenPunkte.append(MenuePunkt(g.name.isEmpty ? "Gruppe" : g.name, symbol: "folder") { [weak self] in
                    for s in liste { self?.legen(s.id, inGruppe: g.id, pfad: pfad) }
                    self?.auswahl = []
                })
            }
            punkte.append(MenuePunkt("In Gruppe hinzufügen", symbol: "folder.badge.plus", unter: gruppenPunkte))
            if liste.contains(where: { gruppeVon($0.id, pfad: pfad) != nil }) {
                punkte.append(MenuePunkt("Aus der Gruppe nehmen", symbol: "arrow.uturn.left") { [weak self] in
                    for s in liste { self?.legen(s.id, inGruppe: nil, pfad: pfad) }
                    self?.auswahl = []
                })
            }
        }
        // Sammelaktionen lassen arbeitende und wartende Sessions aus: sie zu beenden ist ein eigener Punkt mit eigener Zahl.
        let ruhig = liste.filter { !$0.arbeitet && !$0.wartet }
        let aktiv = liste.filter { $0.arbeitet || $0.wartet }
        let laufen = ruhig.filter { $0.kind == "background" }
        if !laufen.isEmpty {
            punkte.append(MenuePunkt("Beenden (\(laufen.count))", symbol: "stop.circle") { [weak self] in
                for s in laufen { self?.beenden?(s) }
                self?.auswahl = []
            })
        }
        if !ruhig.isEmpty {
            punkte.append(MenuePunkt("Aus der Liste entfernen (\(ruhig.count))", symbol: "xmark.circle", gefahr: true) { [weak self] in
                for s in ruhig {
                    self?.entfernenVorbereiten(s)
                    self?.ausblenden(s.id)
                }
                self?.auswahl = []
            })
        }
        if !aktiv.isEmpty {
            punkte.append(MenuePunkt("Auch arbeitende beenden (\(aktiv.count))", symbol: "stop.circle.fill", gefahr: true) { [weak self] in
                for s in aktiv { self?.aktivBeenden(s) }
                self?.auswahl = []
            })
        }
        return punkte
    }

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
            punkte.append(MenuePunkt("Skills", symbol: "sparkles", unter: skillPunkte(skills) { [weak self] n in self?.skillStarten?(s, n) }))
        }
        punkte += [
            MenuePunkt("Session-ID kopieren", symbol: "doc.on.doc") {
                NSPasteboard.general.clearContents()
                NSPasteboard.general.setString(s.id, forType: .string)
            },
            MenuePunkt("Umbenennen", symbol: "pencil") { [weak self] in
                self?.umbenennText = self?.umbenennStart(s) ?? s.titel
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
        if s.arbeitet || s.wartet {
            // Arbeitende und wartende Sessions werden nie still gestoppt: „Beenden“ und „Aus der Liste entfernen“ fehlen,
            // der Stopp ist ein eigener Punkt.
            punkte.append(MenuePunkt("Auch arbeitende beenden (1)", symbol: "stop.circle.fill", gefahr: true) { [weak self] in self?.aktivBeenden(s) })
            return punkte
        }
        // Beenden: Hintergrund-Session anhalten, sie steht danach unter „Beendet“.
        if s.kind == "background" {
            punkte.append(MenuePunkt("Beenden", symbol: "stop.circle") { [weak self] in self?.beenden?(s) })
        }
        // Aus der Liste entfernen: ruhende Session ausblenden, ein übrig gebliebener Prozess wird vorher beendet. Der Verlauf bleibt.
        punkte.append(MenuePunkt("Aus der Liste entfernen", symbol: "xmark.circle", gefahr: true) { [weak self] in
            self?.entfernenVorbereiten(s)
            self?.ausblenden(s.id)
        })
        return punkte
    }

    // Arbeitende oder wartende Session ausdrücklich beenden. Hintergrund-Sessions wie „Beenden“ (stop und rm, bleibt die Session
    // bestehen, blendet main.swift sie wieder ein), Vordergrund-Sessions und Chats wie bisher „Entfernen“: Prozess beenden, ausblenden.
    func aktivBeenden(_ s: AgentSession) {
        entfernenVorbereiten(s)
        if s.kind != "background" { ausblenden(s.id) }
    }

    // Vor dem Ausblenden den Prozess beenden: Hintergrund-Sessions über `beenden`, Vordergrund-Sessions und Chats über
    // `vordergrundBeenden`. Beendete Sessions haben keinen Prozess mehr.
    func entfernenVorbereiten(_ s: AgentSession) {
        if s.kind == "background" { beenden?(s) } else if !s.beendet { vordergrundBeenden?(s) }
    }

    public static func name(_ pfad: String) -> String { (pfad as NSString).lastPathComponent }
    public static func kurzPfad(_ pfad: String) -> String {
        pfad.hasPrefix(NSHomeDirectory()) ? "~" + pfad.dropFirst(NSHomeDirectory().count) : pfad
    }
}

enum Status {
    static let fragt = Farbe.dyn("fragt") { $0.fragt }       // rot = Claude fragt (Erlaubnis, Auswahl), ohne Antwort geht nichts weiter
    static let wartet = Farbe.balkenGelb                     // orange = fertig, wartet auf die nächste Nachricht (warmer Messington)
    static let arbeitet = Farbe.dyn("arbeitet") { $0.arbeitet }  // grün = hier wird gearbeitet
    static let ruhig = Farbe.dyn("ruhig") { $0.ruhig }
    static let update = Farbe.dyn("update") { $0.update }     // rosa = neue Version verfügbar

    static func farbe(_ s: AgentSession) -> Color { s.fragt ? fragt : s.wartet ? wartet : s.arbeitet ? arbeitet : ruhig }
    static func text(_ s: AgentSession) -> String {
        s.beendet ? "beendet" : s.fragt ? "fragt dich" : s.wartet ? "wartet auf dich" : s.arbeitet ? "arbeitet" : s.state == "done" ? "offen" : (s.state.isEmpty ? "bereit" : s.state)
    }
}

// Sessions einer Liste nach Signal. Jede zählt nur einmal: rot vor orange vor grün.
public struct Zaehler: Equatable {
    public let fragen: Int
    public let warten: Int
    public let arbeiten: Int

    public init(_ liste: [AgentSession]) {
        fragen = liste.filter(\.fragt).count
        warten = liste.filter { $0.wartet && !$0.fragt }.count
        arbeiten = liste.filter(\.arbeitet).count
    }

    // Farbe für Ordnersymbol und Kontur: nur wenn du dran bist.
    var signal: Color? { fragen > 0 ? Status.fragt : warten > 0 ? Status.wartet : nil }
}

// Die drei Zahlen nebeneinander, je nur wenn über 0.
struct Zahlen: View {
    let z: Zaehler
    var body: some View {
        if z.fragen > 0 { Zahl(n: z.fragen, farbe: Status.fragt) }
        if z.warten > 0 { Zahl(n: z.warten, farbe: Status.wartet) }
        if z.arbeiten > 0 { Zahl(n: z.arbeiten, farbe: Status.arbeitet) }
    }
}

public struct UebersichtAnsicht: View {
    @ObservedObject var p: Projekte
    @ObservedObject var u = UpdatePruefung.geteilt
    public init(_ p: Projekte) { self.p = p }

    public var body: some View {
        Group {
            if let offen = p.offen { ProjektAnsicht(p: p, pfad: offen) } else { KartenAnsicht(p: p) }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Farbe.flaeche)
        .foregroundColor(Farbe.text)
        // Projektübersicht ganz vorne: Version, GitHub und Update-Hinweis unten mittig.
        .overlay(alignment: .bottom) {
            if p.offen == nil {
                VersionZeile(u: u)
                    .padding(.horizontal, 14).padding(.vertical, 6)
                    .background(Farbe.flaeche.opacity(0.94))
                    .clipShape(Capsule())
                    .padding(.bottom, 10)
                    .onAppear { u.starten() }
            }
        }
    }
}

// Zahnrad links neben der Glühbirne: öffnet die Einstellungen.
struct ZahnradKnopf: View {
    let aktion: () -> Void
    var body: some View {
        Image(systemName: "gearshape")
            .font(.system(size: 14, weight: .regular))
            .foregroundColor(Farbe.leise)
            .frame(width: 32, height: 32)
            .flaeche()
            .contentShape(Rectangle())
            .onTapGesture(perform: aktion)
            .help("Einstellungen")
    }
}

struct PlusKnopf: View {
    var hilfe = "Ordner hinzufügen"
    let aktion: () -> Void
    var body: some View {
        // Akzent als zarte Tönung: sichtbar, aber nicht laut.
        Image(systemName: "plus")
            .font(.system(size: 14, weight: .medium))
            .foregroundColor(Farbe.akzent)
            .frame(width: 32, height: 32)
            .flaeche(Farbe.toenung(Farbe.akzent, 1.1), rand: Farbe.akzent.opacity(0.3))
            .contentShape(Rectangle())
            .onTapGesture(perform: aktion)
            .help(hilfe)
    }
}

// Pfeil zurück: gleiche Größe wie Logo und Plus.
struct PfeilKnopf: View {
    let aktion: () -> Void
    var body: some View {
        Image(systemName: "arrow.left")
            .font(.system(size: 13, weight: .medium))
            .foregroundColor(Farbe.leise)
            .frame(width: 32, height: 32)
            .flaeche()
            .contentShape(Rectangle())
            .onTapGesture(perform: aktion)
            .help("Zurück")
    }
}

// Kopf der Übersicht, überall gleich: links Logo oder Pfeil zurück, dann Plus und zwei Reiter. Rechts die Glühbirne.
// Oben: „Projekte“ und „Aktiv“. Im Projekt: der Projektname und „Aktiv“.
struct NavKopf: View {
    @ObservedObject var p: Projekte
    @ObservedObject var u = UpdatePruefung.geteilt

    var body: some View {
        HStack(spacing: 12) {
            if let pfad = p.offen {
                PfeilKnopf { _ = p.rausgehen() }
                PlusKnopf(hilfe: "Neue Session oder Gruppe") {
                    Menue.zeigen([
                        MenuePunkt("Neue Session", symbol: "plus.bubble") { p.entwurfBeginnen(pfad, gruppe: nil) },
                        MenuePunkt("Neue Gruppe", symbol: "folder.badge.plus") { p.gruppeAnlegen(pfad) },
                    ])
                }
                let l = p.aktive(in: pfad)
                reiter(Projekte.name(pfad), an: p.imProjekt == .alle, zahl: nil) { projektReiter(.alle) }
                    .help(pfad)
                reiter("Aktiv", an: p.imProjekt == .aktiv, zahl: l.count, signal: Zaehler(l).signal) { projektReiter(.aktiv) }
                reiter("Resume", an: p.imProjekt == .resume, zahl: nil) { projektReiter(.resume) }
            } else {
                LogoKachel()
                PlusKnopf { p.ordnerWaehlen?() }
                let l = p.aktive()
                reiter("Projekte", an: p.ansicht == .projekte, zahl: nil) { p.ansicht = .projekte }
                reiter("Aktiv", an: p.ansicht == .aktiv, zahl: l.count, signal: Zaehler(l).signal) {
                    p.ansicht = .aktiv
                    let folge = p.sichtbareFolge()
                    if !(p.markiert.map { m in folge.contains { $0.id == m } } ?? false) { p.markiert = folge.first?.id }
                }
                // Ganz vorne: Suche gleich neben „Aktiv“, etwas breiter. Version und GitHub stehen unten mittig im Fenster.
                SuchLeiste(breite: 380) { p.sucheOeffnen?() }.padding(.leading, 14)
            }
            if p.offen != nil {
                Spacer(minLength: 12)
                SuchLeiste { p.sucheOeffnen?() }
            }
            Spacer(minLength: 12)
            if p.offen == nil { ZahnradKnopf { p.einstellungenOeffnen?() } }
            Gluehbirne(p)
        }
        .padding(.horizontal, 24).padding(.top, 20).padding(.bottom, 16)
    }

    func projektReiter(_ r: Projekte.ProjektReiter) {
        p.imProjekt = r
        p.auswahl = []
        if r == .resume { p.verlaufLaden?() }
        let folge = p.sichtbareFolge()
        if !(p.markiert.map { m in folge.contains { $0.id == m } } ?? false) { p.markiert = folge.first?.id }
    }

    // Reiter: Tinte und feine Akzentlinie, wenn aktiv. Die Zahl zeigt wartende oder arbeitende Sessions.
    func reiter(_ t: String, an: Bool, zahl: Int?, signal: Color? = nil, _ aktion: @escaping () -> Void) -> some View {
        HStack(spacing: 8) {
            Text(t).font(Schrift.reiter).tracking(-0.2).foregroundColor(an ? Farbe.text : Farbe.dezent).lineLimit(1)
            if let zahl, zahl > 0 { Zahl(n: zahl, farbe: signal ?? Status.arbeitet) }
        }
        .padding(.horizontal, 2).frame(height: 38)
        .overlay(Capsule().fill(an ? Farbe.akzent : Color.clear).frame(height: 2), alignment: .bottom)
        .contentShape(Rectangle())
        .onTapGesture(perform: aktion)
    }
}

// Kontext der Session als kleiner Balken mit Prozent, Farben wie in der Kopfleiste der Session.
struct KontextBalken: View {
    let prozent: Int
    var body: some View {
        HStack(spacing: 8) {
            MessBalken(prozent: Double(prozent)).frame(width: 64)
            Text("\(prozent) %").font(Schrift.zahl).foregroundColor(Farbe.leise)
                .frame(width: 40, alignment: .trailing)
        }
        .help("Kontext")
    }
    var farbe: Color { prozent >= 90 ? Farbe.warn : prozent >= 70 ? Farbe.balkenGelb : Farbe.balkenBlau }
}

// MARK: - Glühbirne: aus = alles ruhig, leuchtet = eine Session arbeitet, blinkt orange = eine wartet, blinkt rot = eine fragt.
// Rosa = neue Version verfügbar. Wartet dabei eine Session, blinkt sie weiter: Messing und rosa im Wechsel.

public struct Gluehbirne: View {
    @ObservedObject var p: Projekte
    @ObservedObject var u: UpdatePruefung
    public init(_ p: Projekte, update: UpdatePruefung = .geteilt) {
        self.p = p
        u = update
    }

    public var body: some View {
        HStack(spacing: 8) {
            birne
            offenBereich
        }
    }

    // Eigene Fläche rechts neben der Glühbirne: Sessions, die weder arbeiten noch warten und nicht ausgeblendet sind. Bei 0 entfällt sie.
    @ViewBuilder var offenBereich: some View {
        let n = p.offeneSessions().count
        if n > 0 {
            HStack(spacing: 7) {
                Image(systemName: "pause.circle")
                    .font(.system(size: 14, weight: .regular))
                    .foregroundColor(Farbe.leise)
                Zahl(n: n, farbe: Status.ruhig)
            }
            .padding(.horizontal, 10).frame(height: 32)
            .flaeche()
            .contentShape(Rectangle())
            .onTapGesture { Meldungen.offeneZeigen(p) }
            .help("Offene Sessions: Claude ist fertig, die Session ist nicht ausgeblendet")
        }
    }

    var birne: some View {
        let z = Zaehler(p.sessions)
        let neu = u.hinweis
        return TimelineView(.periodic(from: .now, by: 0.55)) { zeit in
            let an = z.signal != nil ? Int(zeit.date.timeIntervalSinceReferenceDate / 0.55) % 2 == 0 : z.arbeiten > 0
            HStack(spacing: 7) {
                Image(systemName: an || neu ? "lightbulb.fill" : "lightbulb")
                    .font(.system(size: 14, weight: .regular))
                    .foregroundColor(an && (z.signal != nil || !neu) ? z.signal ?? Status.wartet : neu ? Status.update : Farbe.leise)
                    .shadow(color: neu ? Status.update.opacity(0.7) : .clear, radius: 5)
                    .frame(width: 14)
                Zahlen(z: z)
            }
            .padding(.horizontal, 10).frame(height: 32)
            .flaeche(neu ? Farbe.toenung(Status.update) : z.signal.map { Farbe.toenung($0, 0.6) } ?? Farbe.karte,
                     rand: neu ? Status.update.opacity(0.55) : z.signal?.opacity(0.55) ?? Farbe.linie)
        }
        .contentShape(Rectangle())
        .onTapGesture { Meldungen.zeigen(p) }
        .help("Aktive Sessions")
    }
}

// Liste unter der Glühbirne (offen = false) oder unter „offen“: Projekt, darin lose Sessions und Ordner, im Ordner seine Sessions.
// Projekt und Ordner sind Reiter: Klick klappt auf und zu. Klick auf eine Session öffnet sie.
// Unter der Glühbirne hängt bei einer neuen Version unten der rosa Streifen an. Er scrollt nicht mit und verdeckt keine Zeile.
struct MeldungsListe: View {
    @ObservedObject var p: Projekte
    let offen: Bool
    @ObservedObject var u: UpdatePruefung = .geteilt

    var body: some View {
        let streifen = !offen && u.hinweis
        VStack(spacing: 0) {
            liste
            if streifen {
                Rectangle().fill(Status.update.opacity(0.45)).frame(height: 1)
                UpdateStreifen(u: u)
            }
        }
        .background(Farbe.karteHoch)
        .overlay(RoundedRectangle(cornerRadius: 10).strokeBorder(streifen ? Status.update.opacity(0.45) : Farbe.linie))
        .clipShape(RoundedRectangle(cornerRadius: 10))
        .foregroundColor(Farbe.text)
    }

    var liste: some View {
        let zeilen = Meldungen.zeilen(p, offen: offen)
        return DauerScroll {
            VStack(alignment: .leading, spacing: Meldungen.abstand) {
                if zeilen.isEmpty {
                    Text(offen ? "Nichts offen" : "Alles ruhig").font(Schrift.zeile).foregroundColor(Farbe.dezent)
                        .frame(maxWidth: .infinity).padding(.vertical, 14)
                }
                ForEach(Array(zeilen.enumerated()), id: \.element.id) { i, z in
                    Group {
                        if let s = z.session {
                            MeldungsSession(p: p, s: s, einzug: Meldungen.einzug(z.ebene), status: !offen)
                        } else {
                            MeldungsReiter(p: p, z: z)
                        }
                    }
                    .padding(.top, i > 0 && z.ebene == 0 ? Meldungen.abstand : 0)
                }
            }
            .padding(8)
        }
    }
}

// Ordner in den Listen oben rechts: Sessions mit demselben Ordner im Namen. `ordner` nil = Sessions ohne Ordner.
public struct OrdnerBlock {
    public let ordner: String?
    public let sessions: [AgentSession]
}

// Eine sichtbare Zeile in den Popups oben rechts und im Reiter „Aktiv“. Reiter (Projekt, Ordner) ohne Session, Sessionzeile mit Session.
public struct PopupZeile: Identifiable {
    public let id: String            // Reiter: Schlüssel zum Auf- und Zuklappen, Session: ihre ID
    public let ebene: Int            // 0 Projekt, 1 Ordner oder Session ohne Ordner, 2 Session im Ordner. Ohne Projektzeile eine Ebene höher.
    public let titel: String         // nur der eigene Name: Projekt, Ordner oder Session
    public let session: AgentSession?
    public let zahl: Zaehler         // fragende, wartende und arbeitende Sessions unter dem Reiter
    public let auf: Bool             // Reiter aufgeklappt
}

extension Projekte {
    // Offene Sessions aller Projekte: nicht beendet, nicht ausgeblendet, weder arbeitend noch wartend (Claude ist fertig). Neueste zuerst.
    public func offeneSessions() -> [AgentSession] {
        sessions.filter { !$0.beendet && !$0.wartet && !$0.arbeitet && !ausgeblendet.contains($0.id) }
            .sorted { $0.startedAt > $1.startedAt }
    }

    // Ordner (nil = ohne Ordner) und nur der Sessionname, ohne Projekt. Alte Namen ohne Schema wie in `vollerName` umgerechnet.
    public func ordnerUndName(_ s: AgentSession) -> (ordner: String?, name: String) {
        if let t = teile(s) { return (t.gruppe, t.name) }
        if let t = SessionName.teile(normiert(s).voll, projekt: Projekte.name(s.projekt), gruppen: gruppenNamen(s.projekt)) { return (t.gruppe, t.name) }
        return (nil, titel(s))
    }

    // Sessions eines Projekts nach Ordner: erst die ohne Ordner, dann die Ordner in der Reihenfolge der Liste. Reihenfolge der Sessions bleibt.
    public func ordnerBloecke(_ liste: [AgentSession]) -> [OrdnerBlock] {
        var lose: [AgentSession] = []
        var ordner: [(name: String, sessions: [AgentSession])] = []
        for s in liste {
            guard let o = ordnerUndName(s).ordner else { lose.append(s); continue }
            if let i = ordner.firstIndex(where: { SessionName.gleich($0.name, o) }) { ordner[i].sessions.append(s) } else { ordner.append((o, [s])) }
        }
        return (lose.isEmpty ? [] : [OrdnerBlock(ordner: nil, sessions: lose)]) + ordner.map { OrdnerBlock(ordner: $0.name, sessions: $0.sessions) }
    }

    // Projekte der Liste in der Reihenfolge ihrer ersten Session, je Projekt seine Ordner.
    public func nachProjekten(_ liste: [AgentSession]) -> [(pfad: String, ordner: [OrdnerBlock])] {
        var pfade: [String] = []
        for s in liste where !pfade.contains(s.projekt) { pfade.append(s.projekt) }
        return pfade.map { pfad in (pfad, ordnerBloecke(liste.filter { $0.projekt == pfad })) }
    }

    // Reiter „Aktiv“ als Baum, gleiche Gruppierung wie die Glühbirne. Ohne pfad (ganz oben): Projekt in der Reihenfolge der Karten,
    // darunter lose Sessions und Ordner, im Ordner seine Sessions. Mit pfad (im Projekt): ohne Projektzeile, oben die losen Sessions,
    // dann die Ordner. Wartende zuerst. Eigener Klappzustand je Ansicht, getrennt von den Popups.
    public func aktivBaum(in pfad: String? = nil) -> [PopupZeile] {
        guard let pfad else {
            return Meldungen.baum(self, Meldungen.projekte(self, offen: false).filter { !$0.ordner.isEmpty }, ansicht: "aktiv", zu: aktivZu)
        }
        return Meldungen.baum(self, [(pfad, ordnerBloecke(aktive(in: pfad)))], ansicht: "projektaktiv", zu: aktivZu, mitProjekt: false)
    }

    // Reiter im Baum „Aktiv“ auf- oder zuklappen. Der Zustand bleibt, solange die App läuft. Standard: aufgeklappt.
    public func aktivKlappen(_ schluessel: String) {
        if aktivZu.contains(schluessel) { aktivZu.remove(schluessel) } else { aktivZu.insert(schluessel) }
    }
}

// Reiter in den Listen oben rechts: Projekt (Ebene 0) oder Ordner (Ebene 1, eingerückt). Pfeil, nur der eigene Name, rechts die Zahlen.
// Klick klappt auf und zu, das Popup behält seine Höhe.
struct MeldungsReiter: View {
    @ObservedObject var p: Projekte
    let z: PopupZeile

    var body: some View {
        let projekt = z.ebene == 0
        HStack(spacing: projekt ? 8 : 6) {
            Image(systemName: z.auf ? "chevron.down" : "chevron.right").font(.system(size: 9, weight: .medium))
                .foregroundColor(Farbe.dezent).frame(width: 12)
            if !projekt { Image(systemName: "folder").font(.system(size: 11)).foregroundColor(Farbe.dezent) }
            Text(z.titel).font(projekt ? Schrift.kopf : Schrift.kleinMittel).foregroundColor(projekt ? Farbe.text : Farbe.leise).lineLimit(1)
            Spacer(minLength: 6)
            Zahlen(z: z.zahl)
        }
        .padding(.leading, Meldungen.einzug(z.ebene)).padding(.trailing, 10).frame(height: Meldungen.hoehe(z))
        .background(projekt ? Farbe.hover : Color.clear)
        .clipShape(RoundedRectangle(cornerRadius: Radius.klein))
        .contentShape(Rectangle())
        .onTapGesture {
            Meldungen.klappen(p, z.id)
        }
    }
}

// Session in den Listen oben rechts: Statusbalken, nur der Sessionname, rechts der Status. Klick öffnet die Session.
struct MeldungsSession: View {
    @ObservedObject var p: Projekte
    let s: AgentSession
    let einzug: CGFloat
    var status = true

    var body: some View {
        HStack(spacing: 8) {
            Signal(farbe: Status.farbe(s), d: 6)
            Text(p.ordnerUndName(s).name).font(.system(size: 12.5)).foregroundColor(Farbe.text).lineLimit(1)
            Spacer(minLength: 6)
            if status {
                Text(Status.text(s)).font(.system(size: 11, weight: s.wartet ? .medium : .regular)).foregroundColor(s.wartet ? Status.farbe(s) : Farbe.dezent)
            }
        }
        .padding(.leading, einzug + 2).padding(.trailing, 10).frame(height: Meldungen.zeilenHoehe)
        .clipShape(RoundedRectangle(cornerRadius: Radius.klein))
        .contentShape(Rectangle())
        .onTapGesture {
            Auswahl.schliessen()
            p.sessionOeffnen?(s)
        }
    }
}

// Zähler wie an einem Instrument: Farbpunkt als Signal, Zahl in Tinte.
struct Zahl: View {
    let n: Int
    let farbe: Color
    var body: some View {
        HStack(spacing: 5) {
            Signal(farbe: farbe, d: 6)
            Text("\(n)").font(Schrift.zahl).foregroundColor(Farbe.text)
        }
        .fixedSize()
    }
}

public enum Meldungen {
    // Breit genug für den Sessionnamen unter Projekt und Ordner neben „wartet auf dich“.
    public static let breite: CGFloat = 400
    static let abstand: CGFloat = 4
    static let projektHoehe: CGFloat = 32
    static let zeilenHoehe: CGFloat = 28
    public static let streifenHoehe: CGFloat = UpdateStreifen.hoehe + 1   // rosa Streifen samt Trennlinie

    @MainActor public static func zeigen(_ p: Projekte) {
        Auswahl.panelZeigen(AnyView(MeldungsListe(p: p, offen: false)), breite: breite, hoehe: fensterHoehe(), nachLinks: true)
    }

    // Beide Popups reichen immer bis zur Unterkante des Fensters, aus dem sie kommen. Alles Weitere scrollt.
    static func fensterHoehe() -> CGFloat {
        let m = NSEvent.mouseLocation
        let f = NSApp.orderedWindows.first { !($0 is NSPanel) && $0.isVisible && $0.frame.contains(m) }
        return fensterHoehe(zeiger: m, fenster: f?.frame, schirm: Auswahl.bildschirm(m)?.visibleFrame)
    }

    // Oben beginnt das Popup 16 Punkt unter dem Zeiger (Auswahl.panelZeigen), unten bleiben 12 Punkt Rand zum Fenster.
    public static func fensterHoehe(zeiger: NSPoint, fenster: NSRect?, schirm: NSRect?) -> CGFloat {
        let unten = max(fenster?.minY ?? -.infinity, schirm?.minY ?? -.infinity)
        guard unten.isFinite else { return 480 }
        return max(160, zeiger.y - 16 - (unten + 12))
    }

    // Liste der offenen Sessions (Bereich rechts neben der Glühbirne).
    public static func offeneZeigen(_ p: Projekte) {
        Auswahl.panelZeigen(AnyView(MeldungsListe(p: p, offen: true)), breite: breite, hoehe: fensterHoehe(), nachLinks: true)
    }

    // Projekte eines Popups mit ihren Ordnern. Glühbirne: wartende und arbeitende Sessions, Projekte in der Reihenfolge der Übersicht.
    // Offen: fertige Sessions, Projekte nach neuester Session.
    public static func projekte(_ p: Projekte, offen: Bool) -> [(pfad: String, ordner: [OrdnerBlock])] {
        if offen { return p.nachProjekten(p.offeneSessions()) }
        return p.aktiveProjekte().map { pfad in (pfad, p.ordnerBloecke(p.alle(in: pfad).filter { $0.wartet || $0.arbeitet })) }
    }

    // Schlüssel eines Reiters: Popup, Projekt, Ordner ohne Groß/Klein. Jedes Popup hat seinen eigenen Klappzustand.
    public static func schluessel(offen: Bool, _ pfad: String, ordner: String? = nil) -> String {
        schluessel(offen ? "offen" : "birne", pfad, ordner: ordner)
    }

    // Wie oben, für jede Ansicht mit Baum: „birne“, „offen“, „aktiv“ (Reiter Aktiv oben), „projektaktiv“ (Reiter Aktiv im Projekt).
    static func schluessel(_ ansicht: String, _ pfad: String, ordner: String? = nil) -> String {
        [ansicht, pfad, ordner.map { $0.trimmingCharacters(in: .whitespaces).lowercased() }]
            .compactMap { $0 }.joined(separator: "\u{1F}")
    }

    // Reiter auf- oder zuklappen. Der Zustand bleibt, solange die App läuft. Standard: aufgeklappt.
    public static func klappen(_ p: Projekte, _ schluessel: String) {
        if p.popupZu.contains(schluessel) { p.popupZu.remove(schluessel) } else { p.popupZu.insert(schluessel) }
    }

    // Sichtbare Zeilen: Projekt, darunter seine Sessions ohne Ordner, dann je Ordner seine Sessions.
    // Ein zugeklappter Reiter blendet alles unter sich aus. Zahlen am Reiter zählen alle Sessions darunter, auch zugeklappte.
    public static func zeilen(_ p: Projekte, offen: Bool) -> [PopupZeile] {
        baum(p, projekte(p, offen: offen), ansicht: offen ? "offen" : "birne", zu: p.popupZu)
    }

    // Baum aus Projekten und ihren Ordnern, für die Popups und den Reiter „Aktiv“. `zu` sind die zugeklappten Reiter der Ansicht.
    // mitProjekt = false (Reiter „Aktiv“ im Projekt): ohne Projektzeile, alles eine Ebene höher.
    static func baum(_ p: Projekte, _ projekte: [(pfad: String, ordner: [OrdnerBlock])], ansicht: String, zu: Set<String>,
                     mitProjekt: Bool = true) -> [PopupZeile] {
        func reiter(_ id: String, _ ebene: Int, _ titel: String, _ liste: [AgentSession]) -> PopupZeile {
            PopupZeile(id: id, ebene: ebene, titel: titel, session: nil, zahl: Zaehler(liste), auf: !zu.contains(id))
        }
        func session(_ s: AgentSession, _ ebene: Int) -> PopupZeile {
            PopupZeile(id: s.id, ebene: ebene, titel: p.ordnerUndName(s).name, session: s, zahl: Zaehler([]), auf: false)
        }
        let tief = mitProjekt ? 1 : 0
        var z: [PopupZeile] = []
        for projekt in projekte {
            if mitProjekt {
                let kopf = reiter(schluessel(ansicht, projekt.pfad), 0, Projekte.name(projekt.pfad), projekt.ordner.flatMap(\.sessions))
                z.append(kopf)
                guard kopf.auf else { continue }
            }
            for o in projekt.ordner {
                guard let name = o.ordner else { z += o.sessions.map { session($0, tief) }; continue }
                let ordner = reiter(schluessel(ansicht, projekt.pfad, ordner: name), tief, name, o.sessions)
                z.append(ordner)
                if ordner.auf { z += o.sessions.map { session($0, tief + 1) } }
            }
        }
        return z
    }

    // Einrückung je Ebene: Ordner unter dem Projektnamen, Sessions im Ordner unter dem Ordnernamen.
    static func einzug(_ ebene: Int) -> CGFloat { 10 + CGFloat(ebene) * 20 }

    static func hoehe(_ z: PopupZeile) -> CGFloat { z.session == nil && z.ebene == 0 ? projektHoehe : zeilenHoehe }

    // Höhe aller sichtbaren Zeilen samt Abständen und Rand (Bilder, Tests). Das Popup selbst ist so hoch wie das Fenster.
    public static func hoehe(_ p: Projekte, offen: Bool) -> CGFloat {
        let z = zeilen(p, offen: offen)
        guard !z.isEmpty else { return 62 }   // „Alles ruhig“ oder „Nichts offen“
        var h: CGFloat = 18
        for (i, zeile) in z.enumerated() {
            h += hoehe(zeile) + (i > 0 ? abstand : 0) + (i > 0 && zeile.ebene == 0 ? abstand : 0)
        }
        return h
    }

    // Für die Bilder: die Liste ohne Panel (offen = Liste „offen“, sonst die Liste unter der Glühbirne).
    public static func vorschau(_ p: Projekte, offen: Bool, update: UpdatePruefung = .geteilt) -> AnyView {
        AnyView(MeldungsListe(p: p, offen: offen, u: update))
    }
}

// MARK: - Karten

struct KartenAnsicht: View {
    @ObservedObject var p: Projekte

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            NavKopf(p: p)

            if p.ansicht == .aktiv { AktivAnsicht(p: p) } else { karten }
        }
    }

    var karten: some View {
        VStack(spacing: 0) {
            ScrollViewReader { leser in
            ScrollView(.vertical) {
                LazyVGrid(columns: [GridItem(.adaptive(minimum: Projekte.kartenMin, maximum: Projekte.kartenMax), spacing: Projekte.kartenAbstand)], alignment: .leading, spacing: 16) {
                    ForEach(p.reihenfolge, id: \.self) { pfad in
                        ProjektKarte(p: p, pfad: pfad)
                            .id(pfad)
                            .onDrag {
                                p.zieht = pfad
                                return NSItemProvider(object: pfad as NSString)
                            }
                            .onDrop(of: [UTType.text], delegate: KartenAblage(ziel: pfad, p: p))
                    }
                }
                // Spalten für Pfeil hoch und runter: aus der Breite, die das Raster bekommt.
                .background(GeometryReader { g in
                    Color.clear
                        .onAppear { p.kartenSpalten = Projekte.spalten(breite: g.size.width) }
                        .onChange(of: g.size.width) { b in p.kartenSpalten = Projekte.spalten(breite: b) }
                })
                .padding(.horizontal, 24).padding(.bottom, 24)
            }
            .onAppear { if let m = p.markiertProjekt { leser.scrollTo(m) } }
            .onChange(of: p.markiertProjekt) { m in if let m { withAnimation(.easeInOut(duration: 0.15)) { leser.scrollTo(m) } } }
            }
        }
    }
}

// Reiter „Aktiv“: nur Sessions, die warten oder arbeiten, über alle Projekte. Projekt und Ordner als aufklappbare Reiter.
struct AktivAnsicht: View {
    @ObservedObject var p: Projekte

    var body: some View {
        ScrollViewReader { leser in
            ScrollView(.vertical) {
                AktivBaum(p: p, pfad: nil)
                    .padding(.horizontal, 24).padding(.bottom, 24)
            }
            .onAppear { if let m = p.markiert { leser.scrollTo(m) } }
            .onChange(of: p.markiert) { m in if let m { withAnimation(.easeInOut(duration: 0.15)) { leser.scrollTo(m) } } }
        }
    }
}

// Baum im Reiter „Aktiv“, oben (pfad nil) und im Projekt. Projekt und Ordner sind Reiter wie in den Popups oben rechts, darunter
// die vollen Sessionzeilen der Projektansicht, eingerückt, nur mit dem Sessionnamen.
struct AktivBaum: View {
    @ObservedObject var p: Projekte
    let pfad: String?

    var body: some View {
        let zeilen = p.aktivBaum(in: pfad)
        VStack(spacing: 5) {
            if zeilen.isEmpty {
                Text("Keine Session wartet oder arbeitet")
                    .font(Schrift.zeile).foregroundColor(Farbe.dezent)
                    .frame(maxWidth: .infinity).frame(height: 80)
            }
            ForEach(Array(zeilen.enumerated()), id: \.element.id) { i, z in
                Group {
                    if let s = z.session {
                        SessionZeile(p: p, s: s, pfad: s.projekt, pin: pfad.map { p.istGepinnt(s.id, pfad: $0) } ?? false, nurName: z.titel)
                    } else {
                        AktivReiter(p: p, z: z, projekt: pfad == nil && z.ebene == 0)
                    }
                }
                .padding(.leading, CGFloat(z.ebene) * 26)
                .padding(.top, i > 0 && pfad == nil && z.ebene == 0 ? 8 : 0)
                .id(z.id)
            }
        }
    }
}

// Reiter im Baum „Aktiv“: Projekt oder Ordner, Optik wie in den Popups oben rechts. Pfeil, nur der eigene Name, rechts die Zahlen
// wartend und arbeitend, auch zugeklappt. Klick klappt auf und zu.
struct AktivReiter: View {
    @ObservedObject var p: Projekte
    let z: PopupZeile
    let projekt: Bool

    var body: some View {
        HStack(spacing: projekt ? 8 : 6) {
            Image(systemName: z.auf ? "chevron.down" : "chevron.right").font(.system(size: 10, weight: .medium))
                .foregroundColor(Farbe.dezent).frame(width: 14)
            Image(systemName: "folder").font(.system(size: 13))
                .foregroundColor(z.zahl.signal ?? Farbe.leise)
            Text(z.titel).font(projekt ? Schrift.kopf : Schrift.zeile).foregroundColor(projekt ? Farbe.text : Farbe.leise).lineLimit(1)
            Spacer(minLength: 8)
            HStack(spacing: 10) {
                Zahlen(z: z.zahl)
            }
        }
        // Projekt als Band wie der Gruppenkopf der Projektansicht, Ordner leiser ohne Fläche.
        .padding(.horizontal, 10).frame(height: projekt ? 36 : 32)
        .background(projekt ? Farbe.flaecheTief : Color.clear)
        .clipShape(RoundedRectangle(cornerRadius: Radius.mittel))
        .contentShape(Rectangle())
        .onTapGesture { p.aktivKlappen(z.id) }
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
        p.zugFertig()
        return true
    }
}

struct ProjektKarte: View {
    @ObservedObject var p: Projekte
    let pfad: String

    var body: some View {
        let liste = p.alle(in: pfad)
        let z = Zaehler(liste)
        let oben = p.hover == pfad
        let mark = p.markiertProjekt == pfad

        // Kein Button: ein Button schluckt das Ziehen. Tippen öffnet, Ziehen ordnet um.
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .top, spacing: 6) {
                Image(systemName: "folder")
                    .font(.system(size: 15, weight: .regular))
                    .foregroundColor(z.signal ?? Farbe.dezent)
                Spacer()
                // Zähler nur, wenn es sie gibt: rot = fragen, Messing = warten, grün = arbeiten. Grau = alle Sessions.
                HStack(spacing: 10) {
                    Zahlen(z: z)
                    Text("\(liste.count)")
                        .font(Schrift.zahl)
                        .foregroundColor(Farbe.dezent)
                        .padding(.horizontal, 7).frame(height: 18)
                        .background(Farbe.flaecheTief)
                        .clipShape(Capsule())
                }
            }
            .padding(.bottom, 4)
            Text(Projekte.name(pfad))
                .font(Schrift.titel)
                .lineLimit(2)
                .multilineTextAlignment(.leading)
                .frame(maxWidth: .infinity, alignment: .leading)
            // Der Pfad erscheint erst unter dem Mauszeiger. Die Zeile ist immer reserviert, nichts springt.
            Text(Projekte.kurzPfad(pfad))
                .font(.system(size: 11, design: .monospaced))
                .foregroundColor(Farbe.dezent)
                .lineLimit(1).truncationMode(.head)
                .frame(maxWidth: .infinity, alignment: .leading)
                .opacity(oben ? 1 : 0)
            Spacer(minLength: 0)
            Rectangle().fill(Farbe.linie).frame(height: 1).padding(.horizontal, -16)
            HStack(spacing: 14) {
                if z.fragen > 0 { marke("\(z.fragen) fragen", Status.fragt, voll: true) }
                if z.warten > 0 { marke("\(z.warten) warten", Status.wartet, voll: true) }
                if z.arbeiten > 0 { marke("\(z.arbeiten) arbeiten", Status.arbeitet, voll: false) }
                if z.signal == nil && z.arbeiten == 0 { marke(liste.isEmpty ? "leer" : "ruhig", Status.ruhig, voll: false) }
                Spacer(minLength: 0)
            }
            .padding(.top, 2)
        }
        .padding(16)
        .frame(maxWidth: .infinity, minHeight: 150, alignment: .topLeading)
        .background(Farbe.karte)
        .overlay(
            RoundedRectangle(cornerRadius: Radius.gross)
                .strokeBorder(mark ? Farbe.akzent : (z.signal?.opacity(0.6) ?? (oben ? Farbe.linieStark : Farbe.linie)), lineWidth: mark ? 1.5 : 1)
        )
        .clipShape(RoundedRectangle(cornerRadius: Radius.gross))
        .shadow(color: oben ? Farbe.schattenHover : Farbe.schattenKarte, radius: oben ? 16 : 10, y: oben ? 6 : 3)
        .contentShape(Rectangle())
        .onTapGesture { p.markiertProjekt = pfad; p.offen = pfad }
        .onHover { drin in p.hover = drin ? pfad : (p.hover == pfad ? nil : p.hover) }
        .help(pfad)
        .rechtsKlick {
            var punkte = [MenuePunkt("Im Finder zeigen", symbol: "folder") { NSWorkspace.shared.open(URL(fileURLWithPath: pfad)) }]
            if liste.isEmpty { punkte.append(MenuePunkt("Karte entfernen", symbol: "trash", gefahr: true) { p.entfernen(pfad) }) }
            Menue.zeigen(punkte)
        }
        .opacity(p.zieht == pfad ? 0.45 : 1)
    }

    // Zustand als Punkt und Text. „voll“ (wartet) zeigt den Text in der Signalfarbe.
    func marke(_ t: String, _ f: Color, voll: Bool) -> some View {
        HStack(spacing: 6) {
            Signal(farbe: f, d: 6)
            Text(t).font(.system(size: 12, weight: voll ? .medium : .regular)).foregroundColor(voll ? f : Farbe.leise)
        }
    }
}

// MARK: - Projekt mit Sessions

struct ProjektAnsicht: View {
    @ObservedObject var p: Projekte
    let pfad: String
    @ObservedObject var einst = AppEinstellungen.shared   // Ordnen nach den Einstellungen: bei Änderung neu zeichnen

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            NavKopf(p: p)

            ScrollViewReader { leser in
            ScrollView(.vertical) {
                VStack(spacing: 5) {
                    SpaltenKopf()
                    switch p.imProjekt {
                    case .aktiv: nurAktiv
                    case .resume: LazyVStack(spacing: 5) { resume }
                    case .alle: alleSessions
                    }
                }
                .padding(.horizontal, 24).padding(.bottom, 24)
            }
            .onAppear { if let m = p.markiert { leser.scrollTo(m) } }
            .onChange(of: p.markiert) { m in if let m { withAnimation(.easeInOut(duration: 0.15)) { leser.scrollTo(m) } } }
            }
        }
    }

    // Reiter „Aktiv“ im Projekt: nur wartende und arbeitende Sessions, wartende zuerst. Oben die ohne Ordner, dann je Ordner ein Reiter.
    var nurAktiv: some View { AktivBaum(p: p, pfad: pfad) }

    // Reiter „Resume“: beendete Sessions. Klick setzt die Session fort.
    @ViewBuilder var resume: some View {
        let l = p.fortsetzbar(in: pfad)
        if l.isEmpty {
            Text("Keine Session")
                .font(Schrift.zeile).foregroundColor(Farbe.dezent)
                .frame(maxWidth: .infinity).frame(height: 80)
        }
        ForEach(l) { s in SessionZeile(p: p, s: s, pfad: pfad, pin: p.istGepinnt(s.id, pfad: pfad), gruppeZeigen: true).id(s.id) }
    }

    @ViewBuilder var alleSessions: some View {
                    if p.entwurfPfad == pfad, p.entwurfGruppe == nil { EntwurfZeile(p: p) }
                    ForEach(p.gepinnt(in: pfad)) { s in zeile(s, gruppe: nil, pin: true) }
                    let anzeige = p.gruppenAnzeige(in: pfad)
                    ForEach(anzeige.vorn) { g in gruppeZeilen(g) }
                    ForEach(p.loseAnzeige(in: pfad)) { s in zeile(s, gruppe: nil, pin: false) }
                    // Leere Ordner (Einstellung „Leere Ordner unten“): unter den losen Sessions, vor dem Bereich „Beendet“.
                    ForEach(anzeige.unten) { g in gruppeZeilen(g) }
                    let ende = p.beendete(in: pfad)
                    if !ende.isEmpty {
                        let auf = p.beendetOffen.contains(pfad)
                        HStack(spacing: 8) {
                            Image(systemName: auf ? "chevron.down" : "chevron.right").font(.system(size: 10, weight: .medium))
                                .foregroundColor(Farbe.dezent).frame(width: 14)
                            Etikett("Beendet · letzte 7 Tage", farbe: Farbe.leise)
                            Spacer()
                            Text("\(ende.count)").font(Schrift.zahl).foregroundColor(Farbe.dezent)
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

    // Kopf eines Ordners mit seinen Sessions (oder der Fläche zum Hineinziehen, wenn er leer ist).
    @ViewBuilder func gruppeZeilen(_ g: Gruppe) -> some View {
        let drin = p.inGruppe(g, pfad: pfad)
        GruppenKopf(p: p, pfad: pfad, g: g, liste: drin)
            .onDrag {
                p.zugBeginnen(Projekte.gruppenZug + g.id)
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

    func zeile(_ s: AgentSession, gruppe: String?, pin: Bool) -> some View {
        SessionZeile(p: p, s: s, pfad: pfad, pin: pin)
            .id(s.id)
            .onDrag {
                p.zugBeginnen(s.id)
                return NSItemProvider(object: s.id as NSString)
            }
            .onDrop(of: [UTType.text], delegate: SessionAblage(ziel: s.id, gruppe: gruppe, pin: pin, pfad: pfad, p: p))
    }
}

struct GruppenKopf: View {
    @ObservedObject var p: Projekte
    let pfad: String
    let g: Gruppe
    let liste: [AgentSession]

    var body: some View {
        let z = Zaehler(liste)
        let ziel = p.ablage == g.id
        HStack(spacing: 8) {
            Image(systemName: g.zu ? "chevron.right" : "chevron.down").font(.system(size: 10, weight: .medium))
                .foregroundColor(Farbe.dezent).frame(width: 14)
            Image(systemName: ziel ? "folder.badge.plus" : "folder").font(.system(size: 13))
                .foregroundColor(ziel ? Farbe.akzent : (z.signal ?? Farbe.leise))
            // Ganz links nur grün = arbeiten, orange = warten und rot = fragen (je nur wenn > 0). Die Gesamtzahl steht rechts.
            if z.arbeiten > 0 { Zahl(n: z.arbeiten, farbe: Status.arbeitet) }
            if z.warten > 0 { Zahl(n: z.warten, farbe: Status.wartet) }
            if z.fragen > 0 { Zahl(n: z.fragen, farbe: Status.fragt) }
            if p.benennt == g.id {
                FokusFeld(text: g.name, platzhalter: "Name der Gruppe", allesMarkieren: true,
                          aendern: { neu in p.gruppeAendern(g.id, pfad: pfad) { $0.name = neu } },
                          fertig: { p.benennt = nil }, abbrechen: { p.benennt = nil })
                    .frame(height: 22)
            } else {
                Text(g.name.isEmpty ? "Gruppe" : g.name).font(Schrift.kopf).lineLimit(1)
            }
            if g.angepinnt { Image(systemName: "pin").font(.system(size: 10)).foregroundColor(Farbe.dezent) }
            Spacer(minLength: 8)
            // Ganz rechts: Anzahl der Sessions im Ordner, einfache graue Zahl ohne Pille.
            Text("\(liste.count)")
                .font(Schrift.zahl)
                .foregroundColor(Farbe.dezent).lineLimit(1)
                .help("Sessions im Ordner")
        }
        .padding(.horizontal, 10).frame(height: 34)
        .background(ziel ? Farbe.toenung(Farbe.akzent) : Farbe.flaecheTief)
        .overlay(RoundedRectangle(cornerRadius: Radius.mittel).strokeBorder(ziel ? Farbe.akzent : Color.clear, lineWidth: 1.5))
        .clipShape(RoundedRectangle(cornerRadius: Radius.mittel))
        .contentShape(Rectangle())
        .onTapGesture { if p.benennt != g.id { p.gruppeAendern(g.id, pfad: pfad) { $0.zu.toggle() } } }
        .opacity(p.zieht == Projekte.gruppenZug + g.id ? 0.45 : 1)
        .rechtsKlick {
            Menue.zeigen([
                MenuePunkt("Neue Session in dieser Gruppe", symbol: "plus") { p.entwurfBeginnen(pfad, gruppe: g.id) },
                MenuePunkt("Umbenennen", symbol: "pencil") { p.benennt = g.id },
                MenuePunkt(g.angepinnt ? "Ordner lösen" : "Ordner anpinnen", symbol: g.angepinnt ? "pin.slash" : "pin") {
                    p.gruppeAendern(g.id, pfad: pfad) { $0.angepinnt.toggle() }
                },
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
            Image(systemName: "arrow.down.to.line").font(.system(size: 11, weight: .medium))
            Text(text).font(Schrift.kleinMittel)
            Spacer()
        }
        .foregroundColor(aktiv ? Farbe.akzent : Farbe.dezent)
        .padding(.horizontal, 12).frame(height: 34)
        .background(aktiv ? Farbe.toenung(Farbe.akzent) : Color.clear)
        .overlay(RoundedRectangle(cornerRadius: Radius.mittel).strokeBorder(aktiv ? Farbe.akzent : Farbe.linieStark, style: StrokeStyle(lineWidth: aktiv ? 1.5 : 1, dash: [4, 4])))
        .clipShape(RoundedRectangle(cornerRadius: Radius.mittel))
        .contentShape(Rectangle())
    }
}

// Feste Spaltenbreiten der Session-Zeile: in jeder Zeile gleich, damit die senkrechten Linien untereinander fluchten.
enum SessionSpalten {
    static let start: CGFloat = 96
    static let kontext: CGFloat = 150
    static let aktiv: CGFloat = 80
    static let status: CGFloat = 124
    static let pfeil: CGFloat = 24
}

struct SpaltenTrenner: View {
    var hoehe: CGFloat = 22
    var body: some View { Rectangle().fill(Farbe.linie).frame(width: 1, height: hoehe) }
}

// Spaltennamen über der Session-Liste, gleiche Breiten wie in SessionZeile.
struct SpaltenKopf: View {
    func titel(_ t: String, _ b: CGFloat, _ a: Alignment = .leading) -> some View {
        Etikett(t)
            .padding(.horizontal, 8).frame(width: b, alignment: a)
    }
    var body: some View {
        HStack(spacing: 0) {
            Spacer(minLength: 0)
            SpaltenTrenner(hoehe: 12)
            titel("Start", SessionSpalten.start)
            SpaltenTrenner(hoehe: 12)
            titel("Kontext", SessionSpalten.kontext)
            SpaltenTrenner(hoehe: 12)
            titel("Aktiv", SessionSpalten.aktiv, .trailing)
            SpaltenTrenner(hoehe: 12)
            titel("Status", SessionSpalten.status)
            Color.clear.frame(width: SessionSpalten.pfeil, height: 1)
        }
        .padding(.horizontal, 10).frame(height: 20)
    }
}

struct SessionZeile: View {
    // Alter Name ohne Schema: Gruppe vor dem Namen. Die Gruppe entfällt, wenn der Name schon mit ihr beginnt.
    var vorne: String? {
        let titel = p.titel(s).lowercased()
        return gruppeZeigen ? p.gruppenName(s.id, pfad: s.projekt).flatMap { titel.hasPrefix($0.lowercased()) ? nil : $0 } : nil
    }

    // Baum im Reiter „Aktiv“ (oben und im Projekt): nur der Sessionname, Projekt und Ordner stehen in den Reitern darüber.
    // Resume: „Ordner - Name“, ohne Projekt, weil der Reiter schon das Projekt nennt. Ohne Ordner steht nur der Name.
    // In der Projektliste selbst: nur der Name.
    var angezeigt: (vorne: String?, name: String) {
        if let nurName { return (nil, nurName) }
        let t = p.teile(s)
        if t == nil, !gruppeZeigen { return (vorne, p.titel(s)) }
        let voll = t != nil ? p.titel(s) : p.normiert(s).voll
        guard gruppeZeigen else { return (nil, t?.name ?? voll) }
        guard let g = SessionName.nachProjekt(voll, projekt: Projekte.name(s.projekt)) else { return (nil, voll) }
        if g.rest.hasPrefix(SessionName.platzhalter + SessionName.trenner) {
            return (nil, String(g.rest.dropFirst(SessionName.platzhalter.count + SessionName.trenner.count)))
        }
        return (nil, g.rest)
    }

    @ObservedObject var p: Projekte
    let s: AgentSession
    let pfad: String
    let pin: Bool
    var gruppeZeigen = false   // Resume: Gruppenname vor dem Namen
    var nurName: String? = nil // Baum im Reiter „Aktiv“: nur dieser Name (`ordnerUndName`)

    var body: some View {
        let oben = p.hover == s.id
        let mark = p.markiert == s.id
        let gewaehlt = p.auswahl.contains(s.id)
        HStack(spacing: 0) {
          HStack(spacing: 10) {
            RoundedRectangle(cornerRadius: 1.5).fill(Status.farbe(s)).frame(width: 3, height: 18)
            if gewaehlt { Image(systemName: "checkmark.circle.fill").font(.system(size: 14)).foregroundColor(Farbe.akzent) }
            if p.ungelesen(s) { Signal(farbe: Farbe.akzent, d: 7).help("Neue Antwort") }
            if pin { Image(systemName: "pin").font(.system(size: 10)).foregroundColor(Farbe.dezent) }
            if p.umbenennt == s.id {
                FokusFeld(text: p.umbenennText, platzhalter: "Name der Session", allesMarkieren: true,
                          aendern: { p.umbenennText = $0 }, fertig: { p.umbenennenFertig(s) }, abbrechen: { p.umbenennt = nil })
                    .padding(.horizontal, 6).frame(height: 24)
                    .flaeche(Farbe.einlage, rand: Farbe.akzent, radius: Radius.klein)
                    .frame(maxWidth: 420)
            } else {
                (Text(angezeigt.vorne.map { $0 + " - " } ?? "").foregroundColor(Farbe.dezent) + Text(angezeigt.name).foregroundColor(Farbe.text))
                    .font(Schrift.zeile).lineLimit(1)
            }
            Spacer(minLength: 8)
            if p.ausgeblendet.contains(s.id) {
                Text("ausgeblendet")
                    .font(.system(size: 10.5, weight: .medium)).foregroundColor(Farbe.dezent)
                    .padding(.horizontal, 7).padding(.vertical, 2)
                    .overlay(Capsule().strokeBorder(Farbe.linieStark))
                    .fixedSize()
            }
            if p.entwuerfe[s.id] != nil {
                Text("Entwurf")
                    .font(.system(size: 10.5, weight: .medium)).foregroundColor(Status.wartet)
                    .padding(.horizontal, 7).padding(.vertical, 2)
                    .background(Farbe.toenung(Status.wartet, 1.2)).clipShape(Capsule())
                    .fixedSize()
                    .help(p.entwuerfe[s.id] ?? "")
            }
          }
          .padding(.trailing, 10)
          .frame(maxWidth: .infinity, alignment: .leading)
          // Feste Spalten, rechts verankert: Start | Kontext | Aktiv | Status | Pfeil
          SpaltenTrenner()
          Text(Zeit.wann(s.startedAt)).font(.system(size: 11.5).monospacedDigit()).foregroundColor(Farbe.leise)
              .lineLimit(1).minimumScaleFactor(0.8)
              .padding(.horizontal, 8).frame(width: SessionSpalten.start, alignment: .leading)
          SpaltenTrenner()
          Group {
              if let k = p.kontext[s.id] { KontextBalken(prozent: k) }
          }
          .padding(.horizontal, 8).frame(width: SessionSpalten.kontext, alignment: .leading)
          SpaltenTrenner()
          Text(Zeit.kurz(sekunden: p.aktivSekunden[s.id] ?? 0)).font(Schrift.zahl).foregroundColor(Farbe.leise)
              .lineLimit(1).minimumScaleFactor(0.8)
              .help("Aktivzeit in dieser Session")
              .padding(.horizontal, 8).frame(width: SessionSpalten.aktiv, alignment: .trailing)
          SpaltenTrenner()
          // Zustand als Punkt und Text, keine gefüllte Pille.
          HStack(spacing: 6) {
              Signal(farbe: Status.farbe(s), d: 6)
              Text(Status.text(s))
                  .font(.system(size: 12, weight: s.wartet ? .medium : .regular))
                  .foregroundColor(s.wartet ? Status.farbe(s) : s.arbeitet ? Farbe.text : Farbe.leise)
                  .lineLimit(1)
          }
              .padding(.horizontal, 8).frame(width: SessionSpalten.status, alignment: .leading)
          Image(systemName: "chevron.right").font(.system(size: 10, weight: .medium)).foregroundColor(Farbe.dezent)
              .frame(width: SessionSpalten.pfeil, alignment: .trailing)
        }
        .padding(.horizontal, 12).frame(height: 40)
        .background(gewaehlt ? Farbe.toenung(Farbe.akzent) : (oben ? Farbe.hover : Farbe.karte))
        .overlay(
            // Auswahl: feine Akzentkontur statt Füllung. Wartet: Kontur im Messington, fragt: rot.
            RoundedRectangle(cornerRadius: Radius.mittel)
                .strokeBorder(mark || gewaehlt ? Farbe.akzent : s.wartet ? Status.farbe(s).opacity(0.6) : (oben ? Farbe.linieStark : Farbe.linie),
                              lineWidth: mark ? 1.5 : 1)
        )
        .clipShape(RoundedRectangle(cornerRadius: Radius.mittel))
        .contentShape(Rectangle())
        .onTapGesture {
            guard p.umbenennt != s.id else { return }
            // Cmd+Klick wählt eine Session dazu, Shift+Klick einen Bereich. Einfacher Klick öffnet.
            let f = NSEvent.modifierFlags
            if f.contains(.command) || f.contains(.shift) { return p.auswaehlen(s.id, bereich: f.contains(.shift)) }
            p.auswahl = []
            if p.ausgeblendet.contains(s.id) { p.einblenden(s.id) }
            p.sessionOeffnen?(s)
        }
        .onHover { drin in p.hover = drin ? s.id : (p.hover == s.id ? nil : p.hover) }
        .opacity(p.zieht == s.id ? 0.45 : (s.beendet ? 0.7 : 1))
        .help(s.id)
        .rechtsKlick {
            // Rechtsklick auf eine gewählte Session: das Menü gilt für alle gewählten.
            if p.auswahl.count > 1, p.auswahl.contains(s.id) { return Menue.zeigen(p.menueAuswahl()) }
            p.auswahl = []
            Menue.zeigen(p.menue(fuer: s, pfad: pfad))
        }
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
        withAnimation(.easeInOut(duration: 0.15)) { p.legen(z, inGruppe: gruppe, vor: ziel, pfad: pfad, umbenennen: false) }
    }
    func dropUpdated(info: DropInfo) -> DropProposal? { DropProposal(operation: .move) }
    func performDrop(info: DropInfo) -> Bool {
        p.zugFertig()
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
            withAnimation(.easeInOut(duration: 0.15)) { p.legen(z, inGruppe: gruppe, pfad: pfad, umbenennen: false) }
        }
        p.zugFertig()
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
        if let z = p.zieht, !z.hasPrefix(Projekte.gruppenZug) { withAnimation(.easeInOut(duration: 0.15)) { p.legen(z, inGruppe: nil, ansEnde: true, pfad: pfad, umbenennen: false) } }
        p.zugFertig()
        return true
    }
}

// Platzhalter für eine neue Session: erst den Namen tippen, Enter oder „Starten“ startet sie und öffnet sie.
struct EntwurfZeile: View {
    @ObservedObject var p: Projekte

    var body: some View {
        HStack(spacing: 10) {
            RoundedRectangle(cornerRadius: 1.5).fill(Status.ruhig).frame(width: 3, height: 18)
            FokusFeld(text: p.entwurfText, platzhalter: "Name der Session",
                      aendern: { p.entwurfText = $0 }, fertig: { p.entwurfFertig() }, abbrechen: { p.entwurfAbbrechen() },
                      verloren: { p.entwurfFokusVerloren() })
                .padding(.horizontal, 6).frame(height: 26)
                .flaeche(Farbe.einlage, rand: p.entwurfFehler ? Farbe.warn : Farbe.akzent, radius: Radius.klein)
                .frame(maxWidth: 420)
            Spacer(minLength: 8)
            // Primärknopf: die eine volle Akzentfläche.
            HStack(spacing: 6) {
                Image(systemName: "play.fill").font(.system(size: 9, weight: .medium))
                Text("Starten").font(Schrift.kleinMittel)
            }
            .foregroundColor(Farbe.akzentText)
            .padding(.horizontal, 12).frame(height: 26)
            .background(Farbe.akzent)
            .clipShape(RoundedRectangle(cornerRadius: Radius.klein))
            .contentShape(Rectangle())
            .onHover { p.entwurfAufKnopf = $0 }
            .onTapGesture { p.entwurfFertig() }
            Image(systemName: "xmark").font(.system(size: 11, weight: .medium)).foregroundColor(Farbe.dezent)
                .frame(width: 24, height: 24).contentShape(Rectangle())
                .onTapGesture { p.entwurfAbbrechen() }
        }
        .padding(.horizontal, 12).padding(.vertical, 7)
        .background(Farbe.karte)
        .overlay(RoundedRectangle(cornerRadius: Radius.mittel).strokeBorder(p.entwurfFehler ? Farbe.warn : Farbe.akzent.opacity(0.7), style: StrokeStyle(lineWidth: 1, dash: [4, 4])))
        .clipShape(RoundedRectangle(cornerRadius: Radius.mittel))
        .onDisappear { p.entwurfAufKnopf = false }
    }
}
