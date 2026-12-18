import AppKit
import Foundation

// Modell der Chat-Ansicht: eine Claude-Session als Prozess mit stream-json (ChatProtokoll).
// Hält den Eintragsbaum, die offene Berechtigungsfrage, eine eigene Eingabe und eigene Kopfwerte.
// Plan: docs/chat-ansicht/plan.md, Abschnitt 1 und P2.

// Kopfwerte des Chats. Das Fenster überträgt sie nur für den aktuellen Chat in seine Sitzung (F2).
public struct ChatKopf: Equatable {
    public var kontext = -1            // Prozent, -1 = unbekannt (bis zum ersten result)
    public var fuenfStunden: Int?      // Prozent aus rate_limit_event
    public var sieben: Int?
    public var modell = ""             // aus init, z. B. claude-haiku-5-5
    public var modus = ""              // init.permissionMode
    public var name = ""               // Titel der Session
}

@MainActor
public final class ChatModell: ObservableObject {
    public struct Eintrag: Identifiable, Equatable {
        public enum Art: Equatable { case nutzer, claude, tool, hinweis, hook }
        public let id: Int
        public let art: Art
        public var text = ""               // nutzer, claude (Markdown), hinweis, hook (Name)
        public var detail = ""             // hook: Ausgabe
        public var wartet = false          // nutzer: steht in der Warteschlange (E3)
        public var uuid: String?           // nutzer: uuid der Nachricht, Ziel für Zurückspulen
        public var zwischen = false        // claude: Text vor einem Werkzeugaufruf, im Chat eingeklappt
        public var befehl: BefehlEintrag?  // tool: Titel und Ergebnis wie in BefehlZeile
        public var toolId: String?         // tool: tool_use id, Ziel für parent_tool_use_id
        public var kinder: [Eintrag] = []  // tool (Agent/Task): Zeilen des Subagenten
        public var agentTyp: String?       // aus system/task_*
        public var agentStatus: String?
    }

    @Published public private(set) var eintraege: [Eintrag] = []
    @Published public private(set) var kopf = ChatKopf()
    @Published public private(set) var sessionId = ""
    @Published public private(set) var arbeitet = false   // Turn läuft: Senden geht in die Warteschlange
    @Published public private(set) var beendet = false    // Prozess weg: Eingabe gesperrt
    @Published public private(set) var abgestuerzt = false // unerwartetes Ende: Knopf „Neu starten“
    public let dialog = DialogZustand()
    public let eingabe = EingabeZustand()
    public let ordner: String
    // Jedes Prozessende: Exit-Code und „erwartet“ (true nach schliessen()).
    public var ende: ((Int32, Bool) -> Void)?

    private var protokoll: ChatProtokoll
    private let zusatz: [String]
    private let fenster: String?
    private var prozess = false          // Prozess läuft
    private var erwartet = false         // schliessen() gerufen
    private var naechste = 0
    private var warteschlange: [(id: Int, text: String, bilder: [ChatBild])] = []
    private var fragen: [ChatFrage] = []
    private var entscheidungen: [ChatEntscheidung] = []   // je Option der gezeigten Frage
    private var letzterText: (id: Int, parent: String?)?   // folgende Textblöcke hängen sich an
    private var unterbrochen = false

    public static let ablehnung = "Nutzer lehnt ab"
    static let bildGrenze = 5 * 1024 * 1024 * 3 / 4   // base64 höchstens ca. 5 MB (R12)

    // starten: false = ohne Prozess, Zeilen kommen über einspielen (Tests).
    // start: Flags nur für den ersten Start (Sterne für eine neue Session). Der Neustart nach einem Absturz setzt fort und nimmt nur zusatz.
    public init(ordner: String, resume: String? = nil, name: String = "", starten: Bool = true, start: [String] = [],
                zusatz: [String] = [], fenster: String? = nil, mitschnitt: String? = nil) {
        self.ordner = ordner
        self.zusatz = zusatz
        self.fenster = fenster
        protokoll = ChatProtokoll(ordner: ordner, resume: resume, zusatz: start + zusatz, fenster: fenster, mitschnitt: mitschnitt)
        kopf.name = name
        if let resume {
            sessionId = resume
            verlaufLaden("\(Mitschrift.projekteBasis)/\(Verlauf.ordnerName(ordner))/\(resume).jsonl")
        }
        eingabe.ordner = ordner
        eingabe.senden = { [weak self] t in self?.vonEingabe(t) }
        eingabe.taste = { [weak self] t in if t == "\u{1b}" || t == "\u{03}" { self?.unterbrechen() } }
        dialog.senden = { [weak self] t in self?.antworten(t) }
        if starten { prozessStarten() }
    }

