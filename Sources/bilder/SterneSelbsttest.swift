import Foundation
import Kern

// Selbsttest Sterne. Nur Wegwerf-Dateien in einem Temp-Ordner und eine eigene UserDefaults-Domäne, nie ~/.claude:
// Flags für neue Sessions, Claudes Standardmodell, Speicher der Sterne, Zurücksetzen von /model und /effort in settings.json.
func sterneSelbsttest() {
    var geprueft = 0
    func pruef(_ ok: Bool, _ was: String) { precondition(ok, "Sterne: " + was); geprueft += 1 }
    typealias Stand = StandardStart.Stand

    // MARK: Flags (rein)
    pruef(StandardStart.flags(Stand()) == [], "kein Stern: keine Flags")
    pruef(StandardStart.flags(Stand(modell: "opus")) == ["--model", "opus"], "nur Modell")
    pruef(StandardStart.flags(Stand(modell: "opus", effort: ["opus": "high", "fable": "max"])) == ["--model", "opus", "--effort", "high"],
          "Modell + Effort des Stern-Modells")
    pruef(StandardStart.flags(Stand(modell: "sonnet", effort: ["opus": "high"])) == ["--model", "sonnet"], "Effort eines anderen Modells zählt nicht")
    pruef(StandardStart.flags(Stand(modus: "default")) == ["--permission-mode", "manual"], "Modus Nachfragen = manual laut claude --help")
    pruef(StandardStart.flags(Stand(modus: "bypassPermissions")) == ["--permission-mode", "bypassPermissions"], "Modus Bypass")
    pruef(["acceptEdits", "plan", "auto"].allSatisfy { StandardStart.cliModus($0) == $0 } && StandardStart.cliModus("quatsch") == nil,
          "Modi unverändert, Unbekanntes ohne Flag")
    pruef(StandardStart.flags(Stand(modell: "fable", effort: ["fable": "xhigh"], modus: "plan"))
          == ["--model", "fable", "--effort", "xhigh", "--permission-mode", "plan"], "alle drei Sterne")
    pruef(StandardStart.flags(Stand(effort: ["opus": "low"]), claudeModell: "opus") == ["--effort", "low"],
          "Effort ohne Modell-Stern: Stern von Claudes Standardmodell")
    pruef(StandardStart.flags(Stand(effort: ["opus": "low"]), claudeModell: nil) == [], "Effort ohne Modell-Stern, Standardmodell unklar: nichts")
    pruef(StandardStart.flags(Stand(modell: "gpt", effort: ["gpt": "low"])) == [], "unbekanntes Modell: keine Flags")
    let test = ["LEITSTAND_TESTMODELL": "1"]
    pruef(StandardStart.flags(Stand(modell: "opus", effort: ["opus": "max"], modus: "plan"), umgebung: test)
          == ["--model", "haiku", "--effort", "low", "--permission-mode", "plan"], "Testschalter vor Modell und Effort, Modus-Stern bleibt")
    pruef(StandardStart.flags(Stand(modus: "plan"), umgebung: ["LEITSTAND_TESTMODUS": "default"]) == ["--permission-mode", "default"],
          "Testmodus vor dem Modus-Stern")
    pruef(StandardStart.neu(Stand(), ordner: "/", umgebung: [:]) == [], "Fortsetzen (leerer Stand): keine Flags")

    // MARK: Claudes Standardmodell
    pruef(StandardStart.claudeModell([nil, "opus"]) == "opus", "erster gesetzter Wert zählt")
    pruef(StandardStart.claudeModell(["claude-sonnet-5-5", "opus"]) == "sonnet", "voller Name vor niedrigerem Rang")
    pruef(StandardStart.claudeModell(["opus[1m]"]) == "opus" && StandardStart.claudeModell(["Claude-Haiku-5-5"]) == "haiku", "[1m] und Großschreibung")
    pruef(StandardStart.claudeModell(["opusplan"]) == nil && StandardStart.claudeModell(["default"]) == nil
          && StandardStart.claudeModell(["us.anthropic.claude-opus-4-8"]) == nil, "nicht eindeutig: nil")
    pruef(StandardStart.claudeModell([nil, "", nil]) == nil, "nichts gesetzt: Kontostandard, nil")

    let fm = FileManager.default
    let tmp = NSTemporaryDirectory() + "sterne-selbsttest-\(UUID().uuidString)"
    defer { try? fm.removeItem(atPath: tmp) }
    let projekt = "\(tmp)/projekt", nutzer = "\(tmp)/nutzer-settings.json"
    try? fm.createDirectory(atPath: "\(projekt)/.claude", withIntermediateDirectories: true)
    try? "{\n  \"model\": \"sonnet\"\n}\n".write(toFile: nutzer, atomically: true, encoding: .utf8)
    let umg = ["LEITSTAND_EINSTELLUNGEN": nutzer]
    pruef(StandardStart.claudeModell(ordner: projekt, umgebung: umg) == "sonnet", "Nutzer-Einstellungen gelesen")
    try? "{\"model\": \"claude-fable-5-2\"}".write(toFile: "\(projekt)/.claude/settings.json", atomically: true, encoding: .utf8)
    pruef(StandardStart.claudeModell(ordner: projekt, umgebung: umg) == "fable", "Projekt vor Nutzer")
    pruef(StandardStart.claudeModell(ordner: projekt, umgebung: umg.merging(["ANTHROPIC_MODEL": "haiku"]) { a, _ in a }) == "haiku",
          "ANTHROPIC_MODEL vor den Dateien")
    pruef(StandardStart.neu(Stand(effort: ["fable": "high"]), ordner: projekt, umgebung: umg) == ["--effort", "high"],
          "neue Session: Effort-Stern des Standardmodells aus dem Projekt")

    // MARK: Speicher (eigene UserDefaults-Domäne mit festem Namen: vorher und nachher geleert, es bleibt höchstens eine leere Datei)
    let domaene = "orchestrator-sterne-selbsttest"
    let d = UserDefaults(suiteName: domaene)!
    d.removePersistentDomain(forName: domaene)
    defer { d.removePersistentDomain(forName: domaene) }
    let st = StandardSterne(defaults: d)
    pruef(st.stand == Stand(), "ohne Sterne leer")
    pruef(st.modellUmschalten("opus") == "opus" && st.modellUmschalten("fable") == "fable", "Stern setzen, anderer ersetzt ihn")
    pruef(st.modellUmschalten("fable") == nil && st.modell == nil, "gefüllten Stern wegnehmen")
    st.modellUmschalten("opus")
    pruef(st.effortUmschalten("high", modell: "opus") == "high" && st.effortUmschalten("low", modell: "haiku") == "low", "Effort je Modell")
    pruef(st.modusUmschalten("acceptEdits") == "acceptEdits", "Modus-Stern")
    let wieder = StandardSterne(defaults: d)
    pruef(wieder.stand == Stand(modell: "opus", effort: ["opus": "high", "haiku": "low"], modus: "acceptEdits"), "gespeichert: \(wieder.stand)")
    pruef(d.string(forKey: "standardModell") == "opus" && (d.dictionary(forKey: "standardEffort") as? [String: String])?["opus"] == "high"
          && d.string(forKey: "standardModus") == "acceptEdits", "Schlüssel standardModell, standardEffort, standardModus")
    wieder.effortUmschalten("high", modell: "opus")
    wieder.effortUmschalten("low", modell: "haiku")
    wieder.modusUmschalten("acceptEdits")
    pruef(d.object(forKey: "standardEffort") == nil && d.object(forKey: "standardModus") == nil, "weggenommene Sterne entfernen die Schlüssel")

    // MARK: Nur für die Session: /model und /effort in settings.json zurücksetzen (rein)
    func j(_ s: String) -> JWert { JWert.lesen(s)! }
    let vorher = j(#"{"theme": "light", "model": "opus", "modelSettings": {"claude-opus-5-5": {"effortLevel": "xhigh", "autoCompactWindow": "auto"}}}"#)
    let nachModell = j(#"{"theme": "light", "model": "haiku", "modelSettings": {"claude-opus-5-5": {"effortLevel": "xhigh", "autoCompactWindow": "auto"}}}"#)
    pruef(NurSitzung.zurueck("model", vorher: vorher, jetzt: nachModell) == vorher, "/model: Standardmodell zurück")
    pruef(NurSitzung.zurueck("model", vorher: vorher, jetzt: vorher) == nil, "nichts geändert: nichts schreiben")
    let ohneModell = j(#"{"theme": "light"}"#)
    pruef(NurSitzung.zurueck("model", vorher: ohneModell, jetzt: j(#"{"theme": "light", "model": "haiku"}"#)) == ohneModell,
          "vorher ohne model: Schlüssel wieder weg")
    let nachEffort = j(#"{"theme": "light", "model": "opus", "modelSettings": {"claude-opus-5-5": {"effortLevel": "low", "autoCompactWindow": "auto"}, "claude-haiku-5-5": {"effortLevel": "high"}}}"#)
    pruef(NurSitzung.zurueck("effort", vorher: vorher, jetzt: nachEffort) == vorher, "/effort: Stufe je Modell zurück, neuer Eintrag ganz weg")
    let fremd = j(#"{"theme": "dark", "model": "sonnet", "modelSettings": {"claude-opus-5-5": {"effortLevel": "low", "autoCompactWindow": 1000000}}}"#)
    pruef(NurSitzung.zurueck("effort", vorher: vorher, jetzt: fremd)
          == j(#"{"theme": "dark", "model": "sonnet", "modelSettings": {"claude-opus-5-5": {"effortLevel": "xhigh", "autoCompactWindow": 1000000}}}"#),
          "/effort ändert nur effortLevel, andere Schlüssel bleiben")
    pruef(NurSitzung.zurueck("effort", vorher: ohneModell, jetzt: j(#"{"theme": "light", "effortLevel": "high"}"#)) == ohneModell,
          "alte Versionen: effortLevel oben zurück")
    pruef(NurSitzung.zurueck("rename", vorher: vorher, jetzt: nachModell) == nil, "andere Befehle: nichts")

    // MARK: Zurücksetzen in einer Wegwerf-Datei, Reihenfolge und Rechte bleiben
    let datei = "\(tmp)/settings.json"
    let original = "{\n  \"theme\": \"light\",\n  \"model\": \"opus\",\n  \"zahl\": 1.50,\n  \"env\": {\n    \"A\": \"1\"\n  }\n}\n"
    try? original.write(toFile: datei, atomically: true, encoding: .utf8)
    try? fm.setAttributes([.posixPermissions: 0o600], ofItemAtPath: datei)
    let stand0 = j(original)
    try? original.replacingOccurrences(of: "\"opus\"", with: "\"haiku\"").write(toFile: datei, atomically: true, encoding: .utf8)
    try? fm.setAttributes([.posixPermissions: 0o600], ofItemAtPath: datei)
    pruef(NurSitzung.zuruecksetzen("model", vorher: stand0, datei: datei), "zurückgesetzt")
    pruef((try? String(contentsOfFile: datei, encoding: .utf8)) == original, "Datei wie vorher, Reihenfolge und Zahl im Wortlaut")
    pruef(((try? fm.attributesOfItem(atPath: datei))?[.posixPermissions] as? Int) == 0o600, "Dateirechte bleiben")
    pruef(!NurSitzung.zuruecksetzen("model", vorher: stand0, datei: datei), "zweites Mal: nichts zu tun")
    try? "{ kaputt".write(toFile: datei, atomically: true, encoding: .utf8)
    pruef(!NurSitzung.zuruecksetzen("model", vorher: stand0, datei: datei)
          && (try? String(contentsOfFile: datei, encoding: .utf8)) == "{ kaputt", "kaputte Datei bleibt unberührt")

    // MARK: Ablauf wie in der App: merken, Mod holt den Befehl ab, Claude schreibt den Standard, die App setzt zurück
    try? original.write(toFile: datei, atomically: true, encoding: .utf8)
    let befehl = "\(tmp)/sitzung.befehl.json"
    func warte(_ bis: () -> Bool) -> Bool {
        for _ in 0..<60 { if bis() { return true }; Thread.sleep(forTimeInterval: 0.05) }
        return bis()
    }
    NurSitzung.beobachten("model", befehlPfad: befehl, datei: datei, frist: 2, nachlauf: 1, takt: 0.05)
    try? "{}".write(toFile: befehl, atomically: true, encoding: .utf8)
    // Zweiter Klick, bevor der Mod abholt: der Stand vor dem ersten Klick bleibt maßgeblich.
    NurSitzung.beobachten("model", befehlPfad: befehl, datei: datei, frist: 2, nachlauf: 1, takt: 0.05)
    try? original.replacingOccurrences(of: "\"opus\"", with: "\"fable\"").write(toFile: datei, atomically: true, encoding: .utf8)
    Thread.sleep(forTimeInterval: 0.2)
    pruef((try? String(contentsOfFile: datei, encoding: .utf8))?.contains("\"fable\"") == true, "vor dem Abholen: nichts zurückgesetzt")
    try? fm.removeItem(atPath: befehl)
    try? original.replacingOccurrences(of: "\"opus\"", with: "\"haiku\"").write(toFile: datei, atomically: true, encoding: .utf8)
    pruef(warte { (try? String(contentsOfFile: datei, encoding: .utf8)) == original }, "nach dem Abholen: Standard wie vor dem ersten Klick")
    print("Selbsttest Sterne \(geprueft)/\(geprueft) grün")
}
