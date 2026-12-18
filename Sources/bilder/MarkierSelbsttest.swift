import AppKit
import SwiftUI
import Kern

// Selbsttest der Textfläche in Chat, Log und Befehle (erfundene Zeilen, kein Fenster sichtbar, eigenes Pasteboard):
// Inhalt beim ersten Anzeigen da, Ende sichtbar, Markieren über 3 Einträge als Klartext, Markierung bleibt bei neuen Einträgen
// und beim Streaming, Nachladen oben verschiebt nichts, Ziehen/Doppelklick/Shift-Klick per Mausereignis, Klick auf Pfeil und Zeile.
@MainActor
func markierSelbsttest(_ ziel: String) {
    var geprueft = 0
    var fehler = 0
    func ok(_ b: Bool, _ was: String) {
        geprueft += 1
        if !b { fehler += 1; print("FEHLER Markieren: \(was)") }
    }
    // Hängt das Ziehen in der Ereignisschleife, bricht der Test ab statt den Bau zu blockieren.
    let wache = DispatchWorkItem { print("FEHLER Markieren: Selbsttest hängt"); exit(1) }
    DispatchQueue.global().asyncAfter(deadline: .now() + 60, execute: wache)

    func z(_ o: [String: Any]) -> String { String(decoding: try! JSONSerialization.data(withJSONObject: o), as: UTF8.self) + "\n" }
    var sek = 0
    let iso = ISO8601DateFormatter()
    let start = iso.date(from: "2026-12-09T08:00:00Z")!
    func zeit() -> String {
        sek += 20
        return iso.string(from: start.addingTimeInterval(TimeInterval(sek)))
    }
    let uhr = DateFormatter()
    uhr.dateFormat = "HH:mm"
    var zeiten: [String: String] = [:]   // Text → angezeigte Uhrzeit
    func nutzer(_ t: String) -> String {
        let s = zeit()
        zeiten[t] = uhr.string(from: Mitschrift.datum(s)!)
        return z(["type": "user", "timestamp": s, "message": ["role": "user", "content": t]])
    }
    var nr = 0
    func text(_ t: String, neu: Bool = true) -> String {
        if neu { nr += 1 }
        let s = zeit()
        zeiten[t] = uhr.string(from: Mitschrift.datum(s)!)
        return z(["type": "assistant", "timestamp": s, "message": ["id": "m\(nr)", "role": "assistant", "content": [["type": "text", "text": t]]]])
    }
    var wnr = 0
    func werkzeug(_ name: String, _ e: [String: Any], _ aus: String) -> String {
        nr += 1
        wnr += 1
        return z(["type": "assistant", "timestamp": zeit(), "message": ["id": "m\(nr)", "role": "assistant", "content": [["type": "tool_use", "id": "t\(wnr)", "name": name, "input": e]]]])
            + z(["type": "user", "timestamp": zeit(), "message": ["role": "user", "content": [["type": "tool_result", "tool_use_id": "t\(wnr)", "content": aus]]]])
    }
    let ende = z(["type": "system", "subtype": "turn_duration", "durationMs": 1000, "timestamp": zeit()])

    func runden(_ von: Int, _ bis: Int, _ name: String) -> String {
        (von...bis).map { i in nutzer("\(name) \(i): Frage") + text("\(name) \(i): Antwort mit etwas mehr Text, damit die Zeile Platz braucht.") + ende }.joined()
    }
    let a = "Bitte prüfe den Export der Rechnungen."
    let b = "Der Export läuft. Zwei Punkte:\n\n- Datum im Format `JJJJ-MM-TT`\n- Beträge mit Komma"
    let c = "Danke. Bitte auch die Gutschriften."
    let alt = runden(1, 4, "Frühere Runde")
    let kern = runden(1, 14, "Runde")
        + nutzer(a)
        + werkzeug("Bash", ["command": "ls exporte", "description": "Exporte auflisten"], "rechnungen.csv\ngutschriften.csv")
        + werkzeug("Read", ["file_path": "/tmp/beispiel/rechnungen.csv"], "Nr;Datum;Betrag")
        + werkzeug("Grep", ["pattern": "Betrag", "path": "/tmp/beispiel"], "rechnungen.csv")
        + text(b) + ende
        + nutzer(c)
        + text("Ich ergänze die Gutschriften im Export.")
        + werkzeug("Edit", ["file_path": "/tmp/beispiel/export.js", "old_string": "a", "new_string": "b"], "ok")
        + text("Gutschriften sind ergänzt.") + ende
        + nutzer("Noch eine Frage zum Format.")

    var leser = MitschriftLeser()
    leser.hinzufuegen(kern)
    let m = Mitschrift()
    m.vorschau(leser, sitzung: "markieren")
    let r = ReiterZustand()
    let fenster = NSWindow(contentRect: NSRect(x: -20000, y: -20000, width: 900, height: 420), styleMask: [.borderless], backing: .buffered, defer: false)
    fenster.isReleasedWhenClosed = false
    let host = NSHostingView(rootView: ReiterInhalt(r, m))
    host.frame = NSRect(x: 0, y: 0, width: 900, height: 420)
    fenster.contentView = host
    let pb = NSPasteboard(name: NSPasteboard.Name("orchestrator-markieren-selbsttest"))
    defer { pb.releaseGlobally() }

    func warten() {
        RunLoop.main.run(until: Date().addingTimeInterval(0.05))
        host.layoutSubtreeIfNeeded()
    }
    func flaeche() -> ListenFlaeche? {
        func suchen(_ v: NSView) -> ListenFlaeche? {
            if let f = v as? ListenFlaeche { return f }
            for s in v.subviews { if let f = suchen(s) { return f } }
            return nil
        }
        return suchen(host)
    }
    func kopiert(_ f: ListenFlaeche) -> String {
        pb.clearContents()
        _ = f.text.writeSelection(to: pb, type: .string)
        return pb.string(forType: .string) ?? ""
    }
    func bereich(_ f: ListenFlaeche, _ t: String) -> NSRange { (f.text.string as NSString).range(of: t) }
    func markieren(_ f: ListenFlaeche, von: String, bis: String) {
        let x = bereich(f, von), y = bereich(f, bis)
        f.text.setSelectedRange(NSRange(location: x.location, length: NSMaxRange(y) - x.location))
    }
    func maus(_ f: ListenFlaeche, _ typ: NSEvent.EventType, _ p: NSPoint, klicks: Int = 1, mods: NSEvent.ModifierFlags = []) -> NSEvent {
        NSEvent.mouseEvent(with: typ, location: f.text.convert(p, to: nil), modifierFlags: mods, timestamp: ProcessInfo.processInfo.systemUptime,
                           windowNumber: fenster.windowNumber, context: nil, eventNumber: 0, clickCount: klicks, pressure: typ == .leftMouseUp ? 0 : 1)!
    }
    // Punkt mitten im Zeichen an dieser Stelle (Textansicht-Koordinaten).
    func punkt(_ f: ListenFlaeche, _ zeichen: Int) -> NSPoint {
        let lm = f.text.layoutManager!
        let g = lm.glyphIndexForCharacter(at: zeichen)
        let q = lm.boundingRect(forGlyphRange: NSRange(location: g, length: 1), in: f.text.textContainer!)
        return NSPoint(x: q.midX + f.text.textContainerOrigin.x, y: q.midY + f.text.textContainerOrigin.y)
    }
    // Ziehen: Ereignisse in die Schlange, dann mouseDown. Die Textansicht holt Ziehen und Loslassen selbst ab.
    func ziehen(_ f: ListenFlaeche, von: NSPoint, nach: NSPoint, klicks: Int = 1, mods: NSEvent.ModifierFlags = []) {
        let mitte = NSPoint(x: (von.x + nach.x) / 2, y: (von.y + nach.y) / 2)
        if von != nach {
            NSApp.postEvent(maus(f, .leftMouseDragged, mitte, klicks: klicks, mods: mods), atStart: false)
            NSApp.postEvent(maus(f, .leftMouseDragged, nach, klicks: klicks, mods: mods), atStart: false)
        }
        NSApp.postEvent(maus(f, .leftMouseUp, nach, klicks: klicks, mods: mods), atStart: false)
        f.text.mouseDown(with: maus(f, .leftMouseDown, von, klicks: klicks, mods: mods))
    }

    // MARK: Chat
    r.waehlen(.chat)
    host.layoutSubtreeIfNeeded()
    guard let chat = flaeche() else { print("FEHLER Markieren: keine Textfläche im Chat"); exit(1) }
    ok(chat.text.string.contains(a) && chat.text.string.contains("Gutschriften sind ergänzt."), "Chat: Inhalt beim ersten Anzeigen sofort da")
    ok(chat.istUnten && chat.contentView.bounds.minY > 100, "Chat: steht nach dem Öffnen am Ende (\(chat.contentView.bounds) von \(chat.text.frame.height))")
    let chatErwartet = "\(a)\n\(zeiten[a]!)\n\nDer Export läuft. Zwei Punkte:\n• Datum im Format JJJJ-MM-TT\n• Beträge mit Komma\n\(zeiten[b]!)\n\n\(c)"
    markieren(chat, von: a, bis: c)
    let chatAuswahl = chat.text.selectedRange()
    ok(kopiert(chat) == chatErwartet, "Chat: Klartext über 3 Einträge, ist:\n\(kopiert(chat))\nerwartet:\n\(chatErwartet)")
    // Neuer Eintrag, dann Streaming des letzten Texts: Markierung bleibt, Liste folgt nach unten.
    let nachtrag1 = text("Das Format ist JJJJ-MM-TT.") + ende + nutzer("Und die Beträge?") + text("Ich prüfe die Beträge")
    let nachtrag2 = text("und schreibe weiter.", neu: false)
    leser.hinzufuegen(nachtrag1)
    m.vorschau(leser, sitzung: "markieren")
    warten()
    ok(chat.text.string.contains("Und die Beträge?"), "Chat: neuer Eintrag erscheint")
    ok(chat.text.selectedRange() == chatAuswahl && kopiert(chat) == chatErwartet, "Chat: Markierung bleibt nach neuem Eintrag")
    ok(chat.istUnten, "Chat: folgt neuen Einträgen nach unten")
    leser.hinzufuegen(nachtrag2)
    m.vorschau(leser, sitzung: "markieren")
    warten()
    ok(chat.text.string.contains("und schreibe weiter."), "Chat: gestreamter Text erscheint")
    ok(chat.text.selectedRange() == chatAuswahl && kopiert(chat) == chatErwartet, "Chat: Markierung bleibt beim Streaming")
    ok(chat.istUnten, "Chat: bleibt beim Streaming unten")
    // Hochscrollen, dann ältere Einträge oben dazu: die sichtbare Stelle bleibt stehen, die Markierung auch.
    let ziel = bereich(chat, "Runde 9: Frage")
    func yVon(_ zeichen: Int) -> CGFloat {
        let lm = chat.text.layoutManager!
        return lm.lineFragmentRect(forGlyphAt: lm.glyphIndexForCharacter(at: zeichen), effectiveRange: nil).minY + chat.text.textContainerOrigin.y
    }
    chat.contentView.scroll(to: NSPoint(x: 0, y: yVon(ziel.location) - 40))
    chat.reflectScrolledClipView(chat.contentView)
    let vorher = yVon(ziel.location) - chat.contentView.bounds.minY
    ok(!chat.unten, "Chat: nach dem Hochscrollen nicht mehr unten")
    var neuLeser = MitschriftLeser()
    neuLeser.hinzufuegen(alt + kern + nachtrag1 + nachtrag2)
    m.vorschau(neuLeser, sitzung: "markieren")
    warten()
    let neuZiel = bereich(chat, "Runde 9: Frage")
    let nachher = yVon(neuZiel.location) - chat.contentView.bounds.minY
    ok(chat.text.string.contains("Frühere Runde 1: Frage") && neuZiel.location > ziel.location, "Chat: ältere Einträge oben dazugekommen")
    ok(abs(nachher - vorher) < 1, "Chat: sichtbare Stelle bleibt beim Nachladen oben (vorher \(vorher), nachher \(nachher))")
    ok(kopiert(chat) == chatErwartet, "Chat: Markierung bleibt beim Nachladen oben")
    // Neue Einträge, während der Nutzer oben liest: kein Sprung.
    let oben = chat.contentView.bounds.minY
    leser = neuLeser
    leser.hinzufuegen(text("Beträge stimmen.", neu: false) + ende)
    m.vorschau(leser, sitzung: "markieren")
    warten()
    ok(abs(chat.contentView.bounds.minY - oben) < 1 && !chat.unten, "Chat: wer hochgescrollt hat, bleibt stehen")
    ok(chat.text.registeredDraggedTypes.isEmpty, "Chat: Liste nimmt keine Dateien an, Ablegen geht ans Fenster")
    chat.text.selectAll(nil)
    ok(chat.text.selectedRange() == NSRange(location: 0, length: chat.text.string.utf16.count), "Chat: Cmd+A markiert alles")
    // Klick auf die eingeklappte Zwischennachricht (Text mit Aktion): klappt auf.
    chat.text.setSelectedRange(NSRange(location: 0, length: 0))
    if let p = chat.aktionsPunkt("umschalten:zw") {
        ziehen(chat, von: p, nach: p)
        warten()
        ok(chat.text.string.contains("Zwischennachricht\n"), "Chat: Klick auf die eingeklappte Zeile klappt auf")
    } else { ok(false, "Chat: eingeklappte Zwischennachricht fehlt") }

    // MARK: Log
    r.waehlen(.log)
    warten()
    guard let log = flaeche(), log !== chat else { print("FEHLER Markieren: keine Textfläche im Log"); exit(1) }
    ok(log.text.string.contains(a), "Log: Inhalt beim ersten Anzeigen sofort da")
    ok(log.istUnten && log.contentView.bounds.minY > 100, "Log: steht beim Wechsel des Reiters am Ende")
    markieren(log, von: a, bis: c)
    let logErwartet = "\(a)\n\nDer Export läuft. Zwei Punkte:\n• Datum im Format JJJJ-MM-TT\n• Beträge mit Komma\n\n\(c)"
    ok(kopiert(log) == logErwartet, "Log: Klartext über 3 Einträge, ist:\n\(kopiert(log))\nerwartet:\n\(logErwartet)")
    let logAuswahl = log.text.selectedRange()
    leser.hinzufuegen(nutzer("Letzte Frage.") + text("Letzte Antwort"))
    m.vorschau(leser, sitzung: "markieren")
    warten()
    ok(log.text.string.contains("Letzte Antwort") && log.text.selectedRange() == logAuswahl && kopiert(log) == logErwartet, "Log: Markierung bleibt nach neuem Eintrag")
    ok(log.istUnten, "Log: folgt neuen Einträgen nach unten")
    // Ziehen mit der Maus von „Export“ in A bis „Punkte“ in B.
    log.text.setSelectedRange(NSRange(location: 0, length: 0))
    let von = bereich(log, a).location + 16           // „Export der Rechnungen.“
    let bis = NSMaxRange(bereich(log, "Zwei Punkte")) - 1
    log.text.scrollRangeToVisible(NSRange(location: von, length: bis - von))
    ziehen(log, von: NSPoint(x: punkt(log, von).x - 3, y: punkt(log, von).y), nach: NSPoint(x: punkt(log, bis).x + 3, y: punkt(log, bis).y))
    ok(kopiert(log) == "Export der Rechnungen.\n\nDer Export läuft. Zwei Punkte", "Log: Ziehen mit der Maus über zwei Einträge, ist: \(kopiert(log).debugDescription)")
    // Doppelklick markiert ein Wort, Shift-Klick erweitert.
    log.text.setSelectedRange(NSRange(location: 0, length: 0))
    let wort = bereich(log, "Rechnungen")
    ziehen(log, von: punkt(log, wort.location + 2), nach: punkt(log, wort.location + 2))
    ziehen(log, von: punkt(log, wort.location + 2), nach: punkt(log, wort.location + 2), klicks: 2)
    ok(kopiert(log) == "Rechnungen", "Log: Doppelklick markiert ein Wort, ist: \(kopiert(log).debugDescription)")
    let weiter = bereich(log, "Beträge mit Komma")
    let rechts = NSPoint(x: punkt(log, NSMaxRange(weiter) - 1).x + 3, y: punkt(log, NSMaxRange(weiter) - 1).y)
    ziehen(log, von: rechts, nach: rechts, mods: .shift)
    ok(kopiert(log).hasPrefix("Rechnungen.\n\nDer Export") && kopiert(log).hasSuffix("Beträge mit Komma"), "Log: Shift-Klick erweitert, ist: \(kopiert(log).debugDescription)")

    // MARK: Befehle
    r.waehlen(.befehle)
    warten()
    guard let bef = flaeche(), bef !== log else { print("FEHLER Markieren: keine Textfläche in Befehle"); exit(1) }
    ok(bef.text.string.contains("Exporte auflisten"), "Befehle: Inhalt beim ersten Anzeigen sofort da")
    markieren(bef, von: "Exporte auflisten", bis: "Betrag  /tmp/beispiel")
    let befErwartet = "Exporte auflisten\nls exporte\nrechnungen.csv\ngutschriften.csv\n\nRead /tmp/beispiel/rechnungen.csv\n\nGrep Betrag  /tmp/beispiel"
    ok(kopiert(bef) == befErwartet, "Befehle: Klartext über 3 Karten, ist:\n\(kopiert(bef))\nerwartet:\n\(befErwartet)")
    let befAuswahl = bef.text.selectedRange()
    leser.hinzufuegen(werkzeug("Bash", ["command": "wc -l exporte/*.csv", "description": "Zeilen zählen"], "12 rechnungen.csv"))
    m.vorschau(leser, sitzung: "markieren")
    warten()
    ok(bef.text.string.contains("Zeilen zählen") && bef.text.selectedRange() == befAuswahl && kopiert(bef) == befErwartet, "Befehle: Markierung bleibt nach neuer Karte")
    // Klick auf den Pfeil der Read-Karte (Deko): klappt das Ergebnis auf, die Markierung davor bleibt.
    ok(!bef.text.string.contains("Nr;Datum;Betrag"), "Befehle: Ergebnis von Read zugeklappt")
    if let p = bef.aktionsPunkt("umschalten:befehle/") {
        ziehen(bef, von: p, nach: p)
        warten()
        ok(bef.text.string.contains("Nr;Datum;Betrag"), "Befehle: Klick auf den Pfeil klappt auf")
    } else { ok(false, "Befehle: Pfeil fehlt") }

    // MARK: Session öffnen: der Chat startet leer, der Verlauf kommt kurz danach. Er muss erscheinen und unten stehen.
    let m2 = Mitschrift()
    m2.vorschau(MitschriftLeser(), sitzung: "leer")
    let r2 = ReiterZustand()
    let h2 = NSHostingView(rootView: ReiterInhalt(r2, m2))
    h2.frame = NSRect(x: 0, y: 0, width: 900, height: 420)
    fenster.contentView = h2
    h2.layoutSubtreeIfNeeded()
    m2.vorschau(leser, sitzung: "leer")
    RunLoop.main.run(until: Date().addingTimeInterval(0.05))
    h2.layoutSubtreeIfNeeded()
    func suchen(_ v: NSView) -> ListenFlaeche? {
        if let f = v as? ListenFlaeche { return f }
        for s in v.subviews { if let f = suchen(s) { return f } }
        return nil
    }
    if let f = suchen(h2) {
        ok(f.text.string.contains(c) && f.istUnten && f.contentView.bounds.minY > 100, "Chat: leerer Chat füllt sich beim Öffnen und steht am Ende")
    } else { ok(false, "Chat: keine Textfläche nach dem Öffnen") }

    // MARK: Leistung: großer Verlauf (je 1000 Runden mit Markdown und Befehlen). Danach baut eine Änderung nur das Ende neu.
    var gross = ""
    for i in 1...1000 {
        gross += nutzer("Große Runde \(i): Bitte prüfe Datei \(i).")
        gross += werkzeug("Bash", ["command": "wc -l datei\(i).txt", "description": "Zeilen zählen \(i)"], "\(i) datei\(i).txt\nzweite Zeile\ndritte Zeile")
        gross += text("## Ergebnis \(i)\n**Fertig:** Datei \(i) hat `\(i)` Zeilen.\n\n- erster Punkt\n- zweiter Punkt\n\n| Spalte | Wert |\n|---|---|\n| a | \(i) |") + ende
    }
    var gl = MitschriftLeser()
    gl.hinzufuegen(gross)
    let m3 = Mitschrift()
    m3.vorschau(gl, sitzung: "gross")
    let r3 = ReiterZustand()
    for reiter in [Reiter.chat, .log, .befehle] {
        r3.waehlen(reiter)
        let t0 = Date()
        let h3 = NSHostingView(rootView: ReiterInhalt(r3, m3))
        h3.frame = NSRect(x: 0, y: 0, width: 900, height: 600)
        fenster.contentView = h3
        h3.layoutSubtreeIfNeeded()
        let erst = Date().timeIntervalSince(t0)
        guard let f = suchen(h3) else { ok(false, "Leistung: keine Textfläche"); continue }
        var l2 = gl
        l2.hinzufuegen(nutzer("Noch eine große Frage") + werkzeug("Read", ["file_path": "/tmp/beispiel/x.txt"], "x") + text("Antwort"))
        let t1 = Date()
        m3.vorschau(l2, sitzung: "gross")
        RunLoop.main.run(until: Date().addingTimeInterval(0.01))
        h3.layoutSubtreeIfNeeded()
        let dazu = Date().timeIntervalSince(t1)
        m3.vorschau(gl, sitzung: "gross")
        RunLoop.main.run(until: Date().addingTimeInterval(0.01))
        let gezeigt = f.eintragsIDs.count
        print("Leistung \(reiter.titel): \(gezeigt) von \(f.ab + gezeigt) Einträgen gebaut, erstes Anzeigen \(Int(erst * 1000)) ms, neuer Eintrag \(Int(dazu * 1000)) ms")
        ok(f.istUnten && erst < 2 && dazu < 0.5, "Leistung \(reiter.titel): erstes Anzeigen \(erst) s, neuer Eintrag \(dazu) s, unten \(f.istUnten)")
        ok(gezeigt == ListenFlaeche.fenster && f.ab > 0, "Leistung \(reiter.titel): nur das Fenster gebaut (\(gezeigt))")
        if reiter == .chat {
            // Hochscrollen bis fast oben: das nächste Fenster kommt dazu, die sichtbare Stelle bleibt.
            let lm = f.text.layoutManager!
            let z = lm.characterIndexForGlyph(at: lm.glyphIndex(for: NSPoint(x: 1, y: max(0, 100 - f.text.textContainerOrigin.y)), in: f.text.textContainer!))
            let probe = (f.text.string as NSString).substring(with: NSRange(location: z, length: min(30, f.text.string.utf16.count - z)))
            f.contentView.scroll(to: NSPoint(x: 0, y: 60))
            f.reflectScrolledClipView(f.contentView)
            let vorY = { () -> CGFloat in
                let r = (f.text.string as NSString).range(of: probe)
                return lm.lineFragmentRect(forGlyphAt: lm.glyphIndexForCharacter(at: r.location), effectiveRange: nil).minY - f.contentView.bounds.minY
            }
            let v = vorY()
            RunLoop.main.run(until: Date().addingTimeInterval(0.05))
            h3.layoutSubtreeIfNeeded()
            ok(f.eintragsIDs.count == 2 * ListenFlaeche.fenster && abs(vorY() - v) < 1, "Leistung Chat: Hochscrollen zeigt das nächste Fenster an derselben Stelle (\(f.eintragsIDs.count), \(v) → \(vorY()))")
            f.text.selectAll(nil)
            ok(f.ab == 0 && f.eintragsIDs.count == 2000 && f.text.selectedRange().length == f.text.string.utf16.count, "Leistung Chat: Cmd+A baut und markiert alles (\(f.eintragsIDs.count))")
        }
    }

    // MARK: Chat-Ansicht (Chat-Modus mit eigenem Prozess, hier ohne Prozess)
    func assistent(_ id: String, _ bloecke: [[String: Any]], parent: String? = nil) -> String {
        z(["type": "assistant", "message": ["id": id, "model": "claude-haiku-5-5", "content": bloecke], "parent_tool_use_id": parent as Any? ?? NSNull(), "session_id": "s1"])
    }
    func ergebnis(_ id: String, _ inhalt: Any, parent: String? = nil) -> String {
        z(["type": "user", "message": ["role": "user", "content": [["type": "tool_result", "tool_use_id": id, "content": inhalt]]], "parent_tool_use_id": parent as Any? ?? NSNull()])
    }
    let cm = ChatModell(ordner: "/tmp/beispiel", name: "Beispiel-Session", starten: false)
    for l in [
        z(["type": "system", "subtype": "init", "session_id": "s1", "model": "claude-haiku-5-5", "permissionMode": "default"]),
        assistent("c1", [["type": "text", "text": "Ich **liste** den Ordner."]]),
        assistent("c2", [["type": "tool_use", "id": "toolu_A", "name": "Agent", "input": ["description": "Ordner auflisten", "subagent_type": "general-purpose", "prompt": "ls"]]]),
        assistent("c3", [["type": "tool_use", "id": "toolu_S", "name": "Bash", "input": ["command": "ls /tmp/beispiel", "description": "Liste"]]], parent: "toolu_A"),
        ergebnis("toolu_S", "a.txt\nb.txt", parent: "toolu_A"),
        ergebnis("toolu_A", [["type": "text", "text": "Zwei Dateien"]]),
        assistent("c4", [["type": "text", "text": "Fertig: zwei Dateien gefunden."]]),
        z(["type": "result", "subtype": "success", "is_error": false, "result": "fertig"]),
    ] { cm.einspielen(l) }
    let ch = NSHostingView(rootView: ChatSitzungAnsicht(cm))
    ch.frame = NSRect(x: 0, y: 0, width: 900, height: 600)
    fenster.contentView = ch
    ch.layoutSubtreeIfNeeded()
    if let f = suchen(ch) {
        ok(f.text.string.contains("Fertig: zwei Dateien gefunden."), "Chat-Ansicht: Inhalt beim ersten Anzeigen sofort da")
        markieren(f, von: "Ich liste", bis: "Fertig: zwei Dateien gefunden.")
        let erwartet = "Ich liste den Ordner.\n\nOrdner auflisten\ngeneral-purpose\n\nFertig: zwei Dateien gefunden."
        ok(kopiert(f) == erwartet, "Chat-Ansicht: Klartext über 3 Einträge, ist:\n\(kopiert(f))\nerwartet:\n\(erwartet)")
        f.text.setSelectedRange(NSRange(location: 0, length: 0))
        if let p = f.aktionsPunkt("umschalten:chat-sitzung/") {
            ziehen(f, von: p, nach: p)
            RunLoop.main.run(until: Date().addingTimeInterval(0.05))
            ch.layoutSubtreeIfNeeded()
            ok(f.text.string.contains("ls /tmp/beispiel") && f.text.string.contains("Zwei Dateien"), "Chat-Ansicht: Klick auf den Pfeil klappt den Subagenten auf")
        } else { ok(false, "Chat-Ansicht: Pfeil am Subagenten fehlt") }
        if let bild = ProcessInfo.processInfo.environment["MARKIEREN_BILD"], let rep = ch.bitmapImageRepForCachingDisplay(in: ch.bounds) {
            ch.cacheDisplay(in: ch.bounds, to: rep)
            try? rep.representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: bild + "/markieren-chat-ansicht.png"))
        }
    } else { ok(false, "Chat-Ansicht: keine Textfläche") }
    fenster.contentView = host

    if let bild = ProcessInfo.processInfo.environment["MARKIEREN_BILD"] {
        // Bild mit Markierung über mehrere Einträge (nur auf Wunsch, nicht in docs/bilder).
        r.waehlen(.chat)
        host.layoutSubtreeIfNeeded()
        if let f = flaeche() {
            markieren(f, von: a, bis: c)
            f.text.scrollRangeToVisible(f.text.selectedRange())
            if let rep = host.bitmapImageRepForCachingDisplay(in: host.bounds) {
                host.cacheDisplay(in: host.bounds, to: rep)
                try? rep.representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: bild + "/markieren-chat.png"))
            }
        }
    }
    fenster.close()
    wache.cancel()
    print("Selbsttest Markieren \(geprueft - fehler)/\(geprueft) \(fehler == 0 ? "grün" : "ROT")")
    if fehler > 0 { exit(1) }
}
