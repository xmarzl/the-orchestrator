import Foundation
import Combine

// Zustand eines Fensters = einer Claude-Session. Quelle sind Dateien, die Claude Code schreibt:
//   ~/.claude/leitstand/<session-id>.lage.json   Statusline-Payload (Name, Modell, Effort, Kontext, Limits, Zeiten)
//   ~/.claude/leitstand/<session-id>.modus       Berechtigungsmodus
//   ~/.claude/leitstand/<session-id>.rueck.json  Haken und Antworten aus dem Panel (schreibt der Leitstand)
//   ~/.claude/leitstand/<session-id>.zeigt       Marke: ein Leitstand-Fenster zeigt diese Session (schreibt der Leitstand)
//   ~/.claude/notizen/<session-id>.md            die 6 Blöcke
// Alles hängt an der Session-ID, nicht am Prozess: so geht es auch für Hintergrund-Sessions aus der Agents-Ansicht.

public struct Balken: Equatable {
    public var name: String
    public var prozent: Double   // 0...100, negativ = unbekannt
    public var text: String
    // Nur Limit-Balken: Reset (Epoche), Fensterlänge in Sekunden und Anzeigeart des Resets, damit der Text live mitläuft.
    public var reset: Double? = nil
    public var fenster: Double = 0
    public var wochentag = false
    public init(name: String, prozent: Double = -1, text: String = "") {
        self.name = name
        self.prozent = prozent
        self.text = text
    }
}

public final class Sitzung: ObservableObject {
    public let fenster: String
    public let ordner: String

    @Published public var sessionID: String
    @Published public var modus = ""
    @Published public var name = ""
    @Published public var modell = ""
    @Published public var effort = ""
    @Published public var balken: [Balken] = [
        Balken(name: "Kontext"), Balken(name: "5h"), Balken(name: "7 Tage"), Balken(name: "Fable"),
    ]
    @Published public var bloecke: [Block] = Bloecke.lesen("")
    @Published public var rueck = Rueckmeldung()
    @Published public var aufgeklappt: Set<String> = []
    @Published public var wahl: String? = nil       // Punkt mit offenem Antwortfeld
    @Published public var knopfHover: String? = nil // Schnell-Knopf unter dem Mauszeiger
    @Published public var start: Double? = nil
    @Published public var ende: Double? = nil
    @Published public var laeuft = false
    // Aktiv und Claude stehen in einem eigenen Objekt: Ihr Sekundentakt zeichnet nur die FussLeiste neu.
    public let uhr = SitzungsUhr()
    public var aktivSek: Double {
        get { uhr.aktivSek }
        set { uhr.aktivSek = newValue }
    }
    // Claude-Zeit laut letzter Statuszeile (abgeschlossene Runden). Setzen = stehender Wert ohne laufende Runde.
    public var claudeSek: Double {
        get { uhr.claude.summe }
        set { uhr.claude = ClaudeZaehler(summe: newValue) }
    }
    @Published public var kopiert = false
    @Published public var ansicht = "terminal"
    // Klick in der Kopfleiste: "modus", "modell" oder "effort". Das Fenster schickt die passende Taste ins Terminal.
    public var aktion: ((String) -> Void)?

    private var zeitstempel: [String: Date] = [:]
    private var vonHandZu: Set<String> = []
    private var verwaistePlatte = false   // die Rückmeldedatei enthält Einträge zu Punkten, die es nicht mehr gibt
    private var aktivGespeichert: Double = 0
    private var aktivGeladenFuer = ""

    public init(fenster: String, ordner: String, sessionID: String) {
        self.fenster = fenster
        self.ordner = ordner
        self.sessionID = sessionID
    }

    public static var heim: String { NSHomeDirectory() }
    public static var basis: String { heim + "/.claude/leitstand" }
    var lagePfad: String { "\(Sitzung.basis)/\(sessionID).lage.json" }
    var modusPfad: String { "\(Sitzung.basis)/\(sessionID).modus" }
    public var rueckPfad: String { "\(Sitzung.basis)/\(sessionID).rueck.json" }
    var markePfad: String { "\(Sitzung.basis)/\(sessionID).zeigt" }