    // MARK: Prozess

    private func prozessStarten() {
        protokoll.ereignis = { [weak self] e in
            DispatchQueue.main.async { MainActor.assumeIsolated { self?.verarbeiten(e) } }
        }
        do {
            try protokoll.starten()
            prozess = true
        } catch {
            protokoll.ereignis = nil
            beendet = true
            abgestuerzt = true
            neu(.hinweis) { $0.text = "Start fehlgeschlagen: \(error.localizedDescription)" }
            // ende ist im init noch nicht gesetzt: erst im nächsten Durchlauf melden.
            DispatchQueue.main.async { [weak self] in self?.ende?(-1, false) }
        }
    }

    // Nach unerwartetem Ende: dieselbe Session fortsetzen (F5).
    public func neuStarten() {
        guard beendet, !erwartet, !sessionId.isEmpty else { return }
        protokoll = ChatProtokoll(ordner: ordner, resume: sessionId, zusatz: zusatz, fenster: fenster)
        beendet = false
        abgestuerzt = false
        prozessStarten()
        weiter()
    }

    // stdin schließen, nach der Frist hart beenden. Das Ende kommt über ende(code, true).
    public func schliessen(frist: TimeInterval = 3) {
        guard !beendet else { return }
        erwartet = true
        beendet = true
        arbeitet = false
        fragenLeeren()
        guard prozess else { ende?(0, true); return }
        protokoll.beenden()
        let p = protokoll
        DispatchQueue.global().asyncAfter(deadline: .now() + frist) { p.abbrechen() }
    }

    // MARK: Senden

    // Text aus dem Eingabefeld. Bildpfade (aus „[Bild n]“) werden zu image/base64-Blöcken.
    private func vonEingabe(_ roh: String) {
        var text = roh
        var bilder: [ChatBild] = []
        for (n, pfad) in eingabe.bildZustand.pfade.sorted(by: { $0.key < $1.key }) {
            let marke = pfad.contains(" ") ? "\"\(pfad)\"" : pfad
            guard text.contains(marke), let b = ChatModell.bild(pfad) else { continue }
            text = text.replacingOccurrences(of: marke, with: "[Bild \(n)]")
            bilder.append(b)
        }
        nachricht(text, bilder: bilder)
    }

    // Slash-Befehl aus der Kopfleiste (/model, /effort) als user-Text.
    public func befehl(_ text: String) { nachricht(text, bilder: []) }

    private func nachricht(_ text: String, bilder: [ChatBild]) {
        guard !beendet, !text.isEmpty else { return }
        let uuid = UUID().uuidString.lowercased()
        let id = neu(.nutzer) { $0.text = text; $0.wartet = arbeitet; $0.uuid = uuid }
        if arbeitet {
            warteschlange.append((id, text, bilder))
        } else {
            arbeitet = true
            protokoll.senden(text, bilder: bilder, uuid: uuid)
        }
    }

    // MARK: Zurückspulen

    // Gespräch auf den Stand vor dieser Nachricht setzen. Claude kann nur die jeweils letzte Nachricht zurücknehmen:
    // von hinten Schritt für Schritt bis zum Ziel. Danach steht der Text der Nachricht wieder im Eingabefeld.
    private var spulSchritte: [Eintrag] = []
    private var spulVersuche = 0
    private var spulText = ""

    public func kannZurueckspulen(_ e: Eintrag) -> Bool {
        !arbeitet && !beendet && e.art == .nutzer && e.uuid != nil && !e.wartet
    }

    public func zurueckspulen(zu id: Int) {
        guard let ziel = eintraege.first(where: { $0.id == id }), kannZurueckspulen(ziel) else { return }
        let nutzer = eintraege.filter { $0.art == .nutzer && $0.uuid != nil && !$0.wartet }
        guard let i = nutzer.firstIndex(where: { $0.id == id }) else { return }
        spulSchritte = Array(nutzer[i...].reversed())   // letzte zuerst
        spulVersuche = 0
        spulText = ziel.text
        arbeitet = true   // sperrt das Senden bis zum Ende
        spulNaechster()
    }

