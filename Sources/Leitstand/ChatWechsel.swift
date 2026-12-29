import AppKit
import SwiftUI
import SwiftTerm
import Kern

// Chat-Ansicht je Session (zweite, optionale Ansicht): Umschalten Terminal <-> Chat, Einbau ins Fenster.
// Die Logik liegt hier, in main.swift hängen nur kurze Aufrufe. Bei ausgeschalteter Einstellung entsteht nie ein Chat:
// alle Stellen in main.swift hängen an `chat != nil`.
// Chat-Sessions haben dieselbe Reiterleiste wie Terminal-Sessions (Regeln in Kern/ChatReiter.swift): Chat zeigt den Chat,
// Befehle, Agents und Log die Listen aus dem Verlauf (reiterInhalt, Mitschrift über tick()), Terminal holt die Session ins Terminal.
extension Fenster {
    // Der Chat der gezeigten Session, sonst nil (= Terminal-Weg).
    var chat: ChatModell? { aktuell.flatMap { chats[$0] } }
    // Eingabe der gezeigten Session: im Chat die eigene, sonst die des Terminals.
    var aktiveEingabe: EingabeZustand { chat?.eingabe ?? eingabe }

    // Aus Fenster.init: Fläche für die Chat-Ansichten, zwischen Reiterleiste und Fensterrand, links vom Panel.
    func chatEinhaengen(rechts: NSView) {
        chatHalter.translatesAutoresizingMaskIntoConstraints = false
        chatHalter.wantsLayer = true
        chatHalter.isHidden = true
        inhalt.addSubview(chatHalter)
        NSLayoutConstraint.activate([
            chatHalter.topAnchor.constraint(equalTo: reiterLeiste.bottomAnchor),
            chatHalter.leadingAnchor.constraint(equalTo: inhalt.leadingAnchor),
            chatHalter.trailingAnchor.constraint(equalTo: rechts.leadingAnchor),
            chatHalter.bottomAnchor.constraint(equalTo: inhalt.bottomAnchor),
        ])
        sessionViews.append(chatHalter)
    }

    // Aus anordnen(): true = Chat-Session, false = Terminal-Weg (Chat-Fläche aus). In der Chat-Session bleibt die Reiterleiste,
    // darunter der Chat (Reiter Chat, Terminal bis zum Wechsel) oder die Liste aus dem Verlauf bis zum Fensterrand. Terminal-Teile aus.
    func chatAnordnen() -> Bool {
        guard let k = aktuell, chats[k] != nil else {
            if !chatHalter.isHidden { chatHalter.isHidden = true }
            return false
        }
        for (key, v) in chatViews where v.isHidden != (key != k) { v.isHidden = key != k }
        let terminalTeile: [NSView] = [terminalHalter, eingabeView, fussDecke]
        for v in terminalTeile where !v.isHidden { v.isHidden = true }
        let liste = !ChatReiter.zeigtChat(reiter.aktiv)
        if reiterInhalt.isHidden == liste { reiterInhalt.isHidden = !liste }
        if !inhaltUnten[1].isActive {
            NSLayoutConstraint.deactivate(inhaltUnten)
            inhaltUnten[1].isActive = true
        }
        if chatHalter.isHidden != liste { chatHalter.isHidden = liste }
        return true
    }

    // Aus zeigeSession: Ansicht der Session in der Kopfleiste setzen und den Entwurf in den Chat laden.
    func chatZeigen(_ key: String) {
        sitzung.ansicht = chats[key] != nil ? "chat" : "terminal"
        guard let c = chats[key] else { return }
        // Reiter Terminal holt eine Chat-Session ins Terminal: eine Chat-Session öffnet deshalb nie in diesem Reiter.
        if reiter.aktiv == .terminal { reiter.waehlen(.chat) }
        c.eingabe.setzen(projekte.entwuerfe[key] ?? "")
        if let b = projekte.entwurfBilder[key] { c.eingabe.bilderLaden(b.pfade, zaehler: b.zaehler) } else { c.eingabe.bilderLeeren() }
        c.kopf(in: sitzung)
    }

