import AppKit
import SwiftUI
import SwiftTerm
import Kern

// The Orchestrator: eigenes Terminal-Programm für Claude Code.
// Start = Projekt-Übersicht (Karten je Ordner). Im Projekt die Sessions. Eine Session = Kopfleiste + echtes Claude Code
// im Terminal links, Panel mit den 6 Blöcken und Zeitblöcke rechts.
//
// Aufruf: TheOrchestrator [ordner] [--resume <session-id>]

// Fensterinhalt als Ablage: Bilder und Dateien, die irgendwo auf die Session gezogen werden, landen im Eingabefeld.
final class AblageFlaeche: NSView {
    var annehmen: () -> Bool = { false }
    var ablegen: (NSPasteboard) -> Bool = { _ in false }

    override func draggingEntered(_ s: NSDraggingInfo) -> NSDragOperation {
        annehmen() && EingabeZustand.hatAblage(s.draggingPasteboard) ? .copy : []
    }
    override func draggingUpdated(_ s: NSDraggingInfo) -> NSDragOperation { draggingEntered(s) }
    override func performDragOperation(_ s: NSDraggingInfo) -> Bool { annehmen() && ablegen(s.draggingPasteboard) }
}

// Terminal, das bei aktivem Eingabefeld keinen Text annimmt: Tippen, Diktat (insertText) und Einfügen gehen ins Eingabefeld.
// Unsere eigenen Sendungen laufen über send(txt:) und sind davon nicht betroffen.
final class OrchesterTerminal: LocalProcessTerminalView {
    var gesperrt: () -> Bool = { false }
    var textUmleiten: (String) -> Void = { _ in }
    var einfuegenUmleiten: () -> Void = {}

    override func insertText(_ string: Any, replacementRange: NSRange) {
        guard gesperrt() else { return super.insertText(string, replacementRange: replacementRange) }
        let t = (string as? NSAttributedString)?.string ?? (string as? String) ?? ""
        if !t.isEmpty { textUmleiten(t) }
    }

    override func paste(_ sender: Any) {
        if gesperrt() { einfuegenUmleiten() } else { super.paste(sender) }
    }
}

@MainActor
final class Fenster: NSObject, NSWindowDelegate, LocalProcessTerminalViewDelegate {
    let sitzung: Sitzung
    let projekte: Projekte
    let fenster: NSWindow
    let inhalt = AblageFlaeche()
    let terminalHalter = NSView()
    var uebersicht: NSView!
    var sessionViews: [NSView] = []
    var uebersichtRand: [NSLayoutConstraint] = []
    let fussDecke = NSView()
    var fussHoehe: NSLayoutConstraint!
    // Eigenes Eingabefeld über Claudes Eingabezeile. Mindesthöhe = Höhe von Claudes Eingabebereich.
    let eingabe = EingabeZustand()
    var eingabeView: NSView!
    var eingabeMin: NSLayoutConstraint!
    var tastenWaechter: Any?

    // Ein Terminal je geöffneter Session. Beim Wechsel zur Übersicht laufen sie weiter.
    var terminals: [String: LocalProcessTerminalView] = [:]
    var titel: [String: String] = [:]
    var ordner: [String: String] = [:]
    var aktuell: String? = nil
    var takt: Timer?
    var fussTakt: Timer?
    var beobachter: NSObjectProtocol?
    var klickWaechter: Any?
    var sekunde = 0
    var befehleStand: Date? = nil
    var fehltSeit = 0   // so viele Prüfungen in Folge ohne Claudes Eingabezeile

    var terminal: LocalProcessTerminalView? { aktuell.flatMap { terminals[$0] } }