    private func spulNaechster() {
        guard let s = spulSchritte.first, let u = s.uuid else { return spulFertig() }
        protokoll.rewind(zu: u, id: "rw-\(s.id)")
    }

    private func spulFertig() {
        spulSchritte = []
        arbeitet = false
        if !spulText.isEmpty { eingabe.setzen(spulText) }
        spulText = ""
        weiter()
    }

    private func spulAntwort(id: String, ok: Bool, grund: String, prefill: String) {
        guard let s = spulSchritte.first, id == "rw-\(s.id)" else { return }
        if ok {
            if let i = eintraege.firstIndex(where: { $0.id == s.id }) { eintraege.removeSubrange(i...) }
            if !prefill.isEmpty, spulSchritte.count == 1 { spulText = prefill }
            spulSchritte.removeFirst()
            spulVersuche = 0
            spulNaechster()
        } else if grund == "turn_running", spulVersuche < 8 {
            // Direkt nach dem Ende eines Turns lehnt Claude noch ab: kurz warten und wiederholen.
            spulVersuche += 1
            DispatchQueue.main.asyncAfter(deadline: .now() + 1) { [weak self] in
                MainActor.assumeIsolated { self?.spulNaechster() }
            }
        } else {
            spulSchritte = []
            arbeitet = false
            spulText = ""
            neu(.hinweis) { $0.text = "Zurückspulen nicht möglich (\(grund))" }
            weiter()
        }
    }

    // Nächste Nachricht aus der Warteschlange, sobald Claude frei ist (E3).
    private func weiter() {
        guard !beendet, !arbeitet, !warteschlange.isEmpty else { return }
        let n = warteschlange.removeFirst()
        _ = ChatModell.aendern(&eintraege, wo: { $0.id == n.id }) { $0.wartet = false }
        arbeitet = true
        protokoll.senden(n.text, bilder: n.bilder, uuid: eintraege.first(where: { $0.id == n.id })?.uuid)
    }

    public func unterbrechen() {
        guard !beendet, arbeitet else { return }
        protokoll.unterbrechen()
    }

    // Bilddatei für die Nachricht. Andere Formate als png/jpeg/gif/webp werden PNG. Zu groß: nil, der Pfad bleibt im Text.
    static func bild(_ pfad: String) -> ChatBild? {
        let typen = ["png": "image/png", "jpg": "image/jpeg", "jpeg": "image/jpeg", "gif": "image/gif", "webp": "image/webp"]
        guard let d = FileManager.default.contents(atPath: pfad) else { return nil }
        var b: ChatBild
        if let typ = typen[(pfad as NSString).pathExtension.lowercased()] {
            b = ChatBild(medienTyp: typ, daten: d)
        } else {
            guard let tiff = NSImage(data: d)?.tiffRepresentation, let rep = NSBitmapImageRep(data: tiff),
                  let png = rep.representation(using: .png, properties: [:]) else { return nil }
            b = ChatBild(medienTyp: "image/png", daten: png)
        }
        return b.daten.count <= bildGrenze ? b : nil
    }

    // MARK: Berechtigungsfrage

    // Taste aus der DialogKarte: Ziffer der Option, Esc = Abbrechen (deny).
    private func antworten(_ taste: String) {
        guard let f = fragen.first else { return }
        let e: ChatEntscheidung
        if let n = Int(taste), entscheidungen.indices.contains(n - 1) { e = entscheidungen[n - 1] }
        else { e = .nein(ChatModell.ablehnung) }
        if !beendet { protokoll.antworten(f, entscheidung: e) }
        fragen.removeFirst()
        frageZeigen()
    }