    // Aus aktion(_:). true = behandelt. Im Chat gehen /model und /effort als Text an Claude, der Modus ist nur Anzeige.
    func chatAktion(_ art: String, _ wert: String) -> Bool {
        switch art {
        case "ansicht":
            if wert == "chat" { zuChat() } else { zuTerminal() }
            return true
        case "modell", "effort":
            guard let c = chat else { return false }
            c.befehl("/\(art) \(wert)")
            return true
        case "modus":
            return chat != nil
        default:
            return false
        }
    }

    // MARK: Chat anlegen

    // start: Flags nur für den ersten Start (Sterne), nicht beim Neustart nach einem Absturz (--resume).
    @discardableResult
    func chatAnlegen(key: String, ordner o: String, name: String, resume: String?, starten: Bool = true, start: [String] = [], zusatz: [String] = [], mitschnitt: String? = nil) -> ChatModell {
        let m = ChatModell(ordner: o, resume: resume, name: name, starten: starten, start: start, zusatz: zusatz, fenster: sitzung.fenster, mitschnitt: mitschnitt)
        m.eingabe.befehle = Befehle.fuer(o)
        m.eingabe.zurueck = { [weak self] in self?.zurProjekt() }
        m.eingabe.panel = { [weak self] in self?.sitzung.panelJSON() }
        m.eingabe.panelGesendet = { [weak self] in self?.sitzung.alleGesendet() }
        let v = Huelle(rootView: ChatSitzungAnsicht(m, mitKopf: false))
        v.sizingOptions = []
        v.translatesAutoresizingMaskIntoConstraints = false
        v.isHidden = true
        chatHalter.addSubview(v)
        NSLayoutConstraint.activate([
            v.topAnchor.constraint(equalTo: chatHalter.topAnchor),
            v.bottomAnchor.constraint(equalTo: chatHalter.bottomAnchor),
            v.leadingAnchor.constraint(equalTo: chatHalter.leadingAnchor),
            v.trailingAnchor.constraint(equalTo: chatHalter.trailingAnchor),
        ])
        chats[key] = m
        chatViews[key] = v
        chatStart[key] = chatStart[key] ?? Date().timeIntervalSince1970
        ordner[key] = o
        titel[key] = name
        return m
    }

    // Neue Session direkt als Chat: eigener Prozess mit fester Session-ID, ohne Terminal und ohne Hintergrund-Session.
    func chatNeu(ordner o: String, gruppe: String?, name: String?) {
        let id = UUID().uuidString.lowercased()
        let anzeige = name ?? Projekte.name(o)
        if let g = gruppe { projekte.legen(id, inGruppe: g, pfad: o, umbenennen: false) }
        if let n = name { projekte.namen[id] = n }
        chatAnlegen(key: id, ordner: o, name: anzeige, resume: nil, start: StandardStart.neu(StandardSterne.shared.stand, ordner: o),
                    zusatz: ["--session-id", id] + (name.map { ["--name", $0] } ?? []))
        zeigeSession(id)
        App.sofortAbfragen()
    }

    // Offene Chats als Sessions für die Übersicht (Aktiv, Projektliste).
    func chatSessions() -> [AgentSession] {
        chats.map { key, m in
            AgentSession(id: key, kurz: String(key.prefix(8)), name: titel[key] ?? "", cwd: ordner[key] ?? m.ordner, kind: "interactive",
                         state: m.dialog.dialog != nil ? "blocked" : (m.arbeitet ? "working" : "idle"), startedAt: chatStart[key] ?? Date().timeIntervalSince1970,
                         fragt: m.dialog.dialog != nil)
        }
    }

    func chatEntfernen(_ key: String) {
        chats[key] = nil
        chatViews[key]?.removeFromSuperview()
        chatViews[key] = nil
    }

    // MARK: Terminal -> Chat (F5)

