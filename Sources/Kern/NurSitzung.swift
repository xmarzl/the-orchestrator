import Foundation

// Dropdowns Modell und Effort: Ein Klick auf die Zeile wechselt nur die offene Session, nie den Standard für neue Sessions.
// Claude Code speichert `/model <name>` und `/effort <stufe>` zusätzlich als Standard in ~/.claude/settings.json
// (`model`, `modelSettings.<modell>.effortLevel`). Ohne Speichern wechselt nur die Taste `s` in Claudes Auswahlmenü,
// einen Befehl dafür gibt es nicht. Darum merkt sich die App vor dem Befehl genau diese Schlüssel und setzt sie danach zurück.
// Die laufende Session liest `model`, `effortLevel` und `modelSettings` nur beim Start: Das Zurücksetzen ändert sie nicht.
// Im Chat (claude -p) gelten /model und /effort ohnehin nur für die Session, dort braucht es das nicht.
public enum NurSitzung {
    public static var datei: String {
        ProcessInfo.processInfo.environment["LEITSTAND_EINSTELLUNGEN"] ?? NSHomeDirectory() + "/.claude/settings.json"
    }

    // Schlüssel, die der Befehl als Standard schreibt. Nur diese setzt die App zurück.
    // effort: seit Claude Code 2.1.251 je Modell unter modelSettings, davor oben als effortLevel.
    public static func pfade(_ befehl: String, vorher: JWert, nachher: JWert) -> [[String]] {
        switch befehl {
        case "model":
            return [["model"]]
        case "effort":
            func modelle(_ w: JWert) -> [String] {
                if case .objekt(let o)? = w.holen(["modelSettings"]) { return o.map(\.k) }
                return []
            }
            var namen: [String] = []
            for n in modelle(vorher) + modelle(nachher) where !namen.contains(n) { namen.append(n) }
            return [["effortLevel"]] + namen.map { ["modelSettings", $0, "effortLevel"] }
        default:
            return []
        }
    }

    // Rein: die Datei von jetzt mit den Werten von vorher an genau diesen Schlüsseln. nil: nichts zurückzusetzen.
    public static func zurueck(_ befehl: String, vorher: JWert, jetzt: JWert) -> JWert? {
        var r = jetzt
        for p in pfade(befehl, vorher: vorher, nachher: jetzt) {
            let alt = vorher.holen(p), neu = jetzt.holen(p)
            if let alt, let neu, JWert.gleich(alt, neu) { continue }
            if alt == nil, neu == nil { continue }
            r.setzen(p, alt)
        }
        return r == jetzt ? nil : r
    }

    // Datei lesen: fehlt sie, gilt sie als leer. Kaputt oder kein Objekt: nil, dann schreibt die App nichts.
    static func lesen(_ u: URL) -> (wert: JWert, roh: Data?)? {
        guard let roh = try? Data(contentsOf: u) else {
            return FileManager.default.fileExists(atPath: u.path) ? nil : (.objekt([]), nil)
        }
        guard let s = String(data: roh, encoding: .utf8), let w = JWert.lesen(s), case .objekt = w else { return nil }
        return (w, roh)
    }

    // Einmal zurücksetzen: frisch lesen, nur diese Schlüssel einsetzen, nur schreiben, wenn sich die Datei dazwischen nicht geändert hat.
    @discardableResult
    public static func zuruecksetzen(_ befehl: String, vorher: JWert, datei: String = NurSitzung.datei) -> Bool {
        let u = URL(fileURLWithPath: datei).resolvingSymlinksInPath()
        for _ in 0..<3 {
            guard let jetzt = lesen(u), jetzt.roh != nil, let neu = zurueck(befehl, vorher: vorher, jetzt: jetzt.wert) else { return false }
            if (try? neu.ersetzen(in: u, erwartet: jetzt.roh)) == true { return true }
        }
        return false
    }

    // Stand vor dem ersten noch beobachteten Befehl je Art. Ein zweiter Klick in der Zeit behält ihn und beobachtet weiter.
    final class Lauf {
        let vorher: JWert
        var nummer = 0
        init(_ vorher: JWert) { self.vorher = vorher }
    }
    nonisolated(unsafe) static var laeufe: [String: Lauf] = [:]
    static let sperre = NSLock()

    // Vor dem Ablegen des Befehls aufrufen (befehl: "model" oder "effort"). befehlPfad: <id>.befehl.json, der Mod löscht sie beim Abholen.
    // Danach setzt die App die Schlüssel zurück, sobald Claude sie geschrieben hat, und schaut noch `nachlauf` Sekunden nach.
    // Holt keine Session den Befehl ab (frist, wie die 30 s des Mods), endet das Beobachten ohne Schreiben.
    public static func beobachten(_ befehl: String, befehlPfad: String, datei: String = NurSitzung.datei,
                                  frist: TimeInterval = 35, nachlauf: TimeInterval = 5, takt: TimeInterval = 0.25) {
        guard !pfade(befehl, vorher: .objekt([]), nachher: .objekt([])).isEmpty else { return }
        sperre.lock()
        let lauf: Lauf
        if let l = laeufe[befehl] {
            lauf = l
        } else {
            guard let w = lesen(URL(fileURLWithPath: datei).resolvingSymlinksInPath()) else { sperre.unlock(); return }
            lauf = Lauf(w.wert)
            laeufe[befehl] = lauf
        }
        lauf.nummer += 1
        let nummer = lauf.nummer
        sperre.unlock()
        DispatchQueue.global(qos: .utility).async {
            let start = Date()
            var abgeholt: Date?
            while true {
                Thread.sleep(forTimeInterval: takt)
                sperre.lock()
                let aktuell = lauf.nummer == nummer
                sperre.unlock()
                guard aktuell else { return }   // ein neuerer Klick beobachtet weiter
                if abgeholt == nil, !FileManager.default.fileExists(atPath: befehlPfad) { abgeholt = Date() }
                if abgeholt != nil { zuruecksetzen(befehl, vorher: lauf.vorher, datei: datei) }
                let ende = abgeholt.map { Date().timeIntervalSince($0) > nachlauf } ?? (Date().timeIntervalSince(start) > frist)
                if ende {
                    sperre.lock()
                    if lauf.nummer == nummer { laeufe[befehl] = nil }
                    sperre.unlock()
                    return
                }
            }
        }
    }
}