    init(projekte: Projekte) {
        self.projekte = projekte
        sitzung = Sitzung(fenster: UUID().uuidString.lowercased(), ordner: "", sessionID: "")
        fenster = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 1500, height: 900),
            styleMask: [.titled, .closable, .miniaturizable, .resizable],
            backing: .buffered, defer: false)
        fenster.title = "The Orchestrator"
        fenster.tabbingMode = .preferred
        fenster.tabbingIdentifier = "the-orchestrator"
        fenster.isReleasedWhenClosed = false
        fenster.appearance = NSAppearance(named: .aqua)
        fenster.minSize = NSSize(width: 900, height: 500)
        super.init()

        let kopf = NSHostingView(rootView: KopfLeiste(sitzung))
        let rechts = NSHostingView(rootView: RechteSpalte(sitzung, projekte))
        uebersicht = NSHostingView(rootView: UebersichtAnsicht(projekte))
        for v in [kopf, terminalHalter, rechts, fussDecke] as [NSView] {
            v.translatesAutoresizingMaskIntoConstraints = false
            inhalt.addSubview(v)
        }
        eingabeView = NSHostingView(rootView: EingabeAnsicht(eingabe))
        eingabeView.translatesAutoresizingMaskIntoConstraints = false
        eingabeView.isHidden = true
        inhalt.addSubview(eingabeView)
        eingabeMin = eingabeView.heightAnchor.constraint(greaterThanOrEqualToConstant: 60)
        let klein = eingabeView.heightAnchor.constraint(equalToConstant: 0)
        klein.priority = .init(200)
        NSLayoutConstraint.activate([
            eingabeView.leadingAnchor.constraint(equalTo: inhalt.leadingAnchor),
            eingabeView.trailingAnchor.constraint(equalTo: rechts.leadingAnchor),
            eingabeView.bottomAnchor.constraint(equalTo: inhalt.bottomAnchor),
            eingabeView.topAnchor.constraint(greaterThanOrEqualTo: terminalHalter.topAnchor, constant: 60),
            eingabeMin, klein,
        ])
        eingabe.senden = { [weak self] text in self?.senden(text) }
        eingabe.taste = { [weak self] folge in self?.terminal?.send(txt: folge) }
        eingabe.zurueck = { [weak self] in self?.zurProjekt() }
        eingabe.panel = { [weak self] in self?.sitzung.panelJSON() }
        eingabe.panelGesendet = { [weak self] in self?.sitzung.alleGesendet() }
        inhalt.registerForDraggedTypes([.fileURL, .png, .tiff])
        inhalt.annehmen = { [weak self] in self.map { $0.inSession && !$0.eingabeView.isHidden } ?? false }
        inhalt.ablegen = { [weak self] pb in self?.eingabe.ablegen(pb) ?? false }
        sessionViews = [kopf, terminalHalter, rechts]
        uebersicht.translatesAutoresizingMaskIntoConstraints = false
        // Deckt die Zeile unter der Eingabe ab (Vim-Modus, Berechtigungsmodus): das steht schon in der Kopfleiste.
        fussDecke.wantsLayer = true
        fussDecke.layer?.backgroundColor = NSColor.white.cgColor
        fussDecke.isHidden = true
        fussHoehe = fussDecke.heightAnchor.constraint(equalToConstant: 24)
        NSLayoutConstraint.activate([
            rechts.topAnchor.constraint(equalTo: inhalt.topAnchor),
            rechts.bottomAnchor.constraint(equalTo: inhalt.bottomAnchor),
            rechts.trailingAnchor.constraint(equalTo: inhalt.trailingAnchor),
            // Panel = 30 % der Fensterbreite, zwischen 340 und 640 Punkt.
            rechts.widthAnchor.constraint(greaterThanOrEqualToConstant: 340),
            rechts.widthAnchor.constraint(lessThanOrEqualToConstant: 640),
            {
                let c = rechts.widthAnchor.constraint(equalTo: inhalt.widthAnchor, multiplier: 0.3)
                c.priority = .defaultHigh
                return c
            }(),
            kopf.topAnchor.constraint(equalTo: inhalt.topAnchor),
            kopf.leadingAnchor.constraint(equalTo: inhalt.leadingAnchor),
            kopf.trailingAnchor.constraint(equalTo: rechts.leadingAnchor),
            kopf.heightAnchor.constraint(equalToConstant: 48),
            terminalHalter.topAnchor.constraint(equalTo: kopf.bottomAnchor, constant: 4),
            terminalHalter.leadingAnchor.constraint(equalTo: inhalt.leadingAnchor, constant: 6),
            terminalHalter.trailingAnchor.constraint(equalTo: rechts.leadingAnchor),
            terminalHalter.bottomAnchor.constraint(equalTo: inhalt.bottomAnchor),
            fussDecke.leadingAnchor.constraint(equalTo: inhalt.leadingAnchor),
            fussDecke.trailingAnchor.constraint(equalTo: rechts.leadingAnchor),
            fussDecke.bottomAnchor.constraint(equalTo: inhalt.bottomAnchor),
            fussHoehe,
        ])
        uebersichtEinhaengen(true)
        inhalt.wantsLayer = true
        inhalt.layer?.backgroundColor = NSColor.white.cgColor
        fenster.contentView = inhalt
        fenster.delegate = self

        sitzung.aktion = { [weak self] was in self?.aktion(was) }

        // Enter im Antwortfeld gibt die Tastatur zurück ans Terminal.
        beobachter = NotificationCenter.default.addObserver(
            forName: .leitstandFokusTerminal, object: fenster, queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let s = self else { return }
                s.sitzung.wahl = nil
                s.tastaturZurueck()
            }
        }

        // Ein Klick ins Terminal gibt ihm immer die Tastatur zurück, auch aus einem Antwortfeld heraus.
        klickWaechter = NSEvent.addLocalMonitorForEvents(matching: [.leftMouseDown]) { [weak self] e in
            MainActor.assumeIsolated {
                guard let s = self, e.window === s.fenster, s.inSession, let t = s.terminal else { return }
                let ort = t.convert(e.locationInWindow, from: nil)
                if t.bounds.contains(ort), s.fenster.firstResponder !== t {
                    s.sitzung.wahl = nil
                    s.fenster.makeFirstResponder(t)
                }
            }
            return e
        }
        // Wird getippt, während das Terminal den Fokus hat (nach dem Markieren), landet die Taste im eigenen Eingabefeld.
        // So bleibt Kopieren aus dem Terminal möglich, und Claudes eigene Eingabezeile bekommt nie Tasten.
        tastenWaechter = NSEvent.addLocalMonitorForEvents(matching: [.keyDown]) { [weak self] e in
            MainActor.assumeIsolated {
                guard let s = self, e.window === s.fenster, s.inSession, !s.eingabeView.isHidden,
                      let t = s.terminal, s.fenster.firstResponder === t else { return e }
                let cmd = e.modifierFlags.contains(.command)
                if cmd, e.charactersIgnoringModifiers == "v" {
                    s.eingabe.einfuegen()
                    return nil
                }
                if cmd { return e }
                s.eingabe.tasteWeiter(e)
                return nil
            }
        }
        takt = Timer.scheduledTimer(withTimeInterval: 1, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.tick() }
        }
        fussTakt = Timer.scheduledTimer(withTimeInterval: 0.25, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.fussPruefen() }
        }
    }

    var inSession: Bool { uebersicht.superview == nil }

    // Die Übersicht hängt nur im Fenster, solange sie zu sehen ist. Eine nur ausgeblendete SwiftUI-Ansicht
    // fing weiter alle Klicks ab (Bug 09.12.: nach dem Öffnen einer Session reagierten Kopfleiste, Panel und Terminal nicht).
    // Die Session-Ansichten sind in der Übersicht ausgeblendet: so bekommt dort kein verdeckter Knopf den Tastaturfokus.
    func uebersichtEinhaengen(_ an: Bool) {
        if an, uebersicht.superview == nil {
            inhalt.addSubview(uebersicht)
            uebersichtRand = [
                uebersicht.topAnchor.constraint(equalTo: inhalt.topAnchor),
                uebersicht.bottomAnchor.constraint(equalTo: inhalt.bottomAnchor),
                uebersicht.leadingAnchor.constraint(equalTo: inhalt.leadingAnchor),
                uebersicht.trailingAnchor.constraint(equalTo: inhalt.trailingAnchor),
            ]
            NSLayoutConstraint.activate(uebersichtRand)
        } else if !an, uebersicht.superview != nil {
            NSLayoutConstraint.deactivate(uebersichtRand)
            uebersicht.removeFromSuperview()
        }
        for v in sessionViews { v.isHidden = an }
        if an {
            fussDecke.isHidden = true
            eingabeView.isHidden = true
        }
    }

    func tick() {
        sekunde += 1
        projekte.ziehenAufraeumen()
        guard inSession, aktuell != nil else { return }
        if sekunde % 5 == 1 {
            sitzung.markieren()
            sessionAbgleichen()
        }
        sitzung.laden()
        let bp = "\(Sitzung.basis)/\(sitzung.sessionID).befehle.json"
        if let m = (try? FileManager.default.attributesOfItem(atPath: bp)[.modificationDate]) as? Date, m != befehleStand,
           let l = Befehle.ausDatei(bp) {
            befehleStand = m
            eingabe.befehle = l
        }
        let offen = sitzung.rueck.haken.values.filter { $0 == "an" }.count
        if eingabe.panelAntworten != offen { eingabe.panelAntworten = offen }
        // Aktiv zählt nur, während dieses Fenster vorne ist und die Session zu sehen ist.
        if NSApp.isActive, fenster.isKeyWindow { sitzung.aktivTick(1) }
    }

    // MARK: Ansichten wechseln

    func zeigeUebersicht() {
        sitzung.aktivSpeichern()
        uebersichtEinhaengen(true)
        fenster.title = "The Orchestrator"
        fenster.representedURL = nil
        fenster.makeFirstResponder(nil)
    }

    // Titelleiste der Session: der volle Pfad des Ordners, mit Ordnersymbol (Cmd+Klick zeigt die Ordnerkette).
    func titelSetzen() {
        guard let k = aktuell, let o = ordner[k] else { return }
        fenster.title = o
        fenster.representedURL = URL(fileURLWithPath: o)
    }

    // Zurück in die Projektansicht der Session, die gerade offen ist.
    func zurProjekt() {
        if let k = aktuell, let o = ordner[k] { projekte.offen = o }
        zeigeUebersicht()
    }

    func zeigeSession(_ key: String) {
        for (k, t) in terminals { t.isHidden = k != key }
        aktuell = key
        uebersichtEinhaengen(false)
        sitzung.wechseln(zu: key)
        sitzung.markieren()
        sitzung.laden()
        eingabe.ordner = ordner[key] ?? NSHomeDirectory()
        titelSetzen()
        eingabe.befehle = Befehle.ausDatei("\(Sitzung.basis)/\(sitzung.sessionID).befehle.json") ?? Befehle.fuer(eingabe.ordner)
        befehleStand = nil
        eingabe.setzen("")
        eingabe.bilderLeeren()
        fussPruefen()
        tastaturZurueck()
    }

    // Session aus der Projektansicht öffnen: Hintergrund-Sessions per attach, andere per resume.
    func oeffnen(_ s: AgentSession) {
        if terminals[s.id] != nil { return zeigeSession(s.id) }
        if s.kind == "beendet" {
            // Beendete Session im Hintergrund fortsetzen (gleiche ID), dann anhängen.
            hintergrund(ordner: s.cwd, fortsetzen: s.id, titel: s.name)
            return
        }
        starten(key: s.id, ordner: s.cwd, befehl: s.kind == "background" ? "attach \(q(s.kurz))" : "--resume \(q(s.id))")
        titel[s.id] = s.name.isEmpty ? Projekte.name(s.cwd) : s.name
        zeigeSession(s.id)
    }

    // Neue Sessions laufen im Hintergrund: Sie überleben einen Neustart der App und stehen in der Projektansicht.
    func neueSession(in ordner: String, gruppe: String? = nil) {
        hintergrund(ordner: ordner, fortsetzen: nil, titel: Projekte.name(ordner), gruppe: gruppe)
    }

    func hintergrund(ordner: String, fortsetzen id: String?, titel name: String, gruppe: String? = nil) {
        DispatchQueue.global(qos: .userInitiated).async {
            let neu = ClaudeAufruf.hintergrund(ordner: ordner, fortsetzen: id)
            DispatchQueue.main.async {
                MainActor.assumeIsolated {
                    guard let neu else { return NSSound.beep() }
                    if let g = gruppe { self.projekte.legen(neu.voll, inGruppe: g, pfad: ordner) }
                    if self.terminals[neu.voll] == nil {
                        self.starten(key: neu.voll, ordner: ordner, befehl: "attach \(self.q(neu.kurz))")
                        self.titel[neu.voll] = name
                    }
                    self.zeigeSession(neu.voll)
                    App.sofortAbfragen()
                }
            }
        }
    }

    func fortsetzen(_ id: String, ordner: String) {
        if terminals[id] == nil { starten(key: id, ordner: ordner, befehl: "--resume \(q(id))") }
        zeigeSession(id)
    }

    func q(_ s: String) -> String { "'" + s.replacingOccurrences(of: "'", with: "'\\''") + "'" }

    func starten(key: String, ordner: String, befehl: String) {
        let t = OrchesterTerminal(frame: terminalHalter.bounds)
        t.gesperrt = { [weak self] in self.map { !$0.eingabeView.isHidden && $0.aktuell == key } ?? false }
        t.textUmleiten = { [weak self] text in self?.eingabe.textWeiter(text) }
        t.einfuegenUmleiten = { [weak self] in self?.eingabe.einfuegen() }
        t.font = NSFont.monospacedSystemFont(ofSize: 13, weight: .regular)
        t.nativeBackgroundColor = .white
        t.nativeForegroundColor = NSColor(calibratedWhite: 0.09, alpha: 1)
        // Option bleibt die Sonderzeichen-Taste der deutschen Tastatur: Option+5 = [, Option+7 = |, Option+N = ~.
        t.optionAsMetaKey = false
        t.processDelegate = self
        t.translatesAutoresizingMaskIntoConstraints = false
        terminalHalter.addSubview(t)
        NSLayoutConstraint.activate([
            t.topAnchor.constraint(equalTo: terminalHalter.topAnchor),
            t.leadingAnchor.constraint(equalTo: terminalHalter.leadingAnchor),
            t.trailingAnchor.constraint(equalTo: terminalHalter.trailingAnchor),
            t.bottomAnchor.constraint(equalTo: terminalHalter.bottomAnchor),
        ])
        terminals[key] = t
        self.ordner[key] = ordner

        var env = ProcessInfo.processInfo.environment
        env["TERM"] = "xterm-256color"
        env["COLORTERM"] = "truecolor"
        env["LEITSTAND_FENSTER"] = sitzung.fenster
        env["LANG"] = env["LANG"] ?? "de_DE.UTF-8"
        env.removeValue(forKey: "CLAUDECODE")
        env.removeValue(forKey: "LEITSTAND_PROBE")
        t.startProcess(
            executable: "/bin/zsh", args: ["-l", "-i", "-c", "cd \(q(ordner)) && exec claude \(befehl)"],
            environment: env.map { "\($0.key)=\($0.value)" }, execName: nil)
    }

    // MARK: Kopfleiste

    func aktion(_ was: String) {
        let teile = was.split(separator: ":", maxSplits: 1).map(String.init)
        let art = teile.first ?? "", wert = teile.count > 1 ? teile[1] : ""
        switch art {
        case "uebersicht": zurProjekt()
        case "modell": sitzung.befehl("model", wert)
        case "effort": sitzung.befehl("effort", wert)
        case "modus": modusSetzen(wert, rest: 8)
        default: break
        }
        if art != "uebersicht", let t = terminal { fenster.makeFirstResponder(t) }
    }

    // Claude Code kennt für den Modus nur das Weiterschalten (Shift+Tab): so oft drücken, bis der gewählte Modus gemeldet wird.
    func modusSetzen(_ ziel: String, rest: Int) {
        guard rest > 0, inSession, let t = terminal, sitzung.modusLesen() != ziel else { return }
        t.send(txt: "\u{1b}[Z")
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.3) { [weak self] in self?.modusSetzen(ziel, rest: rest - 1) }
    }

    // MARK: Eigenes Eingabefeld

    // Tastatur dorthin, wo geschrieben werden soll: ins eigene Eingabefeld, bei Claudes Dialogen ins Terminal.
    func tastaturZurueck() {
        guard inSession else { return }
        if !eingabeView.isHidden { eingabe.fokus() } else if let t = terminal { fenster.makeFirstResponder(t) }
    }

    // Text als Bracketed Paste an Claude, danach Enter. Bilder liegen schon in Claudes Eingabe (Ctrl+V beim Einfügen).
    func senden(_ text: String) {
        guard let t = terminal else { return }
        if !text.isEmpty {
            let paste = Fenster.puffer(t)?.bracketedPasteMode ?? true
            t.send(txt: paste ? "\u{1b}[200~" + text + "\u{1b}[201~" : text.replacingOccurrences(of: "\n", with: " "))
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.12) { t.send(txt: "\r") }
    }

    func fehltNochmal() -> Int {
        fehltSeit += 1
        return fehltSeit
    }

    static func istRand(_ z: String) -> Bool {
        let s = z.trimmingCharacters(in: .whitespaces)
        guard s.count >= 20 else { return false }
        return Double(s.filter { $0 == "─" }.count) >= 0.6 * Double(s.count)
    }

    // Claudes Eingabezeile: zwei waagrechte Linien, dazwischen eine Zeile mit „❯“ (keine nummerierte Auswahl).
    // Gibt die Zeile der oberen Linie zurück. nil = gerade ein Dialog (Freigabe, Frage, Auswahl): dann bleibt das Terminal bedienbar.
    static func eingabeZeile(_ p: Terminal) -> Int? {
        var raender: [Int] = []
        var r = p.rows - 1
        while r >= max(0, p.rows - 30) {
            if istRand(p.getLine(row: r)?.translateToString(trimRight: true) ?? "") {
                raender.append(r)
                if raender.count == 2 { break }
            }
            r -= 1
        }
        guard raender.count == 2, raender[0] - raender[1] >= 2 else { return nil }
        let zeile = (p.getLine(row: raender[1] + 1)?.translateToString(trimRight: true) ?? "").trimmingCharacters(in: .whitespaces)
        guard zeile.hasPrefix("❯") || zeile.hasPrefix(">") else { return nil }
        let rest = zeile.dropFirst().trimmingCharacters(in: .whitespaces)
        if rest.range(of: "^\\d+\\.", options: .regularExpression) != nil { return nil }
        return raender[1]
    }

    // MARK: Zeile unter der Eingabe abdecken

    static func puffer(_ t: LocalProcessTerminalView) -> Terminal? {
        // SwiftTerm gibt den Zeichenpuffer nicht öffentlich heraus: per Spiegelung holen.
        var m: Mirror? = Mirror(reflecting: t)
        while let x = m {
            for c in x.children where c.label == "terminal" { return c.value as? Terminal }
            m = x.superclassMirror
        }
        return nil
    }

    static func istModusZeile(_ zeile: String) -> Bool {
        let s = zeile.trimmingCharacters(in: .whitespaces)
        if s.isEmpty || s.contains("to navigate") || s.contains("Enter") || s.contains("Esc") { return false }
        let vim = s.hasPrefix("-- ") && s.contains(" --")
        let modus = (s.contains("⏵") || s.contains("⏸")) && s.contains(" on")
        return vim || modus
    }

    // Zeilenhöhe so, wie SwiftTerm sie aus der Schrift rechnet.
    static func zeilenHoehe(_ f: NSFont) -> CGFloat {
        ceil(CTFontGetAscent(f) + CTFontGetDescent(f) + CTFontGetLeading(f))
    }

    func fussPruefen() {
        guard inSession, let t = terminal, let p = Fenster.puffer(t), p.rows > 2 else {
            if !fussDecke.isHidden { fussDecke.isHidden = true }
            if !eingabeView.isHidden { eingabeView.isHidden = true }
            return
        }
        // Eigenes Eingabefeld über Claudes Eingabebereich legen, solange es den gibt.
        let zh = Fenster.zeilenHoehe(t.font)
        if let oben = Fenster.eingabeZeile(p) {
            fehltSeit = 0
            let h = ceil(t.bounds.height - CGFloat(oben) * zh) + 6
            if abs(eingabeMin.constant - h) > 0.5 { eingabeMin.constant = h }
            if eingabeView.isHidden {
                eingabeView.isHidden = false
                if fenster.firstResponder === t || fenster.firstResponder === fenster { eingabe.fokus() }
            }
        } else if !eingabeView.isHidden, fehltNochmal() >= 4 {
            // Erst nach 1 Sekunde ohne Eingabezeile ausblenden: beim Neuzeichnen fehlt sie kurz, Tippen darf dann nicht ins Terminal fallen.
            let hatteFokus = eingabe.hatFokus
            eingabeView.isHidden = true
            if hatteFokus { fenster.makeFirstResponder(t) }
        }
        let zeile = p.getLine(row: p.rows - 1)?.translateToString(trimRight: true) ?? ""
        let decken = Fenster.istModusZeile(zeile)
        if decken {
            // Die Zeilen stehen von oben: die letzte beginnt bei (Zeilen − 1) × Zeilenhöhe. Alles darunter abdecken.
            let hoehe = t.bounds.height
            let zh = min(max(Fenster.zeilenHoehe(t.font), hoehe / CGFloat(p.rows + 1)), hoehe / CGFloat(p.rows))
            let h = ceil(hoehe - CGFloat(p.rows - 1) * zh) + 3
            if abs(fussHoehe.constant - h) > 0.5 { fussHoehe.constant = h }
        }
        if fussDecke.isHidden == decken { fussDecke.isHidden = !decken }
    }

    // MARK: Session im Terminal erkennen

    // In einem angehängten Terminal kann man mit ← in Claudes Agents-Ansicht wechseln und eine andere Session öffnen.
    func sessionAbgleichen() {
        guard let key = aktuell else { return }
        let t = titel[key] ?? ""
        if let id = Sitzung.sessionFuerTitel(t), id != sitzung.sessionID {
            sitzung.wechseln(zu: id)
        } else if let id = eigeneSession(), sitzung.name.isEmpty || !t.contains(sitzung.name) {
            sitzung.wechseln(zu: id)
        } else if sitzung.sessionID != key, !sitzung.name.isEmpty, !t.isEmpty, !t.contains(sitzung.name) {
            sitzung.wechseln(zu: key)
        }
    }

    // Eine Session, die als Kind dieses Terminals läuft, meldet ihre ID über den Mod in diese Datei.
    func eigeneSession() -> String? {
        let p = "\(Sitzung.basis)/fenster-\(sitzung.fenster).session"
        guard let t = try? String(contentsOfFile: p, encoding: .utf8) else { return nil }
        let id = t.trimmingCharacters(in: .whitespacesAndNewlines)
        return id.isEmpty || terminals[id] == nil || id != aktuell ? nil : id
    }

    // MARK: Terminal

    func key(_ quelle: TerminalView) -> String? { terminals.first { $0.value === quelle }?.key }

    func sizeChanged(source: LocalProcessTerminalView, newCols: Int, newRows: Int) {}
    func setTerminalTitle(source: LocalProcessTerminalView, title: String) {
        guard !title.isEmpty, let k = key(source) else { return }
        titel[k] = title
        if k == aktuell, inSession { sessionAbgleichen() }
    }
    func hostCurrentDirectoryUpdate(source: TerminalView, directory: String?) {}
    func processTerminated(source: TerminalView, exitCode: Int32?) {
        guard let k = key(source) else { return }
        source.removeFromSuperview()
        terminals[k] = nil
        titel[k] = nil
        if k == aktuell {
            aktuell = nil
            sitzung.markeEntfernen()
            zeigeUebersicht()
        }
    }

    // MARK: Fenster

    func zeigen() {
        fenster.center()
        fenster.makeKeyAndOrderFront(nil)
        fenster.makeFirstResponder(nil) // kein Fokusrahmen auf irgendeinem Knopf
    }

    func windowWillClose(_ n: Notification) {
        takt?.invalidate()
        fussTakt?.invalidate()
        sitzung.aktivSpeichern()
        sitzung.markeEntfernen()
        if let b = beobachter { NotificationCenter.default.removeObserver(b) }
        if let k = klickWaechter { NSEvent.removeMonitor(k) }
        if let k = tastenWaechter { NSEvent.removeMonitor(k) }
        for t in terminals.values { t.terminate() }
        try? FileManager.default.removeItem(atPath: "\(Sitzung.basis)/fenster-\(sitzung.fenster).session")
        App.fenster.removeAll { $0 === self }
    }
}