    // Jeder Schritt erst nach dem vorigen. Es laufen nie zwei Prozesse auf derselben Session-ID.
    func zuChat() {
        guard inSession, let key = aktuell, chats[key] == nil, !sitzung.laeuft,
              let t = terminals[key], let o = ordner[key] else { return NSSound.beep() }
        let s = projekte.sessions.first { $0.id == key }
        let istBG = s?.kind == "background"
        let kurz = s?.kurz ?? String(key.prefix(8))
        let name = s?.name.isEmpty == false ? s!.name : (sitzung.name.isEmpty ? (titel[key] ?? "") : sitzung.name)
        let befehl = istBG ? "attach \(q(kurz))" : "--resume \(q(key))"
        entwurfSichern()
        // Terminal aus der Liste nehmen: so springt processTerminated nicht in die Übersicht.
        terminals[key] = nil
        t.terminate()
        let zurueck: () -> Void = { [weak self] in
            // Abbruch: Terminal wieder zeigen (läuft der Prozess noch) oder neu anhängen.
            guard let self else { return }
            NSSound.beep()
            if t.process.running {
                self.terminals[key] = t
            } else {
                t.removeFromSuperview()
                self.starten(key: key, ordner: o, befehl: befehl)
                self.titel[key] = name
            }
            self.zeigeSession(key)
        }
        // 3. Auf das Ende des Terminal-Kindprozesses warten (höchstens 10 s).
        chatWarten(bis: Date().addingTimeInterval(10), bedingung: { !t.process.running }) { [weak self] ok in
            guard let self else { return }
            guard ok else { return zurueck() }
            t.removeFromSuperview()
            guard istBG else { return self.chatStarten(key: key, ordner: o, name: name) }
            // 4. Hintergrund-Session anhalten und warten, bis sie nicht mehr läuft.
            DispatchQueue.global(qos: .userInitiated).async {
                _ = ClaudeAufruf.ausfuehren(["stop", kurz])
                var frei = false
                for _ in 0..<50 {
                    if !AgentSession.lesen(ClaudeAufruf.ausfuehren(["agents", "--json"])).contains(where: { $0.id == key }) { frei = true; break }
                    Thread.sleep(forTimeInterval: 0.2)
                }
                DispatchQueue.main.async {
                    MainActor.assumeIsolated {
                        if frei { self.chatStarten(key: key, ordner: o, name: name) } else {
                            NSSound.beep()
                            self.starten(key: key, ordner: o, befehl: befehl)
                            self.titel[key] = name
                            self.zeigeSession(key)
                        }
                    }
                }
            }
        }
    }

    // 5. Chat-Prozess mit --resume, Ansicht umschalten. Vorher Prüfung auf einen zweiten Prozess (auf eine Waise wird gewartet).
    // Den eigenen Titel als --name und das Verwerfen alter Befehle macht ChatProtokoll für jeden Chat-Start mit --resume.
    func chatStarten(key: String, ordner o: String, name: String) {
        ohneDoppel(key, abbruch: { [weak self] in self?.zurProjekt() }) { [weak self] _ in
            guard let self else { return }
            self.chatAnlegen(key: key, ordner: o, name: name, resume: key)
            self.zeigeSession(key)
            App.sofortAbfragen()
        }
    }

