import Foundation
import Combine

// Claudes Verlauf einer Session als Listen für die Reiter über dem Terminal.
// Quelle: ~/.claude/projects/<Verlauf.ordnerName(cwd)>/<session-id>.jsonl, Subagenten unter <session-id>/subagents/agent-<id>.jsonl.
// Zeilen: type user/assistant/system. Claude schreibt je Inhaltsblock eine eigene Zeile (gleiche message.id).
// Rundenende: system mit subtype turn_duration.

public struct ChatEintrag: Identifiable, Equatable {
    public let id: Int
    public let vonNutzer: Bool
    public let text: String
    public let zeit: Date?
    public var zwischen = false   // Zwischennachricht mitten in der Runde: im Chat eingeklappt
}

public struct LogEintrag: Identifiable, Equatable {
    public let id: Int
    public let vonNutzer: Bool   // Nachricht des Nutzers: Trenner zwischen den Runden
    public let text: String
    public let zeit: Date?
}

public struct BefehlEintrag: Identifiable, Equatable {
    public let id: Int
    public let werkzeug: String       // Bash, Read, Edit, mcp__…
    public let titel: String          // Shell: der Befehl. Sonst Datei, Muster oder Ziel
    public let beschreibung: String   // Shell: description
    public var ergebnis: String? = nil   // nil = läuft noch
    public var fehler = false
    public let zeit: Date?

    public var istShell: Bool { werkzeug == "Bash" }
    public var name: String {
        guard werkzeug.hasPrefix("mcp__") else { return werkzeug }
        return werkzeug.components(separatedBy: "__").last ?? werkzeug
    }
}

// Liest Zeilen eines Verlaufs. Rein und ohne Dateizugriff: so lässt er sich mit erfundenen Zeilen prüfen.
public struct MitschriftLeser {
    public private(set) var chat: [ChatEintrag] = []
    public private(set) var log: [LogEintrag] = []
    public private(set) var befehle: [BefehlEintrag] = []
    public private(set) var auftrag: String? = nil      // erste Nachricht des Nutzers, beim Subagenten der Auftrag
    public private(set) var erste: Date? = nil
    public private(set) var letzte: Date? = nil
    public private(set) var laeuft = false              // Runde begonnen, Rundenende fehlt noch
    public private(set) var letzteMitWerkzeug = false   // letzte Antwort von Claude enthält einen Werkzeugaufruf
    public private(set) var hatClaude = false
    // Stop-Hooks liefen, das Rundenende fehlt noch. Ein blockierender Hook lässt Claude weiterschreiben,
    // ein beendeter Prozess schreibt nie ein Rundenende: dann schließt `abschliessen()` die Runde.
    public private(set) var nachStopHook = false
    public private(set) var stand = 0                   // zählt jede Änderung
    public let nebenlinie: Bool                         // Subagent: Zeilen mit isSidechain gehören dazu

    var rest = Data()
    var zaehler = 0
    var offen: (text: String, zeit: Date?, nachricht: String)? = nil   // letzter Text der laufenden Runde
    var werkzeugIndex: [String: Int] = [:]                            // tool_use_id → id des Eintrags
    var nachrichtID = ""

    static let grenze = (chat: 6000, log: 12000, befehle: 12000)
    static let marken = ["\"type\":\"user\"", "\"type\":\"assistant\"", "\"type\":\"system\"", "\"queued_command\""].map { Data($0.utf8) }

    public init(nebenlinie: Bool = false) { self.nebenlinie = nebenlinie }

    // Text, den Claude gerade schreibt, solange die Runde läuft.
    // Fehlt ein offener Text (er wurde mit dem letzten Werkzeugergebnis eingeklappt), gilt der zuletzt eingeklappte Zwischentext
    // der Runde: so bleibt er sichtbar, solange ein langer Befehl ohne neuen Text läuft.
    public var zwischen: String? {
        guard laeuft else { return nil }
        if let o = offen { return o.text }
        if let l = chat.last, !l.vonNutzer, l.zwischen { return l.text }
        return nil
    }
    public var offeneBefehle: Int { befehle.filter { $0.ergebnis == nil }.count }

    // Neue Bytes. Eine unvollständige letzte Zeile wartet auf den Rest.
    public mutating func hinzufuegen(_ d: Data) {
        rest.append(d)
        var start = rest.startIndex
        while let nl = rest[start...].firstIndex(of: 10) {
            if nl > start { zeile(rest[start..<nl]) }
            start = rest.index(after: nl)
        }
        rest = start == rest.endIndex ? Data() : Data(rest[start...])
    }

    public mutating func hinzufuegen(_ text: String) { hinzufuegen(Data(text.utf8)) }

    mutating func neu() -> Int {
        zaehler += 1
        return zaehler
    }