@MainActor
final class App: NSObject, NSApplicationDelegate {
    static var fenster: [Fenster] = []
    let projekte = Projekte()
    var startOrdner: String?
    var resume: String?
    var claude = "claude"
    var abfrageLaeuft = false
    var abfrageTakt: Timer?

    var vorn: Fenster? { App.fenster.first { $0.fenster.isKeyWindow } ?? App.fenster.last }

    func applicationDidFinishLaunching(_ n: Notification) {
        try? FileManager.default.createDirectory(atPath: Sitzung.basis, withIntermediateDirectories: true)
        for p in ["\(NSHomeDirectory())/.local/bin/claude", "/opt/homebrew/bin/claude", "/usr/local/bin/claude"]
        where FileManager.default.isExecutableFile(atPath: p) {
            claude = p
            break
        }
        App.laufend = self
        projekte.sessionOeffnen = { [weak self] s in self?.vorn?.oeffnen(s) }
        projekte.neueSessionInGruppe = { [weak self] o, g in self?.vorn?.neueSession(in: o, gruppe: g) }
        // Beenden: Hintergrund-Session anhalten und aus Claudes Liste nehmen. Ein offenes Fenster dazu schließt sich von selbst.
        projekte.beenden = { s in
            DispatchQueue.global(qos: .userInitiated).async {
                _ = ClaudeAufruf.ausfuehren(["stop", s.kurz])
                _ = ClaudeAufruf.ausfuehren(["rm", s.kurz])
                DispatchQueue.main.async { App.sofortAbfragen() }
            }
        }
        // Laufende Session: /rename über den Mod. Beendete: Namenseintrag im Verlauf.
        projekte.umbenennen = { s, name in
            if s.beendet { _ = Verlauf.umbenennen(id: s.id, cwd: s.cwd, name: name) } else { Sitzung.befehlSchreiben(sessionID: s.id, "rename", name) }
            DispatchQueue.main.asyncAfter(deadline: .now() + 3) { App.sofortAbfragen() }
        }
        projekte.neueSession = { [weak self] o in self?.vorn?.neueSession(in: o) }
        projekte.ordnerWaehlen = { [weak self] in self?.ordnerHinzufuegen(nil) }
        abfragen()
        abfrageTakt = Timer.scheduledTimer(withTimeInterval: 4, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.abfragen() }
        }