    // Slash-Befehl für eine laufende Session ablegen (Modell, Effort, Umbenennen), auch ohne offenes Fenster.
    // Der Mod session-pane holt die Datei ab, löscht sie und führt den Befehl aus.
    // zeit (ms seit 1970): Der Mod verwirft Befehle, die älter als 30 s sind. Holt keine laufende Session die Datei ab,
    // käme der Befehl sonst Tage später beim nächsten Start der Session an (ein altes /rename in der Eingabezeile).
    public static func befehlSchreiben(sessionID: String, _ command: String, _ args: String,
                                       basis: String = Sitzung.basis, jetzt: Date = Date()) {
        guard !sessionID.isEmpty else { return }
        try? FileManager.default.createDirectory(atPath: basis, withIntermediateDirectories: true)
        let inhalt: [String: Any] = ["zeit": Int64(jetzt.timeIntervalSince1970 * 1000), "befehle": [["command": command, "args": args]]]
        let d = try? JSONSerialization.data(withJSONObject: inhalt)
        try? d?.write(to: URL(fileURLWithPath: befehlPfad(sessionID, basis: basis)), options: .atomic)
    }

    public func befehl(_ command: String, _ args: String) { Sitzung.befehlSchreiben(sessionID: sessionID, command, args) }

    // Vor jedem Fortsetzen (--bg --resume, Chat mit --resume): ein Befehl, den keine laufende Session abgeholt hat, gilt nicht mehr.
    public static func befehlVerwerfen(sessionID: String, basis: String = Sitzung.basis) {
        guard !sessionID.isEmpty else { return }
        try? FileManager.default.removeItem(atPath: befehlPfad(sessionID, basis: basis))
    }

    public static func befehlPfad(_ sessionID: String, basis: String = Sitzung.basis) -> String { "\(basis)/\(sessionID).befehl.json" }