    // Alle 0,2 s im Main-Thread prüfen.
    func chatWarten(bis frist: Date, bedingung: @escaping () -> Bool, danach: @escaping (Bool) -> Void) {
        if bedingung() { return danach(true) }
        if Date() > frist { return danach(false) }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.2) { [weak self] in
            MainActor.assumeIsolated { self?.chatWarten(bis: frist, bedingung: bedingung, danach: danach) ?? danach(false) }
        }
    }

    // MARK: Chat -> Terminal (F5, Reiter Terminal)

    // Aus reiterGewechselt: Reiter Terminal holt die Chat-Session ins Terminal. Arbeitet Claude, erst nach dem Ende der Antwort
    // (terminalAbwarten), bis dahin bleibt der Chat mit Stopp-Knopf und Berechtigungskarte stehen. Jeder andere Reiter hebt das auf.
    func chatReiterGewechselt() {
        guard inSession, let k = aktuell, let m = chats[k] else { return }
        switch terminalWechsel.gewaehlt(reiter.aktiv, session: k, arbeitet: m.arbeitet) {
        case .jetzt: zuTerminal()
        case .warten: terminalAbwarten()
        case .nichts: break
        }
    }

    // Wartender Wechsel: alle 0,2 s prüfen. Erst wenn Claude frei ist (Antwort und eingereihte Nachrichten fertig), sonst bräche
    // das Schließen des Chat-Prozesses die Antwort ab. Andere Session, Übersicht oder anderer Reiter: kein Wechsel.
    func terminalAbwarten() {
        let gezeigt = inSession ? aktuell : nil
        switch terminalWechsel.pruefen(gezeigt: gezeigt, reiter: reiter.aktiv, arbeitet: gezeigt.flatMap { chats[$0] }?.arbeitet) {
        case .jetzt: zuTerminal()
        case .warten:
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.2) { [weak self] in MainActor.assumeIsolated { self?.terminalAbwarten() } }
        case .nichts: break
        }
    }

    // Aus tastaturZurueck: im Reiter Chat ins Eingabefeld des Chats. Befehle, Agents und Log haben kein Feld:
    // dann hält niemand die Tastatur, sonst landete Getipptes unsichtbar im ausgeblendeten Chat.
    func chatTastatur() {
        guard let c = chat else { return }
        if ChatReiter.zeigtChat(reiter.aktiv) { c.eingabe.fokus() } else { fenster.makeFirstResponder(nil) }
    }

    // Start nach dem Schließen des Chats: unter derselben ID im Hintergrund weiter (claude --bg --resume mit dem eigenen Titel), dann attach.
    // Austauschbar für den Probemodus (LEITSTAND_CHATREITER): dort meldet er nur den Aufruf.
    static var terminalStart: (Fenster, _ key: String, _ ordner: String, _ name: String) -> Void = { f, key, o, name in
        f.weiterfuehren(key, cwd: o, titel: name, abbruch: { [weak f] in f?.zurProjekt() })
    }

    func zuTerminal() {
        guard inSession, let key = aktuell, let m = chats[key], !m.arbeitet else { return NSSound.beep() }
        // Erst das Vertrauen, dann den Chat schließen: das Terminal startet per claude --bg, das bricht ohne Vertrauen ab.
        // Der Chat war dann schon zu und die Session verschwand. „Nein“ lässt den Chat stehen.
        mitVertrauen(ordner[key] ?? m.ordner, abbruch: { [weak self] in self?.reiter.waehlen(.chat) }) { [weak self] in
            guard let self, self.inSession, self.aktuell == key else { return }
            self.zuTerminalWechseln(key)
        }
    }

    private func zuTerminalWechseln(_ key: String) {
        guard let m = chats[key], !m.arbeitet else { reiter.waehlen(.chat); return NSSound.beep() }
        entwurfSichern()
        let o = ordner[key] ?? m.ordner
        let name = titel[key] ?? sitzung.name
        let weiter: () -> Void = { [weak self] in
            guard let self else { return }
            self.chatEntfernen(key)
            self.sitzung.ansicht = "terminal"
            self.anordnen()
            // Derselbe Entwurf liegt in projekte.entwuerfe.
            Fenster.terminalStart(self, key, o, name)
        }
        if m.beendet { return weiter() }
        m.ende = { _, _ in DispatchQueue.main.async { MainActor.assumeIsolated { weiter() } } }
        m.schliessen()
    }

    // Fenster zu, App läuft weiter: Ende nach Frist reicht. Endet die App, entscheidet applicationWillTerminate nach der Einstellung
    // „Cmd+Q beendet Chats“ (Kindprozesse.appEnde). Bei „aus“ tötet auch die Frist hier nichts mehr nachträglich.
    func chatsSchliessen() { for c in chats.values { c.schliessen(frist: 1) } }

    // MARK: Probe (ohne Fokus, ohne Fenster)

    // LEITSTAND_START=chat: Chat im Startordner. LEITSTAND_CHATREPLAY=<datei> spielt Zeilen ein statt claude zu starten.
    // LEITSTAND_CHATSENDEN=<text> schickt nach 2 s eine Nachricht. LEITSTAND_TESTMODELL=1: haiku.
    func chatTest(ordner o: String) {
        let env = ProcessInfo.processInfo.environment
        let resume = env["LEITSTAND_CHATRESUME"]
        let key = resume ?? "probe-chat"
        let replay = env["LEITSTAND_CHATREPLAY"]
        // Testschalter gelten auch beim Neustart (zusatz). Ohne Testschalter bekommt ein neuer Probe-Chat die Sterne wie jede neue Session.
        let zusatz = StandardStart.flags(StandardStart.Stand(), umgebung: env)
        let start = resume == nil && zusatz.isEmpty ? StandardStart.neu(StandardSterne.shared.stand, ordner: o, umgebung: env) : []
        let m = chatAnlegen(key: key, ordner: o, name: env["LEITSTAND_NAME"] ?? "Probe-Chat", resume: resume, starten: replay == nil,
                            start: start, zusatz: zusatz, mitschnitt: env["LEITSTAND_CHATMITSCHNITT"])
        if let r = replay, let ereignisse = try? ChatProtokoll.wiedergabe(r) {
            for e in ereignisse { m.einspielen(e) }
        }
        zeigeSession(key)
        if let v = env["LEITSTAND_CHATVERLAUF"] { verlaufVorschau(v, sitzung: key) }
        if let s = env["LEITSTAND_CHATREITER"] { reiterTest(s.split(separator: ",").map(String.init), m, bild: env["LEITSTAND_PROBE"]) }
        if let t = env["LEITSTAND_CHATSENDEN"] {
            DispatchQueue.main.asyncAfter(deadline: .now() + 2) { MainActor.assumeIsolated { m.befehl(t) } }
        }
        // LEITSTAND_CHATUNTERBRECHEN=<sek>: nach so vielen Sekunden Stopp-Knopf drücken (Unterbrechen).
        if let sek = env["LEITSTAND_CHATUNTERBRECHEN"].flatMap(Double.init) {
            DispatchQueue.main.asyncAfter(deadline: .now() + sek) {
                MainActor.assumeIsolated { print("chat-unterbrechen: arbeitet=\(m.arbeitet)"); m.unterbrechen() }
            }
        }
        // LEITSTAND_CHATANTWORT=<nr>: die erste Berechtigungskarte nach 3 s Standzeit mit dieser Option beantworten (Nummer 1 = Ja).
        if let nr = env["LEITSTAND_CHATANTWORT"].flatMap(Int.init) {
            var beantwortet = 0
            for sek in stride(from: 3.0, to: 60.0, by: 0.5) {
                DispatchQueue.main.asyncAfter(deadline: .now() + sek) {
                    MainActor.assumeIsolated {
                        guard let d = m.dialog.dialog else { return }
                        if beantwortet == 0 { print("chat-karte: titel=[\(d.titel)] optionen=\(d.optionen.map(\.text))") }
                        guard Int(sek * 2) % 6 == 0, nr >= 1, nr <= d.optionen.count else { return }
                        beantwortet += 1
                        print("chat-karte: antwort \(beantwortet) = \(d.optionen[nr - 1].text)")
                        m.dialog.waehlen(d.optionen[nr - 1])
                    }
                }
            }
        }
    }

    // LEITSTAND_CHATVERLAUF=<jsonl>: Befehle, Log und Agents aus dieser Datei statt aus ~/.claude/projects (erfundener Verlauf),
    // Subagenten aus <datei ohne .jsonl>/subagents/agent-<id>.jsonl (+ .meta.json). Der Takt findet zur Probe-ID keine Datei: die Vorschau bleibt.
    func verlaufVorschau(_ pfad: String, sitzung key: String) {
        let d = MitschriftDatei(pfad: pfad)
        _ = d.nachladen()
        let ordner = (pfad as NSString).deletingPathExtension + "/subagents"
        var agents: [AgentInfo] = []
        for n in ((try? FileManager.default.contentsOfDirectory(atPath: ordner)) ?? []).sorted() where n.hasPrefix("agent-") && n.hasSuffix(".jsonl") {
            let a = MitschriftDatei(pfad: "\(ordner)/\(n)", nebenlinie: true)
            _ = a.nachladen()
            let id = String(n.dropFirst(6).dropLast(6))
            let meta = FileManager.default.contents(atPath: "\(ordner)/agent-\(id).meta.json")
                .flatMap { (try? JSONSerialization.jsonObject(with: $0)) as? [String: Any] } ?? [:]
            agents.append(AgentInfo(id: id, meta: meta, leser: a.leser, geaendert: Date()))
        }
        mitschrift.vorschau(d.leser, agents: agents, sitzung: key)
    }

    // LEITSTAND_CHATREITER=befehle,log,agents,chat,terminal,ende: alle 1,2 s ein Reiter wie per Klick, „ende“ spielt das Ende der Antwort ein.
    // Je Schritt eine Zeile „chat-reiter …“ und ein Bild <probe>-<nr>-<schritt>.png. Der Wechsel ins Terminal startet nichts.
    func reiterTest(_ schritte: [String], _ m: ChatModell, bild: String?) {
        Fenster.terminalStart = { f, key, o, name in
            print("chat-reiter: terminal-start key=\(key) ordner=\(o) name=\(name) chats=\(f.chats.count) reiter=\(f.reiter.aktiv.rawValue)")
        }
        for (i, s) in schritte.enumerated() {
            DispatchQueue.main.asyncAfter(deadline: .now() + 1.5 + 1.2 * Double(i)) { [weak self] in
                MainActor.assumeIsolated {
                    guard let self else { return }
                    if s == "ende" { m.einspielen(#"{"type":"result","subtype":"success","is_error":false,"result":"fertig"}"#) }
                    else if let r = Reiter(rawValue: s) { self.reiter.waehlen(r) }
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.7) { [weak self] in
                        MainActor.assumeIsolated { self?.reiterStand(i + 1, s, bild: bild) }
                    }
                }
            }
        }
    }

    func reiterStand(_ i: Int, _ s: String, bild: String?) {
        let mi = mitschrift
        inhalt.layoutSubtreeIfNeeded()
        print("chat-reiter \(i) \(s): reiter=\(reiter.aktiv.rawValue) leiste=\(!reiterLeiste.isHidden) chat=\(!chatHalter.isHidden) liste=\(!reiterInhalt.isHidden)"
              + " terminal=\(!terminalHalter.isHidden) chats=\(chats.count) arbeitet=\(chat.map { "\($0.arbeitet)" } ?? "-")"
              + " vorgemerkt=\(terminalWechsel.vorgemerkt ?? "-") chatFokus=\(chat?.eingabe.hatFokus ?? false)"
              + " leisteUnten=\(reiterLeiste.frame.minY) chatOben=\(chatHalter.frame.maxY) listeOben=\(reiterInhalt.frame.maxY) listeUnten=\(reiterInhalt.frame.minY)"
              + " mitschrift=\(mi.sitzungID) befehle=\(mi.befehle.count) log=\(mi.log.count) agents=\(mi.agents.count)")
        guard let b = bild, let v = fenster.contentView, let rep = v.bitmapImageRepForCachingDisplay(in: v.bounds) else { return }
        v.cacheDisplay(in: v.bounds, to: rep)
        try? rep.representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: (b as NSString).deletingPathExtension + "-\(i)-\(s).png"))
    }
}