    mutating func zeile(_ z: Data) {
        guard Self.marken.contains(where: { z.range(of: $0) != nil }),
              let j = (try? JSONSerialization.jsonObject(with: z)) as? [String: Any] else { return }
        if !nebenlinie, (j["isSidechain"] as? Bool) == true { return }
        let zeit = (j["timestamp"] as? String).flatMap(Mitschrift.datum)
        if let z = zeit {
            if erste == nil { erste = z }
            letzte = z
        }
        let typ = j["type"] as? String
        if typ == "user" || typ == "assistant" { nachStopHook = false }
        switch typ {
        case "user": nutzer(j, zeit)
        case "assistant": claude(j, zeit)
        case "system":
            switch j["subtype"] as? String {
            case "turn_duration":
                nachStopHook = false
                rundeEnde()
            case "stop_hook_summary":
                // Stop-Hooks laufen erst, wenn Claude fertig ist: der Text bis hier ist eine Antwort.
                // Ein blockierender Hook lässt Claude danach weiterschreiben, die Antwort bleibt trotzdem im Chat.
                nachStopHook = true
                antwortFesthalten()
            case "local_command":
                // Lokaler Befehl wie /model: steht im Chat, startet aber keine Runde.
                if let c = j["content"] as? String, c.hasPrefix("<command-"), let t = Mitschrift.nutzerText(c) {
                    nachricht(t, zeit, neueRunde: false, runde: false)
                }
            default: break
            }
        case "attachment":
            // Nachricht, die während einer laufenden Runde ankam.
            guard let a = j["attachment"] as? [String: Any], (a["type"] as? String) == "queued_command",
                  ((a["commandMode"] as? String) ?? "prompt") == "prompt" else { return }
            let roh = (a["prompt"] as? String) ?? Mitschrift.texte(a["prompt"])
            if let t = Mitschrift.nutzerText(roh) { nachricht(t, zeit, neueRunde: false) }
        default: break
        }
        kuerzen()
    }

    mutating func nutzer(_ j: [String: Any], _ zeit: Date?) {
        guard let m = j["message"] as? [String: Any] else { return }
        var roh = ""
        if let s = m["content"] as? String {
            roh = s
        } else if let bl = m["content"] as? [[String: Any]] {
            let ergebnisse = bl.filter { ($0["type"] as? String) == "tool_result" }
            if !ergebnisse.isEmpty {
                for b in ergebnisse { ergebnis(b) }
                return
            }
            roh = Mitschrift.texte(bl)
        } else { return }
        if (j["isMeta"] as? Bool) == true || (j["isCompactSummary"] as? Bool) == true || (j["isVisibleInTranscriptOnly"] as? Bool) == true { return }
        let t = roh.trimmingCharacters(in: .whitespacesAndNewlines)
        // Abbruch durch den Nutzer und Ausgaben lokaler Befehle (/model …) beenden die Runde.
        if t.hasPrefix("[Request interrupted") || t.hasPrefix("<local-command-stdout>") || t.hasPrefix("<bash-stdout>") || t.hasPrefix("<bash-stderr>") {
            rundeEnde()
            return
        }
        guard let text = Mitschrift.nutzerText(t) else { return }
        nachricht(text, zeit, neueRunde: true)
    }

    mutating func nachricht(_ t: String, _ zeit: Date?, neueRunde: Bool, runde: Bool = true) {
        if auftrag == nil { auftrag = t }
        // Dieselbe Nachricht gleich noch einmal (doppelt geschriebene Zeile): nur eine zeigen. Eine zweite gleiche Nachricht
        // („weiter“ nach „weiter“) bleibt, sobald Claude dazwischen geantwortet hat oder die Zeiten auseinanderliegen.
        if let l = chat.last, l.vonNutzer, l.text == t, offen == nil,
           l.zeit.flatMap({ a in zeit.map { abs($0.timeIntervalSince(a)) < 2 } }) ?? true { return }
        // Neue Runde ohne Rundenende davor (Abbruch, beendeter Prozess): letzte Antwort trotzdem zeigen.
        if neueRunde, offen != nil { rundeEnde() } else if offen != nil { antwortFesthalten(zwischen: true) }
        chat.append(ChatEintrag(id: neu(), vonNutzer: true, text: t, zeit: zeit))
        log.append(LogEintrag(id: neu(), vonNutzer: true, text: t, zeit: zeit))
        if runde { laeuft = true }
        stand += 1
    }

