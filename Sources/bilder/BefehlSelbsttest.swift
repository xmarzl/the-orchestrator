import Foundation
import Kern

// Selbsttest alte Befehle. Nur erfundene IDs, Namen und Verläufe in einem Temp-Ordner, nie in ~/.claude/leitstand:
// Befehl mit Zeitstempel schreiben, liegengebliebenen Befehl vor dem Fortsetzen verwerfen, Chat-Fortsetzen mit --name.
func befehlSelbsttest() {
    var geprueft = 0
    func pruef(_ ok: Bool, _ was: String) { precondition(ok, "Befehl: " + was); geprueft += 1 }

    let fm = FileManager.default
    let tmp = NSTemporaryDirectory() + "befehl-selbsttest-\(UUID().uuidString)"
    defer { try? fm.removeItem(atPath: tmp) }
    let leitstand = "\(tmp)/leitstand"
    let id = "00000000-0000-4000-8000-00000000bb01"
    let andere = "00000000-0000-4000-8000-00000000bb02"
    func json(_ p: String) -> [String: Any] {
        (fm.contents(atPath: p).flatMap { try? JSONSerialization.jsonObject(with: $0) } as? [String: Any]) ?? [:]
    }

    // MARK: Befehl mit Zeitstempel
    let jetzt = Date(timeIntervalSince1970: 1_796_000_000.25)
    Sitzung.befehlSchreiben(sessionID: id, "rename", "beispiel - _ - Erfundener Name", basis: leitstand, jetzt: jetzt)
    let pfad = Sitzung.befehlPfad(id, basis: leitstand)
    pruef(pfad == "\(leitstand)/\(id).befehl.json" && fm.fileExists(atPath: pfad), "Datei <id>.befehl.json im Ordner (Ordner wird angelegt)")
    let j = json(pfad)
    pruef((j["zeit"] as? NSNumber)?.int64Value == 1_796_000_000_250, "Zeitstempel in ms seit 1970: \(j["zeit"] ?? "fehlt")")
    let befehle = j["befehle"] as? [[String: String]]
    pruef(befehle == [["command": "rename", "args": "beispiel - _ - Erfundener Name"]], "Befehl unverändert: \(befehle ?? [])")
    Sitzung.befehlSchreiben(sessionID: "", "rename", "x", basis: leitstand, jetzt: jetzt)
    pruef(!fm.fileExists(atPath: Sitzung.befehlPfad("", basis: leitstand)), "ohne Session-ID keine Datei")
    // Der zweite Befehl ersetzt den ersten (eine Datei je Session), mit neuem Zeitstempel.
    Sitzung.befehlSchreiben(sessionID: id, "model", "haiku", basis: leitstand, jetzt: jetzt.addingTimeInterval(5))
    pruef((json(pfad)["zeit"] as? NSNumber)?.int64Value == 1_796_000_005_250 && (json(pfad)["befehle"] as? [[String: String]])?.first?["command"] == "model",
          "neuer Befehl ersetzt den alten samt Zeit")

    // MARK: Verwerfen vor dem Fortsetzen
    Sitzung.befehlSchreiben(sessionID: andere, "effort", "low", basis: leitstand, jetzt: jetzt)
    Sitzung.befehlVerwerfen(sessionID: id, basis: leitstand)
    pruef(!fm.fileExists(atPath: pfad), "Befehl der fortgesetzten Session ist weg")
    pruef(fm.fileExists(atPath: Sitzung.befehlPfad(andere, basis: leitstand)), "Befehl einer anderen Session bleibt")
    Sitzung.befehlVerwerfen(sessionID: id, basis: leitstand)
    Sitzung.befehlVerwerfen(sessionID: "", basis: leitstand)
    pruef(fm.fileExists(atPath: Sitzung.befehlPfad(andere, basis: leitstand)), "ohne Datei und ohne ID: nichts passiert")

    // MARK: Chat-Fortsetzen mit --name (eigener Titel aus dem Verlauf)
    let projekte = "\(tmp)/projects"
    let projekt = "/tmp/beispiel-projekt"
    let ordner = "\(projekte)/\(Verlauf.ordnerName(projekt))"
    try? fm.createDirectory(atPath: ordner, withIntermediateDirectories: true)
    func zeile(_ o: [String: Any]) -> String { String(decoding: try! JSONSerialization.data(withJSONObject: o, options: .sortedKeys), as: UTF8.self) + "\n" }
    let titel = "beispiel-projekt - _ - Erfundener Chat"
    fm.createFile(atPath: "\(ordner)/\(id).jsonl", contents: Data((zeile(["type": "custom-title", "customTitle": titel, "sessionId": id])
        + zeile(["type": "user", "message": ["role": "user", "content": "Hallo"], "sessionId": id])
        + zeile(["type": "agent-name", "agentName": "Automatischer Name", "sessionId": id])).utf8))
    fm.createFile(atPath: "\(ordner)/\(andere).jsonl", contents: Data(zeile(["type": "agent-name", "agentName": "Automatischer Name", "sessionId": andere]).utf8))
    let basisArgs = ["-p", "--input-format", "stream-json", "--output-format", "stream-json",
                     "--verbose", "--permission-prompt-tool", "stdio", "--include-hook-events"]
    let mitTitel = ChatProtokoll.argumente(ordner: projekt, resume: id, basis: projekte)
    pruef(mitTitel == basisArgs + ["--resume", id, "--name", titel], "Chat-Fortsetzen mit eigenem Titel: \(mitTitel)")
    let ohneTitel = ChatProtokoll.argumente(ordner: projekt, resume: andere, basis: projekte)
    pruef(ohneTitel == basisArgs + ["--resume", andere], "ohne eigenen Titel kein --name: \(ohneTitel)")
    let neu = ChatProtokoll.argumente(ordner: projekt, resume: nil, basis: projekte)
    pruef(neu == basisArgs, "neuer Chat: weder --resume noch --name aus dem Verlauf")

    print("Selbsttest Befehl \(geprueft)/\(geprueft) grün")
}