    // Erste offene Frage als Karte. Vorher immer zeigen(nil): sonst blendet DialogZustand eine
    // gleiche zweite Frage als „gesendet“ aus (F7).
    private func frageZeigen() {
        dialog.zeigen(nil)
        guard let f = fragen.first else { entscheidungen = []; return }
        var d = TerminalDialog()
        d.titel = "Claude möchte \(f.anzeigeName)" + (f.server.map { " (\($0))" } ?? "") + " ausführen"
        if !f.beschreibung.isEmpty { d.zeilen.append(.init(text: f.beschreibung, code: false)) }
        d.zeilen.append(.init(text: f.inputText, code: true))
        var texte = ["Ja"]
        entscheidungen = [.ja]
        if !f.vorschlaege.isEmpty { texte.append("Ja, immer"); entscheidungen.append(.jaImmer) }
        texte.append("Nein")
        entscheidungen.append(.nein(ChatModell.ablehnung))
        d.optionen = texte.enumerated().map { .init(nr: $0.offset + 1, text: $0.element, index: $0.offset) }
        d.abbrechbar = true
        dialog.zeigen(d)
    }

    private func fragenLeeren() {
        fragen = []
        frageZeigen()
    }

    // MARK: Kopfwerte (F2)

    // Kopfwerte in die Sitzung des Fensters schreiben, nur bei Änderung. Nur für den aktuellen Chat aufrufen.
    public func kopf(in s: Sitzung) {
        var b = s.balken
        func balken(_ i: Int, _ p: Int?) {
            guard b.indices.contains(i) else { return }
            b[i] = p.map { $0 >= 0 ? Balken(name: b[i].name, prozent: Double($0), text: "\($0) %") : Balken(name: b[i].name) }
                ?? Balken(name: b[i].name)
        }
        balken(0, kopf.kontext)
        balken(1, kopf.fuenfStunden)
        balken(2, kopf.sieben)
        if b != s.balken { s.balken = b }
        let m = Mitschrift.modellName(kopf.modell)
        if !kopf.modell.isEmpty, s.modell != m { s.modell = m }
        if !kopf.modus.isEmpty, s.modus != kopf.modus { s.modus = kopf.modus }
        if !kopf.name.isEmpty, s.name != kopf.name { s.name = kopf.name }
    }

    // MARK: Einspielen (Tests, Wiedergabe)

    // Eine stdout-Zeile von claude ohne Prozess verarbeiten.
    public func einspielen(_ zeile: String) {
        guard let m = (try? JSONSerialization.jsonObject(with: Data(zeile.utf8))) as? [String: Any] else { return }
        for e in protokoll.deuten(m) { verarbeiten(e) }
    }

    public func einspielen(_ e: ChatEreignis) { verarbeiten(e) }

    // MARK: Verlauf (Resume)

    // Alten Verlauf aus der Session-jsonl lesen. log und befehle haben eine gemeinsame, aufsteigende id.
    public func verlaufLaden(_ pfad: String) {
        let datei = MitschriftDatei(pfad: pfad)
        datei.nachladen()
        let l = datei.leser
        let alle = l.log.map { (id: $0.id, log: Optional($0), befehl: BefehlEintrag?.none) }
            + l.befehle.map { (id: $0.id, log: LogEintrag?.none, befehl: Optional($0)) }
        for x in alle.sorted(by: { $0.id < $1.id }) {
            if let t = x.log {
                if t.vonNutzer { neu(.nutzer) { $0.text = t.text } } else { text(t.text, parent: nil) }
            } else if let b = x.befehl {
                neu(.tool) { $0.befehl = b }
            }
        }
    }

    // MARK: Ereignisse