    mutating func claude(_ j: [String: Any], _ zeit: Date?) {
        guard let m = j["message"] as? [String: Any], let bl = m["content"] as? [[String: Any]] else { return }
        let mid = (m["id"] as? String) ?? ""
        if mid.isEmpty || mid != nachrichtID {
            nachrichtID = mid
            letzteMitWerkzeug = false
        }
        hatClaude = true
        if !laeuft { laeuft = true; stand += 1 }
        for b in bl {
            switch b["type"] as? String {
            case "text":
                let t = ((b["text"] as? String) ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
                guard !t.isEmpty else { continue }
                log.append(LogEintrag(id: neu(), vonNutzer: false, text: t, zeit: zeit))
                // Mehrere Textblöcke derselben Antwort gehören zusammen.
                if let o = offen, !mid.isEmpty, o.nachricht == mid {
                    offen = (o.text + "\n\n" + t, o.zeit, mid)
                } else {
                    antwortFesthalten(zwischen: true)   // Claude schreibt eine neue Nachricht: die vorige war eine Zwischennachricht
                    offen = (t, zeit, mid)
                }
                stand += 1
            case "tool_use":
                letzteMitWerkzeug = true
                let name = (b["name"] as? String) ?? "?"
                let (titel, beschreibung) = Mitschrift.werkzeugTitel(name, (b["input"] as? [String: Any]) ?? [:])
                let e = BefehlEintrag(id: neu(), werkzeug: name, titel: titel, beschreibung: beschreibung, zeit: zeit)
                befehle.append(e)
                if let tid = b["id"] as? String { werkzeugIndex[tid] = e.id }
                stand += 1
            default: break
            }
        }
    }

    mutating func ergebnis(_ b: [String: Any]) {
        guard let tid = b["tool_use_id"] as? String, let eid = werkzeugIndex.removeValue(forKey: tid),
              let i = befehle.lastIndex(where: { $0.id == eid }) else { return }
        befehle[i].ergebnis = Mitschrift.ergebnisText(b["content"])
        befehle[i].fehler = (b["is_error"] as? Bool) == true
        stand += 1
        // Text vor einem Werkzeugaufruf ist erledigt, sobald das Werkzeug fertig ist: eingeklappt in den Chat.
        if letzteMitWerkzeug, let o = offen, o.nachricht == nachrichtID { antwortFesthalten(zwischen: true) }
    }

    public mutating func abschliessen() {
        nachStopHook = false
        rundeEnde()
    }

    mutating func antwortFesthalten(zwischen: Bool = false) {
        guard let o = offen else { return }
        chat.append(ChatEintrag(id: neu(), vonNutzer: false, text: o.text, zeit: o.zeit, zwischen: zwischen))
        offen = nil
        stand += 1
    }

    mutating func rundeEnde() {
        antwortFesthalten()
        if laeuft {
            laeuft = false
            stand += 1
        }
    }

    mutating func kuerzen() {
        let g = Self.grenze
        if chat.count > g.chat + 50 { chat.removeFirst(chat.count - g.chat) }
        if log.count > g.log + 100 { log.removeFirst(log.count - g.log) }
        if befehle.count > g.befehle + 100 { befehle.removeFirst(befehle.count - g.befehle) }
    }
}

// Eine Verlaufsdatei, inkrementell gelesen: der Leser bekommt nur die neuen Bytes.
public final class MitschriftDatei {
    public let pfad: String
    public private(set) var leser: MitschriftLeser
    public private(set) var abMitte = false   // Start nach den ersten Bytes: der Anfang fehlt
    var offset: UInt64 = 0
    var verwerfen = false                     // Rest einer angeschnittenen Zeile überspringen
    public static var anfang: UInt64 = 8 * 1024 * 1024      // zuerst nur das Ende der Datei, das geht schnell
    public static var schritt: UInt64 = 16 * 1024 * 1024    // „Ältere laden“ holt so viele Bytes davor dazu
    var startOffset: UInt64 = 0
    var ganz = false                          // Datei ab Byte 0 gelesen

    public init(pfad: String, nebenlinie: Bool = false) {
        self.pfad = pfad
        leser = MitschriftLeser(nebenlinie: nebenlinie)
    }

    // true = es gibt Neues.
    @discardableResult
    public func nachladen() -> Bool {
        guard let h = FileHandle(forReadingAtPath: pfad) else { return false }
        defer { try? h.close() }
        let groesse = (try? h.seekToEnd()) ?? 0
        if groesse < offset {
            // Datei neu geschrieben: von vorn.
            leser = MitschriftLeser(nebenlinie: leser.nebenlinie)
            offset = 0
            abMitte = false
            ganz = false
        }
        if offset == 0, !ganz, groesse > Self.anfang {
            offset = groesse - Self.anfang
            startOffset = offset
            abMitte = true
            verwerfen = true
        }
        guard groesse > offset else { return false }
        try? h.seek(toOffset: offset)
        var d = h.readData(ofLength: Int(min(groesse - offset, 16 << 20)))
        offset += UInt64(d.count)
        if verwerfen {
            guard let nl = d.firstIndex(of: 10) else { return false }
            d = Data(d[d.index(after: nl)...])
            verwerfen = false
        }
        let vorher = leser.stand
        leser.hinzufuegen(d)
        return leser.stand != vorher
    }

    // Ältere Teile der Datei dazu: ab `schritt` Bytes früher neu einlesen, bis zum Ende. Nur auf der Mitschrift-Warteschlange aufrufen.
    public func mehrLaden() {
        guard abMitte, startOffset > 0 else { return }
        let neuerStart = startOffset > Self.schritt ? startOffset - Self.schritt : 0
        leser = MitschriftLeser(nebenlinie: leser.nebenlinie)
        offset = neuerStart
        startOffset = neuerStart
        ganz = neuerStart == 0
        abMitte = neuerStart > 0
        verwerfen = neuerStart > 0
        var runden = 0
        while runden < 40 {
            runden += 1
            let ende = ((try? FileManager.default.attributesOfItem(atPath: pfad)[.size]) as? NSNumber)?.uint64Value ?? 0
            if offset >= ende { break }
            nachladen()
        }
    }

    // Nach den Stop-Hooks 30 s Ruhe: die Runde ist vorbei, auch ohne Rundenende in der Datei.
    // Ruhe zählt ab der letzten Zeile mit Zeitstempel, nicht ab der Dateizeit: Beim Öffnen einer Session schreibt
    // Claude Code Zeilen ohne Zeitstempel (last-prompt, cost-state …). Die Dateizeit zeigte dann 30 s lang „arbeitet“ (Bug 18.12.).
    @discardableResult
    public func ruhePruefen(jetzt: Date = Date()) -> Bool {
        guard leser.laeuft, leser.nachStopHook,
              let m = leser.letzte ?? (try? FileManager.default.attributesOfItem(atPath: pfad)[.modificationDate]) as? Date,
              jetzt.timeIntervalSince(m) > 30 else { return false }
        leser.abschliessen()
        return true
    }