    public func modusLesen() -> String {
        ((try? String(contentsOfFile: modusPfad, encoding: .utf8)) ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
    }

    // Marke auffrischen: Statusline und Mod der Session halten sich dann zurück.
    public func markieren() {
        guard !sessionID.isEmpty else { return } // Agents-Ansicht: noch keine Session im Terminal
        try? FileManager.default.createDirectory(atPath: Sitzung.basis, withIntermediateDirectories: true)
        FileManager.default.createFile(atPath: markePfad, contents: Data())
    }

    public func markeEntfernen() { if !sessionID.isEmpty { try? FileManager.default.removeItem(atPath: markePfad) } }

    // Das Terminal zeigt jetzt eine andere Session (Wechsel in der Agents-Ansicht, /resume).
    public func wechseln(zu id: String) {
        guard id != sessionID else { return }
        aktivSpeichern()
        markeEntfernen()
        sessionID = id
        zeitstempel = [:]
        modus = ""; modell = ""; effort = ""; name = ""
        balken = balken.map { Balken(name: $0.name) }
        bloecke = Bloecke.lesen("")
        rueck = Rueckmeldung()
        wahl = nil; aufgeklappt = []; vonHandZu = []; verwaistePlatte = false
        start = nil; ende = nil; laeuft = false
        uhr.zuruecksetzen(); aktivGeladenFuer = ""
        markieren()
        laden()
    }

    // Name einer Session laut ihrer Lagedatei. Leer, wenn es keine Datei oder keinen Namen gibt.
    static func lageName(_ id: String) -> String {
        guard !id.isEmpty, let daten = FileManager.default.contents(atPath: "\(basis)/\(id).lage.json"),
              let j = (try? JSONSerialization.jsonObject(with: daten)) as? [String: Any] else { return "" }
        return (j["session_name"] as? String) ?? ""
    }

    // Passt die Session noch zum Fenstertitel? Ja, wenn der Titel ihren Namen enthält (eigener Name oder Name aus ihrer Lagedatei).
    // Dann wird nie gewechselt: mehrere Sessions können denselben Namen tragen, der Titel unterscheidet sie nicht.
    public static func passtZumTitel(id: String, name: String, titel: String) -> Bool {
        guard !titel.isEmpty else { return false }
        if !name.isEmpty, titel.contains(name) { return true }
        let n = lageName(id)
        return !n.isEmpty && titel.contains(n)
    }

    // Die eine andere Session, deren Name im Fenstertitel des Terminals steht.
    // nil, wenn die aktuelle Session noch zum Titel passt, wenn nichts passt oder wenn mehrere Sessions passen (nicht eindeutig).
    public static func sessionFuerTitel(_ titel: String, aktuell: String, eigenerName: String = "") -> String? {
        let fm = FileManager.default
        guard !titel.isEmpty, !passtZumTitel(id: aktuell, name: eigenerName, titel: titel),
              let dateien = try? fm.contentsOfDirectory(atPath: basis) else { return nil }
        var treffer: [String: Int] = [:]   // Session-ID -> Länge ihres Namens
        for d in dateien where d.hasSuffix(".lage.json") {
            let pfad = "\(basis)/\(d)"
            guard let zeit = (try? fm.attributesOfItem(atPath: pfad)[.modificationDate]) as? Date,
                  zeit.timeIntervalSinceNow > -86400,
                  let daten = fm.contents(atPath: pfad),
                  let j = (try? JSONSerialization.jsonObject(with: daten)) as? [String: Any],
                  let n = j["session_name"] as? String, n.count >= 3, titel.contains(n),
                  let id = j["session_id"] as? String, id != aktuell else { continue }
            treffer[id] = max(treffer[id] ?? 0, n.count)
        }
        // Enthält der Titel mehrere Namen, gilt der längste. Tragen mehrere Sessions diesen Namen, bleibt es beim bisherigen Stand.
        guard let laengster = treffer.values.max() else { return nil }
        let beste = treffer.filter { $0.value == laengster }
        return beste.count == 1 ? beste.first?.key : nil
    }
    public var notizPfad: String { "\(Sitzung.heim)/.claude/notizen/\(sessionID).md" }
    var aktivPfad: String { Sitzung.aktivDatei(id: sessionID) }
    // Datei mit der Aktivzeit einer Session (Feld „ms“). Gemeinsam für Sitzung und Übersicht.
    public static func aktivDatei(id: String) -> String { "\(heim)/.claude/notizen/\(id).aktiv.json" }
    // Wird mit Session-ID und Sekunden gerufen, wenn der Wert geladen oder gespeichert wurde (spiegelt in die Übersicht).
    public var aktivGemeldet: ((String, Int) -> Void)?
    public var kurzID: String { String(sessionID.prefix(while: { $0 != "-" })) }

    // true, wenn sich die Datei seit dem letzten Aufruf geändert hat.
    private func neu(_ pfad: String) -> Bool {
        let m = (try? FileManager.default.attributesOfItem(atPath: pfad)[.modificationDate]) as? Date
        if zeitstempel[pfad] == m { return false }
        zeitstempel[pfad] = m
        return true
    }

    // Einmal je Sekunde vom Fenster gerufen.
    public func laden() {
        guard !sessionID.isEmpty else { return }
        if neu(lagePfad) { lageLesen() }
        if neu(modusPfad) {
            let m = (try? String(contentsOfFile: modusPfad, encoding: .utf8))?
                .trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            if m != modus { modus = m }
        }
        let notizNeu = neu(notizPfad)
        let rueckNeu = neu(rueckPfad)
        var verlorene: [String: String] = [:]   // Punkte, die in der Notiz gerade verschwunden sind: Schlüssel -> alter Text
        if notizNeu {
            let b = Bloecke.lesen((try? String(contentsOfFile: notizPfad, encoding: .utf8)) ?? "")
            let alt = echteBloecke
            if b != alt {
                let da = Set(b.flatMap { $0.punkte.map(\.k) })
                for p in alt.flatMap(\.punkte) where !da.contains(p.k) { verlorene[p.k] = p.t }
                bloecke = b
            }
            aufklappenWoNoetig()
        }
        if rueckNeu || notizNeu {
            let roh = Rueckmeldung.lesen(rueckPfad)
            // Den alten Text verschwundener Punkte merken, damit eine ungesendete Antwort ihn als „Punkt geändert: …“ zeigen kann.
            var mitTitel = roh
            for (k, t) in verlorene where roh.haken[k] == "an" || !(roh.antworten[k] ?? "").isEmpty { mitTitel.titel[k] = t }
            // Gesendete verwaiste Einträge fallen weg, ungesendete bleiben (siehe Rueckmeldung.gestutzt).
            let r = mitTitel.gestutzt(auf: echteBloecke)
            if r != rueck { rueck = r }
            if let w = wahl, rueck.haken[w] != "an" { wahl = nil }
            verwaistePlatte = r != roh
            verwaisteEinblenden()
        } else if verwaistePlatte {
            // Verwaiste Einträge auch aus der Datei entfernen, sonst tauchen alte Haken bei einem wortgleichen neuen Punkt wieder auf.
            // Erst beim zweiten Durchlauf ohne Änderung: schreibt Claude die Notiz gerade neu, bleibt die Datei unberührt.
            verwaistePlatte = false
            speichern()
        }
        if aktivGeladenFuer != sessionID { aktivLaden() }
    }

    // Die Blöcke aus der Notizdatei, ohne die eingeblendeten verwaisten Antworten.
    private var echteBloecke: [Block] {
        bloecke.map { b in
            var x = b
            x.punkte.removeAll { $0.verwaist }
            return x
        }
    }

    // Ungesendete Antworten zu Punkten, die es in der Notiz nicht mehr gibt (Claude hat den Punkt umformuliert),
    // erscheinen als Punkt „Punkt geändert: <alter Text>“ im Block des alten Punkts. Sie gehen mit der nächsten Nachricht mit.
    private func verwaisteEinblenden() {
        var neu = echteBloecke
        let da = Set(neu.flatMap { $0.punkte.map(\.k) })
        for k in rueck.haken.filter({ $0.value == "an" }).keys.sorted() where !da.contains(k) {
            let c = String(k.prefix(while: { $0 != ":" }))
            let p = Punkt(k: k, t: "Punkt geändert: \(rueck.alterText(k))", d: [], verwaist: true)
            if let i = neu.firstIndex(where: { $0.c == c }) {
                neu[i].punkte.append(p)
            } else if let i = neu.firstIndex(where: { $0.c == Bloecke.sonstigesCode }) {
                neu[i].punkte.append(p)
            } else {
                neu.append(Block(c: Bloecke.sonstigesCode, titel: "Sonstiges", punkte: [p]))
            }
        }
        if neu != bloecke { bloecke = neu }
    }

    private func aufklappenWoNoetig() {
        for b in bloecke where Bloecke.wartenAufAntwort.contains(b.c) && !b.punkte.isEmpty && !vonHandZu.contains(b.c) {
            aufgeklappt.insert(b.c)
        }
    }

    private func lageLesen() {
        guard let d = FileManager.default.contents(atPath: lagePfad),
              let j = (try? JSONSerialization.jsonObject(with: d)) as? [String: Any] else { return }
        func zahl(_ w: Any?) -> Double? { (w as? NSNumber)?.doubleValue }
        let n = (j["session_name"] as? String) ?? ""
        if n != name { name = n }
        if let m = j["model"] as? [String: Any] {
            let name = (m["display_name"] as? String) ?? (m["id"] as? String) ?? ""
            if name != modell { modell = name }
        }
        if let e = (j["effort"] as? [String: Any])?["level"] as? String, e != effort { effort = e }
        var neu = balken
        if let k = j["context_window"] as? [String: Any], let p = zahl(k["used_percentage"]) {
            neu[0] = Balken(name: "Kontext", prozent: p, text: "\(Int(p.rounded())) %")
        }
        // Limit-Balken: Prozent, Reset und Prognose „reicht bis …“ (siehe Kontingent).
        if let r = j["rate_limits"] as? [String: Any] {
            if let f = r["five_hour"] as? [String: Any], let p = zahl(f["used_percentage"]) {
                neu[1] = .limit(name: "5h", prozent: p, reset: Zeit.epoche(f["resets_at"]), fenster: Kontingent.fuenfStunden, wochentag: false)
            }
            if let f = r["seven_day"] as? [String: Any], let p = zahl(f["used_percentage"]) {
                neu[2] = .limit(name: "7 Tage", prozent: p, reset: Zeit.epoche(f["resets_at"]), fenster: Kontingent.woche, wochentag: true)
            }
        }
        // Fable ist ein Wochenlimit (weekly_scoped in der Nutzungsabfrage der Statuszeile).
        if let f = j["leitstand_fable"] as? [String: Any], let p = zahl(f["percent"]) {
            neu[3] = .limit(name: "Fable", prozent: p, reset: Zeit.epoche(f["resets_at"]), fenster: Kontingent.woche, wochentag: true)
        }
        if neu != balken { balken = neu }
        if let z = j["leitstand_zeit"] as? [String: Any] {
            start = zahl(z["start"])
            ende = zahl(z["last"])
            laeuft = (z["in_turn"] as? Bool) ?? false
            // Geschrieben wurde die Statuszeile zur Änderungszeit der Lagedatei (neu() hat sie gerade gemerkt).
            let jetzt = Date().timeIntervalSince1970
            var c = uhr.claude
            c.statuszeile(summe: (zahl(z["claude_ms"]) ?? 0) / 1000, laeuft: laeuft, rundeSeit: zahl(z["turn_start"]),
                          empfangen: min(zeitstempel[lagePfad]?.timeIntervalSince1970 ?? jetzt, jetzt), jetzt: jetzt)
            if c != uhr.claude { uhr.claude = c }
        }
    }

    // Klick auf einen Punkt: Haken setzen und Antwortfeld öffnen.
    // Klick auf den offenen Punkt schließt das Feld. Steht nichts Neues darin, fällt der Punkt auf den Stand davor zurück.
    public func klick(_ k: String) {
        if wahl == k {
            wahl = nil
            let a = rueck.antworten[k] ?? ""
            if a.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || rueck.gesendet[k] == a { zuruecknehmen(k) }
        } else {
            merken(k)
            rueck.haken[k] = "an"
            wahl = k
        }
        speichern()
    }

    // Schnell-Knopf: setzt seine Antwort vor den eigenen Text. Zweiter Klick nimmt sie zurück, eigener Text bleibt.
    public func knopf(_ k: String, _ kn: Knopf, _ alle: [Knopf]) {
        let a = rueck.antworten[k] ?? ""
        let alt = gewaehlt(k, alle)
        let rest = String(a.dropFirst(alt?.antwort.count ?? 0)).trimmingCharacters(in: .whitespacesAndNewlines)
        if alt == kn {
            if rueck.haken[k] == "gesendet" { return }
            if rest.isEmpty { zuruecknehmen(k) } else { rueck.antworten[k] = rest }
            if wahl == k, kn.feld { wahl = nil }
        } else {
            merken(k)
            rueck.haken[k] = "an"
            if kn.feld {
                rueck.antworten[k] = kn.antwort + " " + rest
                wahl = k
            } else {
                rueck.antworten[k] = rest.isEmpty ? kn.antwort : kn.antwort + "\n" + rest
                if wahl == k { wahl = nil }
            }
        }
        speichern()
    }

    // Der Schnell-Knopf, mit dessen Text die Antwort beginnt.
    public func gewaehlt(_ k: String, _ alle: [Knopf]) -> Knopf? {
        let a = rueck.antworten[k] ?? ""
        return alle.first { Knopf.beginnt(a, $0.antwort) }
    }

    // Vor einer Änderung an einem gesendeten Punkt: die gesendete Antwort aufheben.
    private func merken(_ k: String) {
        if rueck.haken[k] == "gesendet" { rueck.gesendet[k] = rueck.antworten[k] ?? "" }
    }

    // Zurück auf den Stand davor: gesendet mit der gesendeten Antwort, sonst offen ohne Antwort.
    private func zuruecknehmen(_ k: String) {
        if let g = rueck.gesendet.removeValue(forKey: k) {
            rueck.haken[k] = "gesendet"
            rueck.antworten[k] = g.isEmpty ? nil : g
        } else {
            rueck.haken[k] = nil
            rueck.antworten[k] = nil
        }
    }

    // Antworttext eines Punkts, der mit der nächsten Nachricht rausgeht. nil = nichts zu senden:
    // Punkt nicht abgehakt, ohne eigenen Text und ohne Entscheidung (ein Knopf schreibt seinen Text in die Antwort),
    // oder die Antwort ist unverändert schon gesendet (Nachlesen eines gesendeten Punkts).
    public func sendetext(_ k: String) -> String? {
        guard rueck.haken[k] == "an" else { return nil }
        let a = (rueck.antworten[k] ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        if a.isEmpty { return nil }
        if let g = rueck.gesendet[k], g.trimmingCharacters(in: .whitespacesAndNewlines) == a { return nil }
        return a
    }

    // Rückmeldungen aus dem Panel als JSON für die Nachricht. nil = nichts zu senden.
    public func panelJSON() -> String? {
        struct Rueck {
            let block: String
            let nr: Int
            let punkt: String
            let details: [String]?
            let antwort: String
        }
        var liste: [Rueck] = []
        for b in bloecke {
            for (i, p) in b.punkte.enumerated() {
                guard let a = sendetext(p.k) else { continue }
                liste.append(Rueck(block: b.titel, nr: i + 1, punkt: p.t, details: p.d.isEmpty ? nil : p.d, antwort: a))
            }
        }
        guard !liste.isEmpty else { return nil }
        // Feste, lesbare Reihenfolge: block, nr, punkt, details, antwort.
        func wert(_ x: Any) -> String {
            (try? JSONSerialization.data(withJSONObject: x, options: [.fragmentsAllowed, .withoutEscapingSlashes])).map { String(decoding: $0, as: UTF8.self) } ?? "\"\""
        }
        let teile = liste.map { r -> String in
            var z = ["    \"block\": \(wert(r.block))", "    \"nr\": \(r.nr)", "    \"punkt\": \(wert(r.punkt))"]
            if let d = r.details { z.append("    \"details\": \(wert(d))") }
            z.append("    \"antwort\": \(wert(r.antwort))")
            return "  {\n" + z.joined(separator: ",\n") + "\n  }"
        }
        return "[\n" + teile.joined(separator: ",\n") + "\n]"
    }

    // Nach dem Senden: gesendete Punkte gelten als gesendet. Nur gelesene Punkte (ohne Text, oder unverändert schon gesendet)
    // fallen auf den Stand davor zurück.
    public func alleGesendet() {
        for (k, v) in rueck.haken where v == "an" {
            if sendetext(k) != nil {
                rueck.haken[k] = "gesendet"
                rueck.gesendet[k] = nil
            } else {
                zuruecknehmen(k)
            }
        }
        wahl = nil
        speichern()
    }

    public func antwort(_ k: String, _ text: String) {
        if (rueck.antworten[k] ?? "") == text { return }
        merken(k)
        rueck.antworten[k] = text.isEmpty ? nil : text
        rueck.haken[k] = "an"
        speichern()
    }

    public func umklappen(_ c: String) {
        if aufgeklappt.contains(c) {
            aufgeklappt.remove(c)
            vonHandZu.insert(c)
        } else {
            aufgeklappt.insert(c)
            vonHandZu.remove(c)
        }
    }

    private func speichern() {
        guard !sessionID.isEmpty else { return } // Agents-Ansicht: keine Session, keine Datei
        try? FileManager.default.createDirectory(atPath: Sitzung.basis, withIntermediateDirectories: true)
        // Gesendete verwaiste Einträge (nach dem Senden) fallen weg, ungesendete bleiben und werden als „Punkt geändert“ gezeigt.
        let g = rueck.gestutzt(auf: echteBloecke)
        if g != rueck { rueck = g }
        verwaisteEinblenden()
        rueck.schreiben(rueckPfad)
        _ = neu(rueckPfad)
    }

    // Aktiv = Sekunden, in denen dieses Fenster vorne war. Das Fenster ruft tick() nur dann.
    public func aktivTick(_ sekunden: Double) {
        // Limit-Texte (Restminuten, Prognose) laufen mit dem Takt mit, gezeichnet wird nur bei geändertem Text.
        let jetzt = Date().timeIntervalSince1970
        let b = balken.map { $0.aktualisiert(jetzt: jetzt) }
        if b != balken { balken = b }
        guard !sessionID.isEmpty, aktivGeladenFuer == sessionID else { return }
        aktivSek += sekunden
        if aktivSek - aktivGespeichert >= 15 { aktivSpeichern() }
    }

    private func aktivLaden() {
        aktivGeladenFuer = sessionID
        let j = FileManager.default.contents(atPath: aktivPfad)
            .flatMap { (try? JSONSerialization.jsonObject(with: $0)) as? [String: Any] }
        aktivSek = ((j?["ms"] as? NSNumber)?.doubleValue ?? 0) / 1000
        aktivGespeichert = aktivSek
        aktivGemeldet?(sessionID, Int(aktivSek))
    }

    public func aktivSpeichern() {
        guard !sessionID.isEmpty, aktivGeladenFuer == sessionID else { return }
        aktivGespeichert = aktivSek
        let d = try? JSONSerialization.data(withJSONObject: ["ms": Int(aktivSek * 1000)])
        try? d?.write(to: URL(fileURLWithPath: aktivPfad), options: .atomic)
        aktivGemeldet?(sessionID, Int(aktivSek))
    }
}