    private func verarbeiten(_ e: ChatEreignis) {
        if erwartet || beendet {
            // Nach schliessen() zählt nur noch das Prozessende.
            if case .ende(let code) = e, prozess {
                prozess = false
                ende?(code, erwartet)
            }
            return
        }
        switch e {
        case .start(let sid, let modell, let modus, let befehle):
            sessionId = sid
            kopf.modell = modell
            kopf.modus = modus
            eingabe.befehle = befehle.map { (String($0.drop(while: { $0 == "/" })), "") }
            letzterText = nil
        case .text(let t, let parent):
            if parent == nil { arbeitet = true }
            text(t, parent: parent)
        case .toolAufruf(let tid, let name, let input, let parent):
            if parent == nil { arbeitet = true }
            // Der Text davor ist eine Zwischennachricht: eingeklappt, Klick klappt auf.
            if let l = letzterText, l.parent == parent { _ = ChatModell.aendern(&eintraege, wo: { $0.id == l.id }) { $0.zwischen = true } }
            let dict = (try? JSONSerialization.jsonObject(with: Data(input.utf8))) as? [String: Any] ?? [:]
            let (titel, beschreibung) = Mitschrift.werkzeugTitel(name, dict)
            neu(.tool, parent: parent) {
                $0.befehl = BefehlEintrag(id: $0.id, werkzeug: name, titel: titel, beschreibung: beschreibung, zeit: Date())
                $0.toolId = tid
            }
        case .toolErgebnis(let tid, let text, let fehler, _):
            _ = ChatModell.aendern(&eintraege, wo: { $0.toolId == tid }) {
                $0.befehl?.ergebnis = Mitschrift.ergebnisText(text)
                $0.befehl?.fehler = fehler
            }
        case .aufgabe(let tid, let typ, let status):
            _ = ChatModell.aendern(&eintraege, wo: { $0.toolId == tid }) {
                if !typ.isEmpty { $0.agentTyp = typ }
                $0.agentStatus = status
            }
        case .frage(let f):
            fragen.append(f)
            if fragen.count == 1 { frageZeigen() }
        case .frageZurueck(let id):
            let gezeigt = fragen.first?.id == id
            fragen.removeAll { $0.id == id }
            if gezeigt { frageZeigen() }
        case .abgelehnt(let tool, let grund):
            neu(.hinweis) { $0.text = "\(tool) abgelehnt: \(grund)" }
        case .kontext(let p):
            kopf.kontext = p
        case .rateLimit(let f, let s):
            if let f { kopf.fuenfStunden = f }
            if let s { kopf.sieben = s }
        case .hook(let name, let event, let ausgabe, _):
            // Hook ohne Ausgabe (nur „gestartet“) bleibt unsichtbar, sonst füllt jeder Prompt die Liste.
            guard !ausgabe.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { break }
            neu(.hook) {
                $0.text = name.isEmpty ? event : name
                $0.detail = ausgabe.trimmingCharacters(in: .whitespacesAndNewlines)
            }
        case .rewind(let id, let ok, let grund, let prefill):
            spulAntwort(id: id, ok: ok, grund: grund, prefill: prefill)
        case .unterbrochen:
            unterbrochen = true
            neu(.hinweis) { $0.text = "Unterbrochen" }
        case .ergebnis(let fehler, let text):
            if fehler, !unterbrochen { neu(.hinweis) { $0.text = "Fehler: \(text)" } }
            unterbrochen = false
            arbeitet = false
            letzterText = nil
            fragenLeeren()   // Turn vorbei: keine Frage kann mehr offen sein
            weiter()
        case .stoerung:
            break
        case .ende(let code):
            prozess = false
            arbeitet = false
            beendet = true
            abgestuerzt = true
            fragenLeeren()
            neu(.hinweis) { $0.text = "Claude beendet (\(code))" }
            ende?(code, false)
        }
    }

    // Text von Claude. Folgende Textblöcke derselben Antwort (ohne andere Zeile dazwischen) bilden einen Eintrag.
    private func text(_ roh: String, parent: String?) {
        let t = roh.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !t.isEmpty else { return }
        if let l = letzterText, l.parent == parent,
           ChatModell.aendern(&eintraege, wo: { $0.id == l.id }, { $0.text += "\n\n" + t }) { return }
        let id = neu(.claude, parent: parent) { $0.text = t }
        letzterText = (id, parent)
    }

    // Neuer Eintrag. Mit parent hängt er als Kind am Tool-Eintrag mit dieser toolId, sonst oben.
    @discardableResult
    private func neu(_ art: Eintrag.Art, parent: String? = nil, _ bau: (inout Eintrag) -> Void = { _ in }) -> Int {
        naechste += 1
        var e = Eintrag(id: naechste, art: art)
        bau(&e)
        letzterText = nil
        if let p = parent, ChatModell.aendern(&eintraege, wo: { $0.toolId == p }, { $0.kinder.append(e) }) { return e.id }
        eintraege.append(e)
        return e.id
    }

    // Ersten passenden Eintrag im Baum ändern, von hinten gesucht. false = keiner gefunden.
    private static func aendern(_ liste: inout [Eintrag], wo: (Eintrag) -> Bool, _ f: (inout Eintrag) -> Void) -> Bool {
        for i in liste.indices.reversed() {
            if wo(liste[i]) { f(&liste[i]); return true }
            if aendern(&liste[i].kinder, wo: wo, f) { return true }
        }
        return false
    }
}