    // Anfang der Datei: Auftrag und Startzeit, wenn das Lesen erst in der Mitte begann.
    public func kopf() -> (auftrag: String?, start: Date?) {
        guard let h = FileHandle(forReadingAtPath: pfad) else { return (nil, nil) }
        defer { try? h.close() }
        var l = MitschriftLeser(nebenlinie: leser.nebenlinie)
        l.hinzufuegen(h.readData(ofLength: 1 << 20))
        return (l.auftrag, l.erste)
    }
}

// Ein Subagent der Session.
public struct AgentInfo: Identifiable, Equatable {
    public enum Zustand: String { case arbeitet, fertig, ruht }
    public let id: String
    public var beschreibung: String
    public var typ: String
    public var modell: String
    public var auftrag: String
    public var zustand: Zustand
    public var start: Date?
    public var letzte: Date?
    public var log: [LogEintrag]
    public var befehle: [BefehlEintrag]

    public init(id: String, beschreibung: String, typ: String, modell: String, auftrag: String, zustand: Zustand,
                start: Date?, letzte: Date?, log: [LogEintrag], befehle: [BefehlEintrag]) {
        self.id = id
        self.beschreibung = beschreibung
        self.typ = typ
        self.modell = modell
        self.auftrag = auftrag
        self.zustand = zustand
        self.start = start
        self.letzte = letzte
        self.log = log
        self.befehle = befehle
    }

    // Aus einem gelesenen Verlauf. Der Auftrag steht im Kopf, nicht im Log.
    public init(id: String, meta: [String: Any], leser l: MitschriftLeser, auftrag: String? = nil, start: Date? = nil, geaendert: Date?, jetzt: Date = Date()) {
        let a = auftrag ?? l.auftrag ?? ""
        let b = (meta["description"] as? String) ?? ""
        let erste = a.split(separator: "\n").first.map(String.init) ?? ""
        self.init(id: id, beschreibung: b.isEmpty ? (erste.count > 80 ? String(erste.prefix(80)) + "…" : erste) : b,
                  typ: (meta["agentType"] as? String) ?? "", modell: Mitschrift.modellName((meta["model"] as? String) ?? ""),
                  auftrag: a, zustand: AgentInfo.zustand(l, fertigMarke: (meta["finished"] as? Bool) == true, geaendert: geaendert, jetzt: jetzt),
                  start: start ?? l.erste, letzte: l.letzte ?? geaendert,
                  log: l.log.filter { !$0.vonNutzer || $0.text != a }, befehle: l.befehle)
    }

    // arbeitet: Datei frisch und die letzte Antwort ruft noch ein Werkzeug. fertig: letzte Antwort nur Text.
    public static func zustand(_ l: MitschriftLeser, fertigMarke: Bool, geaendert: Date?, jetzt: Date) -> Zustand {
        let alter = geaendert.map { jetzt.timeIntervalSince($0) } ?? .infinity
        if l.letzteMitWerkzeug, alter < 60 || (l.offeneBefehle > 0 && alter < 1800) { return .arbeitet }
        if l.hatClaude, !l.letzteMitWerkzeug, alter < 10, !fertigMarke { return .arbeitet }
        if fertigMarke || (l.hatClaude && !l.letzteMitWerkzeug) { return .fertig }
        return alter < 60 ? .arbeitet : .ruht
    }
}

// Verlauf der offenen Session für die Oberfläche. Gelesen wird im Hintergrund, veröffentlicht auf dem Hauptthread.
public struct Ausstehend: Identifiable, Equatable {
    public let id: Int
    public let text: String
    public let zeit: Date
    public let sitzung: String
    public var verlaufAnzahl = 0   // Nutzernachrichten im Verlauf beim Vormerken: Einträge ohne Zeit zählen erst danach
}

public final class Mitschrift: ObservableObject {
    @Published public private(set) var chat: [ChatEintrag] = []
    @Published public private(set) var log: [LogEintrag] = []
    @Published public private(set) var befehle: [BefehlEintrag] = []
    @Published public private(set) var laeuft = false
    @Published public private(set) var zwischen: String? = nil
    @Published public private(set) var agents: [AgentInfo] = []
    @Published public private(set) var sitzungID = ""
    @Published public private(set) var abMitte = false   // der Anfang des Verlaufs ist noch nicht geladen
    @Published public private(set) var laedtAeltere = false
    // Eigene Nachrichten, die gesendet sind, aber noch nicht im Verlauf stehen (Claude arbeitet, die Nachricht wartet in seiner Schlange).
    @Published public private(set) var ausstehend: [Ausstehend] = []
    // Arbeitszeile aus dem Terminal („Pollinating… (1m 54s)“), solange Claude dort arbeitet. Das Fenster setzt sie.
    @Published public var terminalStatus: String? = nil
    // Die Session hat keinen Prozess (beendet): der Chat zeigt dann nie „arbeitet“, auch wenn der Verlauf mitten in einer Runde endet.
    @Published public var beendet = false
    var vormerkZaehler = 0
    @Published public var agentOffen: String? = nil   // Subagent in der Detailansicht

    public var arbeitendeAgents: Int { agents.filter { $0.zustand == .arbeitet }.count }

