import Foundation
import Kern

// Selbsttest Sessionname. Nur erfundene IDs, Namen und Verläufe in einem Temp-Ordner:
// eigener Titel (`custom-title`) geht vor einem späteren automatischen Agent-Namen, Lesen nur des Neuen, Fortsetzen mit --name,
// eine Session mit eigenem Titel ohne Schema wird nie umbenannt, eine Session ganz ohne Titel wie bisher.
func nameSelbsttest() {
    var geprueft = 0
    func pruef(_ ok: Bool, _ was: String) { precondition(ok, "Name: " + was); geprueft += 1 }

    let fm = FileManager.default
    let basis = NSTemporaryDirectory() + "name-selbsttest-\(UUID().uuidString)"
    defer { try? fm.removeItem(atPath: basis) }
    let projekt = "/tmp/beispiel-projekt"
    let ordner = "\(basis)/\(Verlauf.ordnerName(projekt))"
    try? fm.createDirectory(atPath: ordner, withIntermediateDirectories: true)
    let id = "00000000-0000-4000-8000-00000000aa01"
    let pfad = "\(ordner)/\(id).jsonl"
    func zeile(_ o: [String: Any]) -> String { String(decoding: try! JSONSerialization.data(withJSONObject: o, options: .sortedKeys), as: UTF8.self) + "\n" }
    func titel(_ t: String) -> String { zeile(["type": "custom-title", "customTitle": t, "sessionId": id]) }
    func agent(_ t: String) -> String { zeile(["type": "agent-name", "agentName": t, "sessionId": id]) }
    func nutzer(_ t: String) -> String { zeile(["type": "user", "message": ["role": "user", "content": t], "sessionId": id]) }
    func anhaengen(_ s: String) {
        let h = FileHandle(forWritingAtPath: pfad)!
        _ = try? h.seekToEnd()
        h.write(Data(s.utf8))
        try? h.close()
    }
    let eigen = "beispiel-projekt - _ - Erfundener Titel"
    let auto = "Automatischer Name aus dem Prompt"

    // MARK: Eigener Titel vor einem späteren automatischen Agent-Namen
    fm.createFile(atPath: pfad, contents: Data((titel(eigen) + agent(eigen) + nutzer("Hallo") + agent(auto) + nutzer("weiter") + agent(auto)).utf8))
    pruef(EigenerTitel.letzter(try! Data(contentsOf: URL(fileURLWithPath: pfad))) == eigen, "letzter eigener Titel aus den Zeilen")
    pruef(EigenerTitel.letzter(Data((agent(auto) + nutzer("customTitle steht nur im Text")).utf8)) == nil, "Agent-Name und Text zählen nicht als Titel")
    pruef(EigenerTitel.letzter(Data(("tle\",\"customTitle\":\"abgeschnitten\"}\n" + agent(auto)).utf8)) == nil, "abgeschnittene erste Zeile zählt nicht")
    pruef(EigenerTitel.lesen(pfad: pfad) == eigen, "Datei: eigener Titel, nicht der spätere Agent-Name")
    pruef(EigenerTitel.lesen(id: id, cwd: projekt, basis: basis) == eigen, "Datei über ID und cwd")

    // Angezeigter Name: die Regel ersetzt den Namen aus `claude agents`, überall, wo die App `name` liest.
    let ausAgents = AgentSession(id: id, kurz: "00000000", name: auto, cwd: projekt, kind: "background", state: "working", startedAt: 1796000000)
    let liste = EigenerTitel.anwenden([ausAgents], titel: EigenerTitel.lesen(fuer: [ausAgents], basis: basis))
    pruef(liste[0].name == eigen && liste[0].eigenerTitel, "angezeigter Name ist der eigene Titel")
    let pz = Projekte(reihenfolge: [projekt])
    var umbenannt: [String: String] = [:]
    pz.umbenennen = { s, n in umbenannt[s.id] = n }
    pz.setzen(liste)
    pruef(pz.titel(pz.sessions[0]) == eigen && pz.vollerName(pz.sessions[0]) == eigen && umbenannt.isEmpty, "Liste und volle Namen zeigen den eigenen Titel, kein Umbenennen")
    let beendet = AgentSession(id: id, kurz: "00000000", name: "aus dem Verlauf", cwd: projekt, kind: "beendet", state: "beendet", startedAt: 1)
    pruef(EigenerTitel.anwenden([beendet], titel: [id: eigen])[0].name == "aus dem Verlauf", "beendete behalten den Titel aus dem Verlauf")
    pruef(EigenerTitel.anwenden([ausAgents], titel: [:])[0] == ausAgents, "ohne eigenen Titel bleibt der Name aus claude agents")
    let ruhig = AgentSession(id: id, kurz: "00000000", name: eigen, cwd: projekt, kind: "background", state: "idle", startedAt: 1, eigenerTitel: true)
    let w = SessionListe.arbeitend([ruhig], ids: [id])[0]
    pruef(w.state == "working" && w.eigenerTitel, "Markierung bleibt beim Umrechnen des Zustands")

    // MARK: Nur das Neue lesen
    anhaengen(titel("Umbenannt per rename"))
    pruef(EigenerTitel.lesen(pfad: pfad) == "Umbenannt per rename", "neuer eigener Titel wird erkannt")
    anhaengen(agent(auto) + nutzer(String(repeating: "x", count: 1_200_000)) + agent(auto))
    pruef(EigenerTitel.lesen(pfad: pfad) == "Umbenannt per rename", "Titel bleibt, auch wenn er über 1 MB vor dem Ende steht")
    anhaengen(String(titel("Halb geschrieben").dropLast(20)))
    pruef(EigenerTitel.lesen(pfad: pfad) == "Umbenannt per rename", "angefangene Zeile zählt noch nicht")
    anhaengen(String(titel("Halb geschrieben").suffix(20)))
    pruef(EigenerTitel.lesen(pfad: pfad) == "Halb geschrieben", "fertige Zeile zählt")
    pruef(EigenerTitel.lesen(pfad: "\(ordner)/fehlt.jsonl") == nil && EigenerTitel.lesen(id: "probe-chat", cwd: projekt, basis: basis) == nil, "ohne Datei kein Titel")

    // MARK: Fortsetzen mit --name
    let id2 = "00000000-0000-4000-8000-00000000aa02"
    fm.createFile(atPath: "\(ordner)/\(id2).jsonl", contents: Data((titel("beispiel-projekt - _ - Zweiter Titel") + agent(auto) + nutzer("los")).utf8))
    let name2 = EigenerTitel.lesen(id: id2, cwd: projekt, basis: basis)
    pruef(Fortsetzen.argumente(id2, name: name2) == ["--bg", "--name", "beispiel-projekt - _ - Zweiter Titel", "--resume", id2],
          "Fortsetzen mit dem eigenen Titel: \(Fortsetzen.argumente(id2, name: name2))")
    pruef(Fortsetzen.argumente(id2, zusatz: ["--model", "haiku"], name: name2) == ["--bg", "--model", "haiku", "--name", "beispiel-projekt - _ - Zweiter Titel", "--resume", id2],
          "Modell vor --name, --resume am Ende")
    let id3 = "00000000-0000-4000-8000-00000000aa03"
    fm.createFile(atPath: "\(ordner)/\(id3).jsonl", contents: Data((nutzer("ohne Titel") + agent(auto)).utf8))
    let name3 = EigenerTitel.lesen(id: id3, cwd: projekt, basis: basis)
    pruef(name3 == nil && Fortsetzen.argumente(id3, name: name3) == ["--bg", "--resume", id3], "ohne eigenen Titel kein --name")
    // Verlauf unter einem anderen Projektordner (Session woanders gestartet): wird trotzdem gefunden.
    let id4 = "00000000-0000-4000-8000-00000000aa04"
    try? fm.createDirectory(atPath: "\(basis)/-anderer-ordner", withIntermediateDirectories: true)
    fm.createFile(atPath: "\(basis)/-anderer-ordner/\(id4).jsonl", contents: Data(titel("Woanders gestartet").utf8))
    pruef(EigenerTitel.lesen(id: id4, cwd: projekt, basis: basis) == "Woanders gestartet", "Verlauf unter anderem Ordner gefunden")

    // MARK: Umbenennen in ordnerAusNamen
    func laufend(_ sid: String, _ name: String, eigen: Bool) -> AgentSession {
        AgentSession(id: sid, kurz: String(sid.suffix(8)), name: name, cwd: projekt, kind: "background", state: "working", startedAt: 1796000000, eigenerTitel: eigen)
    }
    let pu = Projekte(reihenfolge: [projekt])
    var gesendet: [String: String] = [:]
    pu.umbenennen = { s, n in gesendet[s.id] = n }
    pu.setzen([laufend("eigen-ohne-schema", "Frei gewählter Titel", eigen: true)])
    pu.setzen([laufend("eigen-ohne-schema", "Frei gewählter Titel", eigen: true)])
    pruef(gesendet.isEmpty && pu.namen.isEmpty, "eigener Titel ohne Schema: kein Umbenennen \(gesendet)")
    pruef(pu.titel(pu.sessions[0]) == "Frei gewählter Titel" && pu.vollerName(pu.sessions[0]) == "beispiel-projekt - _ - Frei gewählter Titel",
          "Anzeige außerhalb des Projekts nur umgerechnet")
    pu.setzen([laufend("ganz-ohne-titel", auto, eigen: false)])
    pruef(gesendet["ganz-ohne-titel"] == "beispiel-projekt - _ - \(auto)" && pu.namen["ganz-ohne-titel"] == gesendet["ganz-ohne-titel"],
          "ganz ohne Titel: einmal umbenennen wie bisher \(gesendet)")
    gesendet = [:]
    pu.setzen([laufend("ganz-ohne-titel", auto, eigen: false)])
    pruef(gesendet.isEmpty, "nur einmal")

    print("Selbsttest Name \(geprueft)/\(geprueft) grün")
}