        if let bild = ProcessInfo.processInfo.environment["LEITSTAND_PROBE"] {
            probe(bild)
            return
        }
        menue()
        NotificationCenter.default.addObserver(forName: .leitstandNeuerOrdner, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.ordnerHinzufuegen(nil) }
        }
        NSApp.activate(ignoringOtherApps: true)
        let f = neuesFenster()
        if let o = startOrdner {
            projekte.hinzufuegen(o)
            if let r = resume { f.fortsetzen(r, ordner: o) } else { projekte.offen = o }
        }
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ s: NSApplication) -> Bool { true }

    // Sessions aller Projekte holen, ohne die Oberfläche zu blockieren.
    static weak var laufend: App?
    static func sofortAbfragen() { laufend?.abfragen() }

    // Laufende Sessions aus `claude agents`, dazu beendete aus den Verläufen der Projektordner (letzte 7 Tage).
    func abfragen() {
        if abfrageLaeuft { return }
        abfrageLaeuft = true
        let ordner = projekte.reihenfolge
        DispatchQueue.global(qos: .utility).async {
            let daten = ClaudeAufruf.ausfuehren(["agents", "--json", "--all"])
            let liste = AgentSession.lesen(daten)
            let ende = liste.isEmpty ? [] : Verlauf.beendet(projekte: ordner, laufend: Set(liste.map(\.id)))
            DispatchQueue.main.async {
                MainActor.assumeIsolated {
                    self.abfrageLaeuft = false
                    if !liste.isEmpty { self.projekte.setzen(liste + ende) }
                }
            }
        }
    }

    @discardableResult
    func neuesFenster() -> Fenster {
        let f = Fenster(projekte: projekte)
        if let v = NSApp.keyWindow, App.fenster.contains(where: { $0.fenster === v }) {
            v.addTabbedWindow(f.fenster, ordered: .above)
        }
        App.fenster.append(f)
        f.zeigen()
        return f
    }

    @objc func neuerTab(_ sender: Any?) { neuesFenster() }

    // Plus: Ordner wählen. Er erscheint als Karte ganz vorne und öffnet sich als Projekt.
    @objc func ordnerHinzufuegen(_ sender: Any?) {
        let p = NSOpenPanel()
        p.canChooseDirectories = true
        p.canChooseFiles = false
        p.prompt = "Hinzufügen"
        if p.runModal() == .OK, let u = p.url {
            projekte.hinzufuegen(u.path)
            projekte.offen = u.path
            vorn?.zeigeUebersicht()
        }
    }

    @objc func zurUebersicht(_ sender: Any?) {
        projekte.offen = nil
        vorn?.zeigeUebersicht()
    }

    // Probemodus für Tests: kein sichtbares Fenster, kein Fokus. Wartet und zeichnet das Fenster als PNG.
    // LEITSTAND_START=session startet dazu eine frische Session im Startordner, projekt öffnet die Projektansicht.
    func probe(_ bild: String) {
        let f = Fenster(projekte: projekte)
        App.fenster.append(f)
        f.fenster.setFrame(NSRect(x: 0, y: 0, width: 1500, height: 900), display: false)
        let start = ProcessInfo.processInfo.environment["LEITSTAND_START"] ?? ""
        let ordner = startOrdner ?? NSHomeDirectory()
        if start == "session" { f.neueSession(in: ordner) }
        if start.hasPrefix("attach:") {
            let kurz = String(start.dropFirst(7))
            f.oeffnen(AgentSession(id: kurz, kurz: kurz, name: "", cwd: ordner, kind: "background", state: "", startedAt: 0))
        }
        if start == "projekt" { projekte.offen = ordner }
        f.fenster.contentView?.layoutSubtreeIfNeeded()
        let warten = Double(ProcessInfo.processInfo.environment["LEITSTAND_PROBE_SEK"] ?? "") ?? 20
        if start == "session", ProcessInfo.processInfo.environment["LEITSTAND_KLICKTEST"] != nil { klicktest(f, nach: warten - 6) }
        if let alle = ProcessInfo.processInfo.environment["LEITSTAND_SENDETEST"] {
            // Mehrere Texte mit ||| trennen. Ein Text „BILD:<pfad>“ legt ein Bild wie beim Einfügen an.
            for (i, text) in alle.components(separatedBy: "|||").enumerated() {
                DispatchQueue.main.asyncAfter(deadline: .now() + 9 + Double(i) * 14) {
                    MainActor.assumeIsolated {
                        print("sendetest \(i): eingabeSichtbar=\(!f.eingabeView.isHidden) hoehe=\(f.eingabeMin.constant) befehle=\(f.eingabe.befehle.count)")
                        // „PANEL:<antwort>|<text>“: Notiz mit einer Frage anlegen, sie im Panel abhaken und beantworten, dann senden.
                        if text.hasPrefix("PANEL:"), let trenner = text.firstIndex(of: "|") {
                            let s = f.sitzung
                            try? "Ausstehende Fragen:\n- Welche Farbe bekommt der Knopf?\n".write(toFile: s.notizPfad, atomically: true, encoding: .utf8)
                            s.laden()
                            if let k = s.bloecke.first(where: { $0.c == "2" })?.punkte.first?.k {
                                s.klick(k)
                                s.antwort(k, String(text[text.index(text.startIndex, offsetBy: 6)..<trenner]))
                            }
                            DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) {
                                MainActor.assumeIsolated {
                                    print("sendetest \(i): panelAntworten=\(f.eingabe.panelAntworten)")
                                    f.eingabe.setzen(String(text[text.index(after: trenner)...]))
                                    f.eingabe.abschicken()
                                }
                            }
                            return
                        }
                        // „TIPPEN:text“: nur ins Eingabefeld schreiben, nicht senden (für das Bild am Ende).
                        if text.hasPrefix("TIPPEN:") {
                            f.eingabe.textWeiter(String(text.dropFirst(7)))
                            return
                        }
                        // „ABLAGE:pfad|text“: Bild über eine eigene Zwischenablage ablegen, wie beim Ziehen ins Fenster.
                        if text.hasPrefix("ABLAGE:"), let trenner = text.firstIndex(of: "|") {
                            let pb = NSPasteboard(name: NSPasteboard.Name("orchestrator-probe"))
                            pb.clearContents()
                            pb.writeObjects([URL(fileURLWithPath: String(text[text.index(text.startIndex, offsetBy: 7)..<trenner])) as NSURL])
                            f.eingabe.setzen("Beschreibe ")
                            print("sendetest \(i): annehmen=\(f.inhalt.annehmen()) abgelegt=\(f.inhalt.ablegen(pb))")
                            f.eingabe.textWeiter(String(text[text.index(after: trenner)...]))
                            print("sendetest \(i): feld=[\(f.eingabe.text)]")
                            f.eingabe.abschicken()
                            return
                        }
                        // „vorher [BILD:pfad] nachher“: Text schreiben, Bild wie per Cmd+V einsetzen, weiterschreiben.
                        if let a = text.range(of: "[BILD:"), let e = text.range(of: "]", range: a.upperBound..<text.endIndex) {
                            f.eingabe.setzen(String(text[..<a.lowerBound]))
                            if let d = FileManager.default.contents(atPath: String(text[a.upperBound..<e.lowerBound])) { f.eingabe.bildAblegen(d) }
                            f.eingabe.textWeiter(String(text[e.upperBound...]))
                            print("sendetest \(i): feld=[\(f.eingabe.text)]")
                        } else {
                            f.eingabe.setzen(text)
                        }
                        f.eingabe.abschicken()
                    }
                }
            }
        }
        // Sichtbarkeit des Eingabefelds jede Sekunde protokollieren (Erkennung von Claudes Eingabezeile).
        if ProcessInfo.processInfo.environment["LEITSTAND_PROTOKOLL"] != nil {
            Timer.scheduledTimer(withTimeInterval: 1, repeats: true) { _ in
                MainActor.assumeIsolated {
                    guard let t = f.terminal, let p = Fenster.puffer(t) else { return }
                    print("protokoll: sichtbar=\(!f.eingabeView.isHidden) zeile=\(Fenster.eingabeZeile(p).map(String.init) ?? "-")")
                }
            }
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + warten) {
            MainActor.assumeIsolated {
                f.fenster.contentView?.layoutSubtreeIfNeeded()
                if let v = f.fenster.contentView, let rep = v.bitmapImageRepForCachingDisplay(in: v.bounds) {
                    v.cacheDisplay(in: v.bounds, to: rep)
                    try? rep.representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: bild))
                }
                let s = f.sitzung
                if let o = self.startOrdner {
                    let e = self.projekte.beendete(in: o)
                    print("probe: beendet=\(e.count) erste=\(e.prefix(3).map { "\($0.kurz) \($0.name.prefix(40))" })")
                }
                print("probe: projekte=\(self.projekte.reihenfolge.count) sessions=\(self.projekte.sessions.count) warten=\(self.projekte.sessions.filter(\.wartet).count)")
                print("probe: session=\(s.sessionID) modus=\(s.modus) modell=\(s.modell) effort=\(s.effort)")
                if let t = f.terminal, let p = Fenster.puffer(t) {
                    let zeilen = (0..<p.rows).compactMap { p.getLine(row: $0)?.translateToString(trimRight: true) }.filter { !$0.trimmingCharacters(in: .whitespaces).isEmpty }
                    print("probe: bildschirm=\n" + zeilen.suffix(14).joined(separator: "\n"))
                    print("probe: eingabeSichtbar=\(!f.eingabeView.isHidden) eingabeZeile=\(Fenster.eingabeZeile(p).map(String.init) ?? "-")")
                    let letzte = p.getLine(row: p.rows - 1)?.translateToString(trimRight: true) ?? ""
                    print("probe: letzte=[\(letzte)] decke=\(!f.fussDecke.isHidden) deckenHoehe=\(f.fussHoehe.constant) zeilen=\(p.rows) hoehe=\(t.bounds.height) zeilenHoehe=\(Fenster.zeilenHoehe(t.font))")
                }
                f.fenster.close()
                NSApp.terminate(nil)
            }
        }
    }

    // Stellt ein Fehlerbild nach: Antwort im Panel tippen, danach Klick auf einen Block und ins Terminal.
    func klicktest(_ f: Fenster, nach: Double) {
        func klick(_ v: NSView, _ p: NSPoint) {
            let w = v.convert(p, to: nil)
            for (typ, n) in [(NSEvent.EventType.leftMouseDown, 1), (.leftMouseUp, 1)] {
                if let e = NSEvent.mouseEvent(with: typ, location: w, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
                                              windowNumber: f.fenster.windowNumber, context: nil, eventNumber: 0, clickCount: n, pressure: 1) {
                    f.fenster.sendEvent(e)
                }
            }
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + nach) {
            MainActor.assumeIsolated {
                let s = f.sitzung
                try? "&2Ausstehende Fragen:\n&2- Testfrage eins?\n&2- Testfrage zwei?\n\n&4Selbst entschieden:\n&4- Testpunkt\n".write(toFile: s.notizPfad, atomically: true, encoding: .utf8)
                s.laden()
                print("klicktest: start aufgeklappt=\(s.aufgeklappt.sorted())")
                if let rechts = f.inhalt.subviews.first(where: { $0.frame.minX > 600 && !$0.isHidden }) {
                    klick(rechts, NSPoint(x: rechts.bounds.midX, y: rechts.isFlipped ? 30 : rechts.bounds.height - 30))
                }
            }
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + nach + 0.7) {
            MainActor.assumeIsolated {
                let s = f.sitzung
                print("klicktest: grundlinie nachBlockKlick aufgeklappt=\(s.aufgeklappt.sorted())")
                if let k = s.bloecke.first(where: { $0.c == "2" })?.punkte.first?.k { s.klick(k) }
                print("klicktest: wahl=\(s.wahl ?? "-")")
            }
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + nach + 1.5) {
            MainActor.assumeIsolated {
                print("klicktest: ersterAntworter=\(f.fenster.firstResponder.map { String(describing: type(of: $0)) } ?? "nil")")
                (f.fenster.firstResponder as? NSTextView)?.insertText("eine lange Antwort die immer weiter geht und geht und geht und noch viel weiter geht als das Feld breit ist", replacementRange: NSRange(location: NSNotFound, length: 0))
            }
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + nach + 3) {
            MainActor.assumeIsolated {
                let s = f.sitzung
                print("klicktest: antwort=[\(s.rueck.antworten.values.first ?? "")]")
                for v in f.inhalt.subviews { print("klicktest: view \(type(of: v)) frame=\(v.frame) hidden=\(v.isHidden)") }
                // Klick auf den Kopf des ersten Blocks (Selbst entschieden) in der rechten Spalte.
                if let rechts = f.inhalt.subviews.first(where: { $0.frame.minX > 600 && !$0.isHidden }) {
                    let p = NSPoint(x: rechts.bounds.midX, y: rechts.isFlipped ? 30 : rechts.bounds.height - 30)
                    print("klicktest: treffer=\(f.fenster.contentView?.hitTest(rechts.convert(p, to: f.inhalt.superview)).map { String(describing: type(of: $0)) } ?? "nil")")
                    klick(rechts, p)
                }
            }
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + nach + 4) {
            MainActor.assumeIsolated {
                print("klicktest: nachBlockKlick aufgeklappt=\(f.sitzung.aufgeklappt.sorted())")
                if let t = f.terminal { klick(t, NSPoint(x: t.bounds.midX, y: t.bounds.midY)) }
            }
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + nach + 5) {
            MainActor.assumeIsolated {
                print("klicktest: nachTerminalKlick ersterAntworter=\(f.fenster.firstResponder.map { String(describing: type(of: $0)) } ?? "nil") istTerminal=\(f.fenster.firstResponder === f.terminal)")
            }
        }
    }

    func menue() {
        let haupt = NSMenu()
        func eintrag(_ m: NSMenu, _ titel: String, _ sel: Selector?, _ taste: String, _ mod: NSEvent.ModifierFlags = .command) {
            let i = NSMenuItem(title: titel, action: sel, keyEquivalent: taste)
            i.keyEquivalentModifierMask = mod
            m.addItem(i)
        }
        let app = NSMenu()
        eintrag(app, "The Orchestrator ausblenden", #selector(NSApplication.hide(_:)), "h")
        app.addItem(.separator())
        eintrag(app, "The Orchestrator beenden", #selector(NSApplication.terminate(_:)), "q")
        let ablage = NSMenu(title: "Ablage")
        eintrag(ablage, "Projekte", #selector(App.zurUebersicht(_:)), "0")
        eintrag(ablage, "Neuer Tab", #selector(App.neuerTab(_:)), "t")
        eintrag(ablage, "Ordner hinzufügen …", #selector(App.ordnerHinzufuegen(_:)), "n")
        eintrag(ablage, "Schließen", #selector(NSWindow.performClose(_:)), "w")
        let bearbeiten = NSMenu(title: "Bearbeiten")
        eintrag(bearbeiten, "Kopieren", #selector(NSText.copy(_:)), "c")
        eintrag(bearbeiten, "Einfügen", #selector(NSText.paste(_:)), "v")
        eintrag(bearbeiten, "Alles auswählen", #selector(NSText.selectAll(_:)), "a")
        let fensterM = NSMenu(title: "Fenster")
        eintrag(fensterM, "Nächster Tab", #selector(NSWindow.selectNextTab(_:)), "\t", .control)
        eintrag(fensterM, "Vorheriger Tab", #selector(NSWindow.selectPreviousTab(_:)), "\t", [.control, .shift])
        for m in [app, ablage, bearbeiten, fensterM] {
            let i = NSMenuItem()
            i.submenu = m
            haupt.addItem(i)
        }
        NSApp.mainMenu = haupt
        NSApp.windowsMenu = fensterM
    }
}

// MARK: - Start

MainActor.assumeIsolated {
    var args = Array(CommandLine.arguments.dropFirst())
    let app = App()
    if let i = args.firstIndex(of: "--resume"), i + 1 < args.count {
        app.resume = args[i + 1]
        args.removeSubrange(i...(i + 1))
    }
    if let o = args.first(where: { !$0.hasPrefix("-") }) {
        app.startOrdner = (o as NSString).expandingTildeInPath
    }
    let nsapp = NSApplication.shared
    nsapp.setActivationPolicy(ProcessInfo.processInfo.environment["LEITSTAND_PROBE"] == nil ? .regular : .prohibited)
    nsapp.delegate = app
    nsapp.run()
}