    let schlange = DispatchQueue(label: "orchestrator.mitschrift", qos: .utility)
    var beschaeftigt = false
    var generation = 0

    // Nur auf der Schlange benutzt.
    var fuer = ""
    var projekt: String? = nil
    var datei: MitschriftDatei? = nil
    var hauptStand = -1
    var agentDateien: [String: AgentDatei] = [:]
    var agentSignatur = ""
    var letzteSuche = Date.distantPast
    var letzterScan = Date.distantPast
    var letzterOrtTest = Date.distantPast   // letzte Suche nach einer neueren Kopie der Verlaufsdatei
    var letzteGeneration = -1                // Generation der letzten Arbeit: hat das Fenster seither geleert, alles neu melden

    final class AgentDatei {
        let datei: MitschriftDatei
        var meta: [String: Any] = [:]
        var kopf: (auftrag: String?, start: Date?)? = nil
        var erstellt: Date?
        init(_ pfad: String) {
            datei = MitschriftDatei(pfad: pfad, nebenlinie: true)
            erstellt = (try? FileManager.default.attributesOfItem(atPath: pfad)[.creationDate]) as? Date
        }
    }

    struct Ergebnis {
        var haupt: MitschriftLeser? = nil
        var agents: [AgentInfo]? = nil
        var abMitte: Bool? = nil
    }

    // basis: Ordner der Verläufe, nil = ~/.claude/projects. Nur der Selbsttest gibt einen eigenen an.
    let basis: String?
    public init(basis: String? = nil) { self.basis = basis }

    public static var projekteBasis: String { NSHomeDirectory() + "/.claude/projects" }

    // Vom Fenster jede Sekunde gerufen. Leere ID: nichts zeigen.
    public func laden(sessionID: String, ordner: String) {
        if sessionID != sitzungID {
            generation += 1
            sitzungID = sessionID
            chat = []; log = []; befehle = []; laeuft = false; zwischen = nil; agents = []; agentOffen = nil; abMitte = false; laedtAeltere = false
            terminalStatus = nil; beendet = false
        }
        guard !sessionID.isEmpty, !beschaeftigt else { return }
        beschaeftigt = true
        let gen = generation
        schlange.async { [self] in
            let e = arbeiten(sessionID: sessionID, ordner: ordner, generation: gen)
            DispatchQueue.main.async { [self] in
                beschaeftigt = false
                guard gen == generation else { return }
                uebernehmen(e)
            }
        }
    }

    func uebernehmen(_ e: Ergebnis) {
        if let a = e.abMitte, a != abMitte { abMitte = a }
        if let l = e.haupt {
            if l.chat != chat { chat = l.chat }
            if l.log != log { log = l.log }
            if l.befehle != befehle { befehle = l.befehle }
            if l.laeuft != laeuft { laeuft = l.laeuft }
            if l.zwischen != zwischen { zwischen = l.zwischen }
            ausstehendAbgleichen(l.chat)
        }
        if let a = e.agents, a != agents {
            agents = a
            if let o = agentOffen, !a.contains(where: { $0.id == o }) { agentOffen = nil }
        }
    }

    // Ältere Nachrichten dazuladen (der Chat zeigt zuerst nur das Ende großer Verläufe).
    public func aeltereLaden() {
        guard abMitte, !laedtAeltere else { return }
        laedtAeltere = true
        schlange.async { [self] in
            datei?.mehrLaden()
            hauptStand = -1
            DispatchQueue.main.async { [self] in laedtAeltere = false }
        }
    }

    // Die App hat diese Nachricht eben an Claude geschickt: sofort im Chat zeigen, bis sie im Verlauf steht.
    public func vormerken(_ text: String) {
        guard !sitzungID.isEmpty else { return }
        vormerkZaehler += 1
        var p = Ausstehend(id: -vormerkZaehler, text: text, zeit: Date(), sitzung: sitzungID)
        p.verlaufAnzahl = chat.filter(\.vonNutzer).count
        ausstehend.append(p)
    }

    static func schluessel(_ t: String) -> String {
        // Platzhalter für eingefügte Bilder („[Image #10]“, „[Bild 1]“) stehen mal im gesendeten Text, mal nicht im Verlauf.
        let ohnePlatz = PanelAnhang.trennen(t).text.replacingOccurrences(of: #"\[(Image|Bild) ?#?\d+\]"#, with: "", options: .regularExpression)
        let ohne = BildPfade.ohnePfade(ohnePlatz)
        var k = ohne.split(whereSeparator: { $0.isWhitespace }).joined(separator: " ").lowercased()
        // Shell-Befehl: gesendet als „!ls“, im Verlauf als „! ls“ (aus <bash-input>): gleicher Schlüssel.
        if k.hasPrefix("!") { k = "!" + String(k.dropFirst().drop(while: { $0 == " " })) }
        return String(k.prefix(60))
    }

    static func gleich(_ a: String, _ b: String) -> Bool {
        let k = schluessel(a)
        if k != schluessel(b) { return false }
        if !k.isEmpty { return true }
        // Nachricht nur aus Bildern: gleiche Dateinamen
        let na = Set(BildPfade.finden(a).map { ($0 as NSString).lastPathComponent })
        return !na.isEmpty && na == Set(BildPfade.finden(b).map { ($0 as NSString).lastPathComponent })
    }

    // Steht die Nachricht im Verlauf, ist sie nicht mehr ausstehend. Ohne Treffer verfällt sie nach 60 Minuten, nie solange Claude läuft.
    // Ein Verlaufseintrag zählt nur, wenn er nach dem Vormerken entstanden ist, und verbraucht höchstens eine Vormerkung.
    // Slash-Befehle stehen im Verlauf schon als „/name args“ (nutzerText): der Schlüssel (Leerzeichen, Kleinschreibung) passt direkt.
    func ausstehendAbgleichen(_ verlauf: [ChatEintrag]) {
        guard !ausstehend.isEmpty else { return }
        let jetzt = Date()
        let eigene = verlauf.filter(\.vonNutzer)
        var verbraucht = Set<Int>()
        var bleibt: [Ausstehend] = []
        for p in ausstehend {
            let alt = jetzt.timeIntervalSince(p.zeit) >= 3600
            guard p.sitzung == sitzungID else {   // Vormerkung einer anderen Session: nur der Verfall gilt
                if !alt { bleibt.append(p) }
                continue
            }
            let treffer = eigene.indices.first { i in
                if verbraucht.contains(i) { return false }
                let neu = eigene[i].zeit.map { $0 >= p.zeit.addingTimeInterval(-5) } ?? (i >= p.verlaufAnzahl)
                return neu && Mitschrift.gleich(eigene[i].text, p.text)
            }
            if let i = treffer { verbraucht.insert(i) } else if laeuft || !alt { bleibt.append(p) }
        }
        if bleibt != ausstehend { ausstehend = bleibt }
    }

    // Nur für die Bildprüfung: Inhalt direkt setzen.
    public func vorschau(_ l: MitschriftLeser, agents a: [AgentInfo] = [], sitzung: String = "vorschau") {
        sitzungID = sitzung
        uebernehmen(Ergebnis(haupt: l, agents: a))
    }

    func arbeiten(sessionID: String, ordner: String, generation gen: Int) -> Ergebnis {
        let jetzt = Date()
        let basis = self.basis ?? Mitschrift.projekteBasis
        if fuer != sessionID {
            fuer = sessionID
            projekt = nil; datei = nil; hauptStand = -1
            agentDateien = [:]; agentSignatur = ""
            letzteSuche = .distantPast; letzterScan = .distantPast; letzterOrtTest = jetzt
        }
        // Das Fenster hat seit der letzten Arbeit geleert (Session A -> B -> A, während noch für A gelesen wurde): dessen Ergebnis
        // wurde verworfen, der Stand hier gilt aber als gemeldet. Ohne neue Zeilen blieben Chat, Log, Befehle und Agents dann leer (Bug 18.12.).
        if gen != letzteGeneration {
            letzteGeneration = gen
            hauptStand = -1; agentSignatur = ""
        }
        // Eine neue Session legt ihren Verlauf erst mit der ersten Nachricht an: Ordner der cwd jede Sekunde prüfen, alle Ordner nur alle 10 s.
        if projekt == nil {
            let alle = jetzt.timeIntervalSince(letzteSuche) > 10
            if alle { letzteSuche = jetzt }
            projekt = Mitschrift.projektOrdner(sessionID: sessionID, cwd: ordner, alle: alle, basis: basis)
            if let p = projekt { datei = MitschriftDatei(pfad: "\(p)/\(sessionID).jsonl"); letzterOrtTest = jetzt }
        }
        // Wechselt Claude das Arbeitsverzeichnis, schreibt er in einem anderen Ordner weiter: alle 5 s nach einer neueren Kopie sehen.
        if let p = projekt, let d = datei, jetzt.timeIntervalSince(letzterOrtTest) >= 5 {
            letzterOrtTest = jetzt
            if let neu = Mitschrift.projektOrdner(sessionID: sessionID, cwd: ordner, alle: true, basis: basis), neu != p {
                let neuPfad = "\(neu)/\(sessionID).jsonl"
                let alt = Mitschrift.aenderung(d.pfad)
                if let z = Mitschrift.aenderung(neuPfad), alt == nil || z > alt! {
                    projekt = neu
                    datei = MitschriftDatei(pfad: neuPfad)
                    hauptStand = -1
                    agentDateien = [:]; agentSignatur = ""; letzterScan = .distantPast
                }
            }
        }
        var e = Ergebnis()
        if let d = datei {
            d.nachladen()
            d.ruhePruefen(jetzt: jetzt)
            if d.leser.stand != hauptStand {
                hauptStand = d.leser.stand
                e.haupt = d.leser
                e.abMitte = d.abMitte
            }
        }
        if let p = projekt { e.agents = agentsLesen("\(p)/\(sessionID)/subagents", jetzt: jetzt) }
        return e
    }

    // Subagenten: Ordner alle 3 s neu einlesen, bekannte Dateien jede Sekunde nachladen. nil = unverändert.
    func agentsLesen(_ ordner: String, jetzt: Date) -> [AgentInfo]? {
        let fm = FileManager.default
        if jetzt.timeIntervalSince(letzterScan) >= 3 {
            letzterScan = jetzt
            for n in (try? fm.contentsOfDirectory(atPath: ordner)) ?? [] where n.hasPrefix("agent-") && n.hasSuffix(".jsonl") {
                let id = String(n.dropFirst(6).dropLast(6))
                let a = agentDateien[id] ?? AgentDatei("\(ordner)/\(n)")
                agentDateien[id] = a
                if (a.meta["finished"] as? Bool) != true,
                   let d = fm.contents(atPath: "\(ordner)/agent-\(id).meta.json"),
                   let m = (try? JSONSerialization.jsonObject(with: d)) as? [String: Any] { a.meta = m }
            }
        }
        if agentDateien.isEmpty { return nil }
        var liste: [AgentInfo] = []
        for (id, a) in agentDateien {
            a.datei.nachladen()
            if a.datei.abMitte, a.kopf == nil { a.kopf = a.datei.kopf() }
            let geaendert = (try? fm.attributesOfItem(atPath: a.datei.pfad)[.modificationDate]) as? Date
            liste.append(AgentInfo(id: id, meta: a.meta, leser: a.datei.leser, auftrag: a.kopf?.auftrag,
                                   start: a.kopf?.start ?? a.datei.leser.erste ?? a.erstellt, geaendert: geaendert, jetzt: jetzt))
        }
        liste.sort { ($0.start ?? .distantPast) > ($1.start ?? .distantPast) }
        let signatur = liste.map { "\($0.id)|\($0.zustand.rawValue)|\($0.beschreibung)|\($0.modell)|\(agentDateien[$0.id]?.datei.leser.stand ?? 0)" }.joined(separator: ";")
        if signatur == agentSignatur { return nil }
        agentSignatur = signatur
        return liste
    }

    static func aenderung(_ pfad: String) -> Date? {
        (try? FileManager.default.attributesOfItem(atPath: pfad)[.modificationDate]) as? Date
    }

    // Ordner unter ~/.claude/projects, in dem der Verlauf der Session liegt. Liegt die Datei in mehreren Ordnern
    // (Claude schreibt nach einem Wechsel des Arbeitsverzeichnisses im neuen Ordner weiter), gewinnt die neueste Kopie,
    // bei Gleichstand der Ordner der cwd. Ordner, die per Symlink auf einen anderen zeigen, zählen einmal.
    // Mit alle: true nennt zudem das Feld transcript_path der Lage-Datei einen Ordner, der gewinnt, wenn seine Kopie nicht älter ist.
    public static func projektOrdner(sessionID: String, cwd: String, alle: Bool = true, basis: String = Mitschrift.projekteBasis) -> String? {
        let fm = FileManager.default
        let name = "\(sessionID).jsonl"
        var treffer: [(ordner: String, echt: String, zeit: Date)] = []
        func pruefen(_ ordner: String) {
            let echt = URL(fileURLWithPath: ordner).resolvingSymlinksInPath().path
            guard !treffer.contains(where: { $0.echt == echt }), let z = aenderung("\(ordner)/\(name)") else { return }
            treffer.append((ordner, echt, z))
        }
        if !cwd.isEmpty { pruefen("\(basis)/\(Verlauf.ordnerName(cwd))") }
        guard alle else { return treffer.first?.ordner }
        for d in ((try? fm.contentsOfDirectory(atPath: basis)) ?? []).sorted() { pruefen("\(basis)/\(d)") }
        guard var beste = treffer.first else { return nil }
        for t in treffer.dropFirst() where t.zeit > beste.zeit { beste = t }
        // Ort laut Statusline-Nutzlast (transcript_path), falls seine Kopie nicht älter ist als die neueste.
        if let d = fm.contents(atPath: "\(Sitzung.basis)/\(sessionID).lage.json"),
           let j = (try? JSONSerialization.jsonObject(with: d)) as? [String: Any],
           let tp = j["transcript_path"] as? String, (tp as NSString).lastPathComponent == name {
            let ordner = (tp as NSString).deletingLastPathComponent
            pruefen(ordner)
            let echt = URL(fileURLWithPath: ordner).resolvingSymlinksInPath().path
            if let t = treffer.first(where: { $0.echt == echt }), t.zeit >= beste.zeit { beste = t }
        }
        return beste.ordner
    }

    // MARK: Hilfen für den Leser

    static let isoBruch: ISO8601DateFormatter = {
        let f = ISO8601DateFormatter()
        f.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return f
    }()
    static let iso = ISO8601DateFormatter()

    public static func datum(_ s: String) -> Date? { isoBruch.date(from: s) ?? iso.date(from: s) }

    static func texte(_ wert: Any?) -> String {
        guard let bl = wert as? [[String: Any]] else { return (wert as? String) ?? "" }
        return bl.compactMap { ($0["type"] as? String) == "text" ? $0["text"] as? String : nil }.joined(separator: "\n")
    }

    // Was der Nutzer geschrieben hat. nil = keine eigene Nachricht (Hinweise des Systems, Meldungen von Hintergrundaufgaben).
    // Eingefügter Text steht in <pasted_content id="…"> … </pasted_content id="…">. Die Marken fallen weg, der Text bleibt.
    static let eingefuegt = try! NSRegularExpression(pattern: "</?pasted_content[^>]*>")

    public static func nutzerText(_ roh: String) -> String? {
        let ohne = eingefuegt.stringByReplacingMatches(in: roh, range: NSRange(roh.startIndex..., in: roh), withTemplate: "")
        let t = ohne.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !t.isEmpty else { return nil }
        if t.hasPrefix("<command-name>") || t.hasPrefix("<command-message>") {
            let name = marke(t, "command-name") ?? ("/" + (marke(t, "command-message") ?? ""))
            let args = marke(t, "command-args") ?? ""
            return args.isEmpty ? name : name + " " + args
        }
        if t.hasPrefix("<bash-input>") { return marke(t, "bash-input").map { "! " + $0 } }
        if istSystemMarke(t) || t.hasPrefix("[Request interrupted") || t.hasPrefix("Caveat:") { return nil }
        return t
    }

    // Marken, mit denen Claude Code Systemtext in die Nutzerzeilen schreibt. Andere Nachrichten, die mit „<“ beginnen
    // („<div> prüfen“, „<3“), sind Text des Nutzers.
    static let systemMarken: Set<String> = [
        "system-reminder", "task-notification", "cross-session-message", "fork-boilerplate", "agent-message", "teammate-message",
        "user-prompt-submit-hook",
    ]

    static func istSystemMarke(_ t: String) -> Bool {
        guard t.hasPrefix("<") else { return false }
        let name = t.dropFirst().prefix { $0.isLetter || $0.isNumber || $0 == "-" || $0 == "_" || $0 == ":" }.lowercased()
        return systemMarken.contains(name) || name.hasPrefix("local-command-") || name.hasPrefix("bash-") || name.hasPrefix("command-") || name.hasPrefix("ide_")
    }

    static func marke(_ t: String, _ name: String) -> String? {
        guard let a = t.range(of: "<\(name)>"), let e = t.range(of: "</\(name)>", range: a.upperBound..<t.endIndex) else { return nil }
        let w = t[a.upperBound..<e.lowerBound].trimmingCharacters(in: .whitespacesAndNewlines)
        return w.isEmpty ? nil : w
    }

    // Ergebnis eines Werkzeugs: Text ohne Systemhinweise, gekürzt.
    static func ergebnisText(_ wert: Any?) -> String {
        var t: String
        if let s = wert as? String {
            t = s
        } else if let bl = wert as? [[String: Any]] {
            t = bl.map { ($0["type"] as? String) == "text" ? (($0["text"] as? String) ?? "") : "[Bild]" }.joined(separator: "\n")
        } else { t = "" }
        while let a = t.range(of: "<system-reminder>") {
            if let e = t.range(of: "</system-reminder>", range: a.upperBound..<t.endIndex) {
                t.removeSubrange(a.lowerBound..<e.upperBound)
            } else {
                t.removeSubrange(a.lowerBound..<t.endIndex)
            }
        }
        t = t.trimmingCharacters(in: .whitespacesAndNewlines)
        let zeilen = t.split(separator: "\n", omittingEmptySubsequences: false)
        if zeilen.count > 40 { t = zeilen.prefix(40).joined(separator: "\n") + "\n…" }
        if t.count > 4000 { t = String(t.prefix(4000)) + "…" }
        return t
    }

    public static func kurzPfad(_ p: String) -> String {
        let heim = NSHomeDirectory()
        return p.hasPrefix(heim + "/") ? "~" + p.dropFirst(heim.count) : p
    }

    // Titel eines Werkzeugaufrufs: Shell = Befehl + Beschreibung, sonst das Ziel.
    public static func werkzeugTitel(_ name: String, _ e: [String: Any]) -> (String, String) {
        func s(_ k: String) -> String? { (e[k] as? String).flatMap { $0.isEmpty ? nil : $0 } }
        func kurz(_ t: String) -> String { t.count > 600 ? String(t.prefix(600)) + "…" : t }
        switch name {
        case "Bash":
            return (s("command") ?? "", s("description") ?? "")
        case "Read", "Write", "Edit", "MultiEdit", "NotebookEdit":
            return (kurzPfad(s("file_path") ?? s("notebook_path") ?? ""), "")
        case "Grep", "Glob":
            return ([s("pattern"), s("glob"), s("path").map(kurzPfad)].compactMap { $0 }.joined(separator: "  "), "")
        case "WebFetch":
            return (s("url") ?? "", "")
        case "WebSearch", "ToolSearch":
            return (s("query") ?? "", "")
        case "Agent", "Task":
            return (s("description") ?? kurz(s("prompt") ?? ""), s("subagent_type") ?? "")
        case "Skill":
            return ([s("skill"), s("args")].compactMap { $0 }.joined(separator: " "), "")
        case "SendMessage":
            return ([s("to"), s("message").map { kurz($0.replacingOccurrences(of: "\n", with: " ")) }].compactMap { $0 }.joined(separator: ": "), "")
        default:
            for k in ["description", "file_path", "path", "url", "query", "command", "pattern", "name", "title", "prompt"] {
                if let w = s(k) { return (kurz(k.hasSuffix("path") ? kurzPfad(w) : w), "") }
            }
            let w = e.keys.sorted().compactMap { s($0) }.first ?? ""
            return (kurz(w.replacingOccurrences(of: "\n", with: " ")), "")
        }
    }

    // „claude-opus-5-5“ → „Opus 5.5“.
    public static func modellName(_ m: String) -> String {
        var teile = m.lowercased().replacingOccurrences(of: "[1m]", with: "").split(separator: "-").map(String.init)
        if teile.first == "claude" { teile.removeFirst() }
        teile.removeAll { $0.count >= 8 && Int($0) != nil }
        guard let name = teile.first, Int(name) == nil else { return m }
        let nummern = teile.dropFirst().filter { Int($0) != nil }
        return name.capitalized + (nummern.isEmpty ? "" : " " + nummern.joined(separator: "."))
    }
}
