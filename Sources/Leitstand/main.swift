import AppKit
import Combine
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
// Terminalfarben der geltenden Variante: Grund, Schrift, Cursor, Auswahl und die 16 ANSI-Farben.
// Danach hell/dunkel melden: Programme mit `CSI ? 2031 h` (z. B. Claude Code mit Theme „auto“) fragen dann die Farben neu ab.
func terminalFarben(_ t: TerminalView) {
    let d = Design.t
    t.nativeBackgroundColor = Design.ns(d.terminalGrund)
    t.nativeForegroundColor = Design.ns(d.terminalText)
    t.caretColor = Design.ns(d.akzent)
    t.selectedTextBackgroundColor = Design.ns(d.terminalAuswahl)
    t.installColors(d.ansi.map { h in
        SwiftTerm.Color(red8: UInt16((h >> 16) & 0xff), green8: UInt16((h >> 8) & 0xff), blue8: UInt16(h & 0xff))
    })
    t.updateColorScheme(d.dunkel ? .dark : .light)
}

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

    // Claude fordert Mausereignisse an. Klick und Ziehen markieren trotzdem Text, das Mausrad bleibt bei Claude.
    // Mit Option gehen Klicks wie bisher an Claude.
    var lokalerZug = false
    override func mouseDown(with e: NSEvent) {
        if allowMouseReporting, !e.modifierFlags.contains(.option) { allowMouseReporting = false; lokalerZug = true }
        super.mouseDown(with: e)
    }
    override func mouseUp(with e: NSEvent) {
        super.mouseUp(with: e)
        if lokalerZug { lokalerZug = false; allowMouseReporting = true }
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
    // Unterkante des Terminals. Wächst das Feld über Claudes Eingabebereich hinaus, rückt sie um ganze Zeilen nach oben.
    var terminalUnten: NSLayoutConstraint!
    var textBeobachter: Any?
    var tastenWaechter: Any?
    // Schnellsuche (Cmd+K) als Überlagerung über allem. Hängt nur im Fenster, solange sie offen ist.
    let suche: Suche
    var sucheView: NSView!
    // Einstellungsmenü (Cmd+,) als Überlagerung, wie die Suche.
    let einstellungen = Einstellungen()
    var einstellungenView: NSView!
    // Vertrauensfrage für einen neuen Ordner als Überlagerung (VertrauensLauf.swift).
    let vertrauen = VertrauensFrage()
    var vertrauenView: NSView!
    var sucheWaechter: Any?
    // Reiter über dem Terminal: Chat, Log, Befehle, Agents aus Claudes Verlauf, dazu das Terminal selbst.
    let reiter = ReiterZustand()
    let mitschrift = Mitschrift()
    var reiterLeiste: NSView!
    var reiterInhalt: NSView!
    var inhaltUnten: [NSLayoutConstraint] = []   // Liste endet [über dem Eingabefeld, am Fensterrand]
    var eingabeGesehen = false
    var angezeigtSeit = Date()
    var vorabText = ""   // Getipptes, bevor das eigene Eingabefeld da ist: es kommt ins Feld, sobald es erscheint
    // Claudes Rückfragen (Freigabe, Auswahlfrage, Plan) als Karte über dem Eingabefeld.
    let rueckfrage = RueckfrageZustand()
    var karte: NSView!
    // Claudes Auswahldialoge aus dem Terminal als eigene Karte.
    let dialogZ = DialogZustand()
    var dialogKarte: NSView!

    // Ein Terminal je geöffneter Session. Beim Wechsel zur Übersicht laufen sie weiter.
    var terminals: [String: LocalProcessTerminalView] = [:]
    var designBeobachter: NSKeyValueObservation?   // Wechsel hell/dunkel im System
    // Chat-Ansicht (optional je Session, Logik in ChatWechsel.swift): Modell und View je Session-ID, Fläche der Views.
    var chats: [String: ChatModell] = [:]
    var chatStart: [String: Double] = [:]   // Startzeit je Chat für die Übersicht
    var chatViews: [String: NSView] = [:]
    let chatHalter = NSView()
    var terminalWechsel = TerminalWechsel()   // Reiter Terminal in einer Chat-Session, wartet auf das Ende der Antwort
    var titel: [String: String] = [:]
    var ordner: [String: String] = [:]
    var aktuell: String? = nil
    var takt: Timer?
    var fussTakt: Timer?
    var beobachter: NSObjectProtocol?
    var klickWaechter: Any?
    // Aktivzeit: zählt nur bis zu dieser Frist nach der letzten Eingabe im Fenster (Tippen, Klicken, Scrollen, Diktat).
    static let leerlaufGrenze: TimeInterval = 60
    var letzteEingabe = Date()
    var eingabeWaechter: Any?
    // Wischen mit zwei Fingern in der Session: zurück zur Übersicht. Summe je Geste, einmal je Geste.
    var wischWaechter: Any?
    var wischX: CGFloat = 0
    var wischY: CGFloat = 0
    var wischFertig = false
    var wischAchse: Character? = nil   // 'x' oder 'y', je Geste einmal festgelegt
    var scroll = UebersichtScroll()   // Scrollen in der Übersicht: Markierung oder Liste
    var sekunde = 0
    var befehleStand: Date? = nil
    var fehltSeit = 0   // so viele Prüfungen in Folge ohne Claudes Eingabezeile
    var tastenSperreBis = Date.distantPast   // nach automatischem Fokuswechsel aufs Terminal (Dialog): Tasten bis dahin gesperrt

    var terminal: LocalProcessTerminalView? { aktuell.flatMap { terminals[$0] } }

    init(projekte: Projekte) {
        self.projekte = projekte
        suche = Suche(projekte)
        sitzung = Sitzung(fenster: UUID().uuidString.lowercased(), ordner: "", sessionID: "")
        fenster = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 1500, height: 900),
            styleMask: [.titled, .closable, .miniaturizable, .resizable],
            backing: .buffered, defer: false)
        fenster.title = "The Orchestrator"
        fenster.tabbingMode = .preferred
        fenster.tabbingIdentifier = "the-orchestrator"
        fenster.isReleasedWhenClosed = false
        fenster.appearance = Design.erscheinung
        fenster.minSize = NSSize(width: 900, height: 500)
        super.init()

        let kopf = NSHostingView(rootView: KopfLeiste(sitzung))
        let rechts = NSHostingView(rootView: RechteSpalte(sitzung, projekte))
        uebersicht = NSHostingView(rootView: UebersichtAnsicht(projekte))
        sucheView = NSHostingView(rootView: SucheAnsicht(suche))
        sucheView.translatesAutoresizingMaskIntoConstraints = false
        einstellungenView = NSHostingView(rootView: EinstellungenAnsicht(einstellungen))
        einstellungenView.translatesAutoresizingMaskIntoConstraints = false
        vertrauenView = NSHostingView(rootView: VertrauensKarte(vertrauen))
        vertrauenView.translatesAutoresizingMaskIntoConstraints = false
        reiterLeiste = NSHostingView(rootView: ReiterLeiste(reiter, mitschrift))
        reiterInhalt = Huelle(rootView: ReiterInhalt(reiter, mitschrift))
        for v in [kopf, terminalHalter, reiterLeiste, reiterInhalt, rechts, fussDecke] as [NSView] {
            v.translatesAutoresizingMaskIntoConstraints = false
            inhalt.addSubview(v)
        }
        eingabeView = Huelle(rootView: EingabeAnsicht(eingabe))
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
        karte = rueckfrage.flaeche()
        inhalt.addSubview(karte)
        NSLayoutConstraint.activate([
            karte.leadingAnchor.constraint(equalTo: inhalt.leadingAnchor),
            karte.trailingAnchor.constraint(equalTo: rechts.leadingAnchor),
            karte.bottomAnchor.constraint(equalTo: eingabeView.topAnchor),
            karte.topAnchor.constraint(greaterThanOrEqualTo: terminalHalter.topAnchor),
        ])
        rueckfrage.modusSetzen = { [weak self] m in self?.modusSetzen(m, rest: 8) }
        dialogKarte = dialogZ.flaeche()
        inhalt.addSubview(dialogKarte)
        NSLayoutConstraint.activate([
            dialogKarte.leadingAnchor.constraint(equalTo: inhalt.leadingAnchor),
            dialogKarte.trailingAnchor.constraint(equalTo: rechts.leadingAnchor),
            dialogKarte.bottomAnchor.constraint(equalTo: inhalt.bottomAnchor),
            dialogKarte.topAnchor.constraint(greaterThanOrEqualTo: terminalHalter.topAnchor),
        ])
        dialogZ.senden = { [weak self] tasten in self?.terminal?.send(txt: tasten) }
        dialogZ.imTerminal = { [weak self] in self?.reiter.waehlen(.terminal) }
        eingabe.senden = { [weak self] text in
            guard let self else { return }
            // Steht statt Claudes Eingabezeile ein Dialog (Freigabe), bestätigte Enter ihn: nichts senden, Text zurück ins Feld.
            // Erst nach abschicken() zurücksetzen, das das Feld danach leert.
            guard self.sendenErlaubt(self.terminal) else {
                DispatchQueue.main.async { [weak self] in
                    MainActor.assumeIsolated { if let s = self, s.eingabe.text.isEmpty { s.eingabe.setzen(text) } }
                }
                return NSSound.beep()
            }
            // Zwei Befehle in einer Zeile gehen als zwei Nachrichten hintereinander, Claude reiht die zweite ein.
            // Terminal und Session werden jetzt festgehalten: nach dem Wechsel in eine andere Session darf nichts dorthin gehen.
            let ziel = self.terminal
            let key = self.aktuell
            let teile = Befehle.trennen(text, bekannt: self.eingabe.befehle.map(\.name))
            for (i, t) in teile.enumerated() {
                self.mitschrift.vormerken(t)
                if i == 0 { self.senden(t) } else {
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.7 * Double(i)) { [weak self] in
                        MainActor.assumeIsolated {
                            guard let s = self, let ziel, let key, s.terminals[key] === ziel else { return }
                            s.senden(t, an: ziel)
                        }
                    }
                }
            }
        }
        // Höhe gleich nach jeder Textänderung anpassen, nicht erst beim nächsten Takt.
        textBeobachter = eingabe.$text.sink { [weak self] _ in
            self?.letzteEingabe = Date()
            DispatchQueue.main.async { self?.fussPruefen() }
        }
        // Mausbewegung allein zählt nicht. Der Nachlauf nach dem Scrollen auch nicht.
        eingabeWaechter = NSEvent.addLocalMonitorForEvents(matching: [.keyDown, .leftMouseDown, .rightMouseDown, .scrollWheel]) { [weak self] e in
            if let s = self, e.window === s.fenster, e.momentumPhase.isEmpty { s.letzteEingabe = Date() }
            return e
        }
        // Aktivzeit der offenen Session gleich in die Übersicht spiegeln.
        sitzung.aktivGemeldet = { [weak projekte] id, sek in
            if let p = projekte, p.aktivSekunden[id] != sek { p.aktivSekunden[id] = sek }
        }
        // Strg-Folgen aus dem Tippen: kurz nach einem aufspringenden Dialog gesperrt, sonst bestätigt ein Tastendruck die Freigabe.
        eingabe.taste = { [weak self] folge in
            guard let s = self, Date() >= s.tastenSperreBis, s.sendenErlaubt(s.terminal) else { return }
            s.terminal?.send(txt: folge)
        }
        eingabe.zurueck = { [weak self] in
            guard let s = self else { return }
            // Im Detail eines Subagenten führt Pfeil links zurück zur Liste.
            if s.reiter.aktiv == .agents, s.mitschrift.agentOffen != nil { s.mitschrift.agentOffen = nil } else { s.zurProjekt() }
        }
        reiter.gewechselt = { [weak self] _ in self?.reiterGewechselt() }
        eingabe.panel = { [weak self] in self?.sitzung.panelJSON() }
        eingabe.panelGesendet = { [weak self] in self?.sitzung.alleGesendet() }
        inhalt.registerForDraggedTypes([.fileURL, .png, .tiff])
        inhalt.annehmen = { [weak self] in self.map { $0.inSession && ($0.chat != nil || (!$0.eingabeView.isHidden && $0.reiter.aktiv != .terminal)) } ?? false }
        inhalt.ablegen = { [weak self] pb in self?.aktiveEingabe.ablegen(pb) ?? false }
        sessionViews = [kopf, terminalHalter, rechts, reiterLeiste, reiterInhalt]
        chatEinhaengen(rechts: rechts)
        uebersicht.translatesAutoresizingMaskIntoConstraints = false
        // Deckt die Zeile unter der Eingabe ab (Vim-Modus, Berechtigungsmodus): das steht schon in der Kopfleiste.
        fussDecke.wantsLayer = true
        fussDecke.isHidden = true
        fussHoehe = fussDecke.heightAnchor.constraint(equalToConstant: 24)
        terminalUnten = terminalHalter.bottomAnchor.constraint(equalTo: inhalt.bottomAnchor)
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
            reiterLeiste.topAnchor.constraint(equalTo: kopf.bottomAnchor),
            reiterLeiste.leadingAnchor.constraint(equalTo: inhalt.leadingAnchor),
            reiterLeiste.trailingAnchor.constraint(equalTo: rechts.leadingAnchor),
            reiterLeiste.heightAnchor.constraint(equalToConstant: 34),
            reiterInhalt.topAnchor.constraint(equalTo: reiterLeiste.bottomAnchor),
            reiterInhalt.leadingAnchor.constraint(equalTo: inhalt.leadingAnchor),
            reiterInhalt.trailingAnchor.constraint(equalTo: rechts.leadingAnchor),
            terminalHalter.topAnchor.constraint(equalTo: reiterLeiste.bottomAnchor, constant: 4),
            terminalHalter.leadingAnchor.constraint(equalTo: inhalt.leadingAnchor, constant: 6),
            terminalHalter.trailingAnchor.constraint(equalTo: rechts.leadingAnchor),
            terminalUnten,
            fussDecke.leadingAnchor.constraint(equalTo: inhalt.leadingAnchor),
            fussDecke.trailingAnchor.constraint(equalTo: rechts.leadingAnchor),
            fussDecke.bottomAnchor.constraint(equalTo: inhalt.bottomAnchor),
            fussHoehe,
        ])
        inhaltUnten = [reiterInhalt.bottomAnchor.constraint(equalTo: eingabeView.topAnchor),
                       reiterInhalt.bottomAnchor.constraint(equalTo: inhalt.bottomAnchor)]
        inhaltUnten[0].isActive = true
        uebersichtEinhaengen(true)
        inhalt.wantsLayer = true
        fenster.contentView = inhalt
        fenster.delegate = self
        // Hell/Dunkel: SwiftUI-Flächen und Textfelder folgen von selbst (dynamische Farben). Layer und Terminal haben feste
        // Farben und werden bei jedem Wechsel des macOS-Modus neu gesetzt, auch bei „Automatisch“ am Abend.
        designAnwenden()
        designBeobachter = NSApp.observe(\.effectiveAppearance, options: [.new]) { [weak self] _, _ in
            DispatchQueue.main.async { self?.designAnwenden() }
        }

        sitzung.aktion = { [weak self] was in self?.aktion(was) }
        suche.anzeigen = { [weak self] an in self?.sucheEinhaengen(an) }
        einstellungen.anzeigen = { [weak self] an in self?.einstellungenEinhaengen(an) }
        vertrauen.anzeigen = { [weak self] an in self?.vertrauenEinhaengen(an) }
        vertrauen.eintragen = { ordner, fertig in VertrauensLauf.starten(ordner, fertig: fertig) }
        suche.sessionOeffnen = { [weak self] s in self?.oeffnen(s) }
        suche.projektOeffnen = { [weak self] pfad in
            self?.projekte.offen = pfad
            self?.zeigeUebersicht()
        }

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
                guard let s = self, e.window === s.fenster, s.inSession, !s.suche.offen, !s.einstellungen.offen, !s.vertrauen.offen, let t = s.terminal, !t.isHiddenOrHasHiddenAncestor else { return }
                if !s.karte.isHidden, s.karte.bounds.contains(s.karte.convert(e.locationInWindow, from: nil)) { return }
                if !s.dialogKarte.isHidden, s.dialogKarte.bounds.contains(s.dialogKarte.convert(e.locationInWindow, from: nil)) { return }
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
                // Chat-Ansicht: Tippen nach dem Markieren in der Liste geht ins Eingabefeld des Chats, Cmd-Kürzel (Kopieren) bleiben in der Liste.
                if let s = self, e.window === s.fenster, s.inSession, !s.suche.offen, !s.einstellungen.offen, !s.vertrauen.offen, let c = s.chat,
                   (s.fenster.firstResponder as? ListenText)?.isDescendant(of: s.chatHalter) == true, Fenster.istZeichen(e) {
                    c.eingabe.tasteWeiter(e)
                    return nil
                }
                guard let s = self, e.window === s.fenster, s.inSession, !s.suche.offen, !s.einstellungen.offen, !s.vertrauen.offen, let t = s.terminal else { return e }
                // Kurz nach einem automatischen Sprung aufs Terminal (Dialog erschien): Tasten vom Tippen verwerfen,
                // sonst bestätigt ein Enter die Freigabe. Cmd-Kürzel (Kopieren) und Klicks auf die Karte bleiben möglich.
                if Date() < s.tastenSperreBis, s.fenster.firstResponder === t, !e.modifierFlags.contains(.command) { return nil }
                // Pfeil links im Reiter Terminal oder solange das eigene Feld fehlt: Claude öffnet damit in leerer Eingabe seine
                // Agents-Ansicht. Die Taste geht nur an Claude, wenn sicher ein Dialog, die offene Agents-Ansicht oder Text links von der
                // Schreibstelle erkannt ist (pfeilLinksAbfangen). Sonst geht die App eine Ebene zurück.
                if s.eingabeView.isHidden || s.reiter.aktiv == .terminal, s.fenster.firstResponder === t, e.keyCode == 123,
                   e.modifierFlags.intersection([.command, .option, .control, .shift]).isEmpty, s.pfeilLinksAbfangen(t) {
                    s.eingabe.zurueck?()
                    return nil
                }
                // Direkt nach dem Öffnen fehlt das eigene Feld noch: Zeichen gehen an die App, nicht in Claudes eigene Zeile.
                if s.eingabeView.isHidden, s.reiter.aktiv != .terminal, s.fenster.firstResponder === t, s.vorabAbfangen(e) { return nil }
                guard !s.eingabeView.isHidden, s.reiter.aktiv != .terminal else { return e }   // Reiter Terminal: reines Terminal ohne eigenes Feld
                // Ebenso, wenn in einer Liste der Reiter markiert wurde: Zeichen gehen ins Eingabefeld, Cmd-Kürzel (Kopieren) bleiben.
                let inListe = s.reiter.aktiv != .terminal && ((s.fenster.firstResponder as? NSView)?.isDescendant(of: s.reiterInhalt) ?? false)
                guard s.fenster.firstResponder === t || (inListe && Fenster.istZeichen(e)) else { return e }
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
        // Cmd+K greift überall, bevor Terminal oder Eingabefeld die Taste sehen. Bei offener Suche auch Cmd+1 … 9.
        sucheWaechter = NSEvent.addLocalMonitorForEvents(matching: [.keyDown]) { [weak self] e in
            MainActor.assumeIsolated {
                guard let s = self, e.window === s.fenster else { return e }
                // Vertrauensfrage offen: Esc = Nein, Enter bestätigt nie. Cmd+Q und andere Menükürzel gehen weiter, Cmd+K nicht.
                if s.vertrauen.offen {
                    if e.keyCode == 53 { s.vertrauen.nein() }
                    return e.modifierFlags.contains(.command) && e.charactersIgnoringModifiers != "k" ? e : nil
                }
                if s.einstellungen.offen { return s.einstellungen.taste(e) ? nil : e }
                if s.suche.taste(e) { return nil }
                // Übersicht: Pfeiltasten wie Wischen (links, rechts) und Scrollen (hoch, runter), Pfeiltasten.swift.
                // Nicht beim Tippen in einem Feld, nicht bei offenem Menü, nicht mit Cmd, Option, Ctrl oder Shift.
                let zusatz = Pfeiltasten.zusatz(e.modifierFlags)
                // Projektliste ganz oben: Pfeiltasten wandern im Kartenraster, Enter öffnet die Karte.
                let raster = !s.inSession && s.projekte.offen == nil && s.projekte.ansicht == .projekte
                let lage = Pfeiltasten.Lage(inSession: s.inSession, schreibt: s.suche.offen || !s.uebersichtFrei, menueOffen: Auswahl.offen, zusatz: zusatz,
                                            projektRaster: raster)
                switch Pfeiltasten.weg(e.keyCode, lage) {
                case .wisch(let rechts): return s.wischAusloesen(rechts: rechts) ? nil : e
                case .scroll(let runter): return s.projekte.scrollSchritt(runter: runter) ? nil : e
                case .raster(let r): return s.projekte.rasterSchritt(r) ? nil : e
                case .weiter: break
                }
                // Enter öffnet die markierte Session (in der Projektliste die markierte Karte), Esc hebt die Auswahl auf.
                if !s.inSession, !s.suche.offen, s.uebersichtFrei, !zusatz, !Pfeiltasten.istPfeil(e.keyCode), s.projekte.taste(e.keyCode) { return nil }
                return e
            }
        }
        wischWaechter = NSEvent.addLocalMonitorForEvents(matching: [.scrollWheel]) { [weak self] e in
            MainActor.assumeIsolated {
                guard let s = self, e.window === s.fenster, !s.suche.offen, !s.einstellungen.offen, !s.vertrauen.offen else { return e }
                if e.phase == .began || e.phase == .mayBegin { s.wischX = 0; s.wischY = 0; s.wischFertig = false; s.wischAchse = nil; s.scroll.neueGeste() }
                // Mit Phase kommt die Geste vom Trackpad, ohne Phase vom Mausrad.
                let trackpad = !e.phase.isEmpty || !e.momentumPhase.isEmpty
                if trackpad, e.momentumPhase.isEmpty {
                    s.wischX += e.scrollingDeltaX
                    s.wischY += e.scrollingDeltaY
                    if s.wischAchse == nil, abs(s.wischX) + abs(s.wischY) > 8 { s.wischAchse = abs(s.wischX) > abs(s.wischY) ? "x" : "y" }
                }
                // Übersicht: Scrollen nach oben oder unten bewegt die Markierung. Das Scrollen selbst folgt der Markierung.
                // Steht die Markierung am Ende, scrollt die Liste normal weiter, z. B. zu den leeren Ordnern ganz unten (UebersichtScroll).
                if !s.inSession, s.uebersichtFrei {
                    if trackpad ? s.wischAchse == "y" : abs(e.scrollingDeltaY) >= abs(e.scrollingDeltaX) {
                        let p = s.projekte
                        let weiter = s.scroll.ereignis(deltaY: e.scrollingDeltaY, praezise: e.hasPreciseScrollingDeltas, trackpad: trackpad,
                                                       nachlauf: !e.momentumPhase.isEmpty,
                                                       amEnde: { p.amEnde(runter: $0) }, schritt: { _ = p.scrollSchritt(runter: $0) })
                        return weiter ? e : nil
                    }
                }
                // Wischen zur Seite: das Mausrad hat keine Phase, der Nachlauf nach dem Loslassen zählt nicht.
                guard trackpad, e.momentumPhase.isEmpty, !s.wischFertig else { return e }
                guard abs(s.wischX) > 140, abs(s.wischX) > 2.5 * abs(s.wischY) else { return e }
                s.wischFertig = true
                // Rechts = tiefer hinein, links = zurück. Die Richtung folgt Marcells Beobachtung vom 14.12.:
                // Die Geste, die der alte Code „rechts“ nannte, ist bei ihm „links“. Also gegenüber dem Vorzeichen von deltaX umgedreht.
                let rechts = e.isDirectionInvertedFromDevice ? s.wischX < 0 : s.wischX > 0
                return s.wischAusloesen(rechts: rechts) ? nil : e
            }
        }
        // Modus .common: Aktiv zählt auch weiter, während die Maus zieht oder das Fenster die Größe ändert.
        let t = Timer(timeInterval: 1, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.tick() }
        }
        RunLoop.main.add(t, forMode: .common)
        takt = t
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
            if let oben = inhalt.subviews.first(where: { $0 === sucheView || $0 === einstellungenView || $0 === vertrauenView }) {
                inhalt.addSubview(uebersicht, positioned: .below, relativeTo: oben)
            } else {
                inhalt.addSubview(uebersicht)
            }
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
        } else {
            anordnen()
        }
    }

    // Suche über allem einhängen. Beim Schließen bekommt die Session ihre Tastatur zurück.
    func sucheEinhaengen(_ an: Bool) {
        if an, sucheView.superview == nil {
            inhalt.addSubview(sucheView)
            NSLayoutConstraint.activate([
                sucheView.topAnchor.constraint(equalTo: inhalt.topAnchor),
                sucheView.bottomAnchor.constraint(equalTo: inhalt.bottomAnchor),
                sucheView.leadingAnchor.constraint(equalTo: inhalt.leadingAnchor),
                sucheView.trailingAnchor.constraint(equalTo: inhalt.trailingAnchor),
            ])
            inhalt.layoutSubtreeIfNeeded()
        } else if !an, sucheView.superview != nil {
            sucheView.removeFromSuperview()
            tastaturZurueck()
        }
    }

    // Einstellungen über allem einhängen. Beim Schließen bekommt die Session ihre Tastatur zurück.
    func einstellungenEinhaengen(_ an: Bool) {
        if an, einstellungenView.superview == nil {
            if suche.offen { suche.schliessen() }
            inhalt.addSubview(einstellungenView)
            NSLayoutConstraint.activate([
                einstellungenView.topAnchor.constraint(equalTo: inhalt.topAnchor),
                einstellungenView.bottomAnchor.constraint(equalTo: inhalt.bottomAnchor),
                einstellungenView.leadingAnchor.constraint(equalTo: inhalt.leadingAnchor),
                einstellungenView.trailingAnchor.constraint(equalTo: inhalt.trailingAnchor),
            ])
            inhalt.layoutSubtreeIfNeeded()
        } else if !an, einstellungenView.superview != nil {
            einstellungenView.removeFromSuperview()
            if inSession { tastaturZurueck() }
        }
    }

    // MARK: Reiter

    // Reiter Terminal: Terminal sichtbar, Eingabefeld über Claudes Eingabezeile. Sonst die Liste, Eingabefeld darunter.
    func anordnen() {
        guard inSession else { return }
        if chatAnordnen() { return }
        let term = reiter.aktiv == .terminal
        if terminalHalter.isHidden == term { terminalHalter.isHidden = !term }
        if reiterInhalt.isHidden != term { reiterInhalt.isHidden = term }
        let unten = term || eingabeView.isHidden ? 1 : 0
        if !inhaltUnten[unten].isActive {
            NSLayoutConstraint.deactivate(inhaltUnten)
            inhaltUnten[unten].isActive = true
        }
        if eingabeView.isHidden, terminalUnten.constant != 0 { terminalUnten.constant = 0 }
        // Reiter Terminal: Claudes Eingabe pur. Das eigene Feld bleibt im Hintergrund, ist aber unsichtbar und fängt keine Klicks.
        let feldAlpha: CGFloat = term ? 0 : 1
        if eingabeView.alphaValue != feldAlpha { eingabeView.alphaValue = feldAlpha }
        if !term {
            if !fussDecke.isHidden { fussDecke.isHidden = true }
            if eingabeMin.constant != 60 { eingabeMin.constant = 60 }
        }
    }

    func reiterGewechselt() {
        chatReiterGewechselt()
        anordnen()
        tastaturZurueck()
        DispatchQueue.main.async { [weak self] in self?.fussPruefen() }
    }

    // Druckbares Zeichen ohne Cmd/Ctrl (keine Pfeil- oder Funktionstaste).
    static func istZeichen(_ e: NSEvent) -> Bool {
        if !e.modifierFlags.intersection([.command, .control]).isEmpty { return false }
        guard let z = e.characters, !z.isEmpty else { return false }
        return z.unicodeScalars.allSatisfy { !CharacterSet.controlCharacters.contains($0) && !(0xF700...0xF8FF).contains($0.value) }
    }

    func tick() {
        sekunde += 1
        rueckfrage.laden(inSession && aktuell != nil ? sitzung.sessionID : "")
        projekte.ziehenAufraeumen()
        guard inSession, aktuell != nil else { return }
        if sekunde % 5 == 1 {
            sitzung.markieren()
            if chat == nil { sessionAbgleichen() }
        }
        sitzung.laden()
        chat?.kopf(in: sitzung)
        mitschrift.laden(sessionID: sitzung.sessionID, ordner: aktuell.flatMap { ordner[$0] } ?? "")
        let bp = "\(Sitzung.basis)/\(sitzung.sessionID).befehle.json"
        if let m = (try? FileManager.default.attributesOfItem(atPath: bp)[.modificationDate]) as? Date, m != befehleStand,
           let l = Befehle.ausDatei(bp) {
            befehleStand = m
            aktiveEingabe.befehle = l
        }
        let offen = sitzung.rueck.haken.filter { $0.value == "an" && sitzung.sendetext($0.key) != nil }.count
        if aktiveEingabe.panelAntworten != offen { aktiveEingabe.panelAntworten = offen }
        // Aktiv zählt nur, während dieses Fenster vorne ist und die Session zu sehen ist.
        // Nach 60 Sekunden ohne Eingabe pausiert die Zählung.
        if NSApp.isActive, fenster.isKeyWindow, Date().timeIntervalSince(letzteEingabe) < Fenster.leerlaufGrenze { sitzung.aktivTick(1) }
    }

    // MARK: Ansichten wechseln

    func zeigeUebersicht() {
        entwurfSichern()
        sitzungVerlassen()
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

    // Skill aus dem Rechtsklick-Menü: läuft in der Session, ohne sie zu öffnen.
    // Hintergrund-Sessions bekommen ein verstecktes Terminal (attach), beendete werden unter derselben ID versteckt fortgesetzt.
    func skillStarten(_ s: AgentSession, _ name: String) {
        let text = "/" + name
        if terminals[s.id] != nil { return skillSenden(s.id, text, rest: 60) }
        switch s.kind {
        case "background":
            starten(key: s.id, ordner: s.cwd, befehl: "attach \(q(s.kurz))")
            titel[s.id] = s.name.isEmpty ? Projekte.name(s.projekt) : s.name
            terminals[s.id]?.isHidden = !(inSession && aktuell == s.id)
            skillSenden(s.id, text, rest: 60)
        case "beendet":
            weiterfuehren(s.id, cwd: s.cwd, titel: s.name, zeigen: false) { [weak self] id in self?.skillSenden(id, text, rest: 60) }
        default:
            // Session läuft in einem anderen Terminal: nur dort ist ihre Eingabe. Öffnen wie bisher.
            oeffnen(s)
            skillSenden(s.id, text, rest: 60)
        }
    }

    func skillSenden(_ id: String, _ text: String, rest: Int) {
        guard rest > 0 else { return NSSound.beep() }
        if let t = terminals[id], let p = Fenster.puffer(t), Fenster.eingabeZeile(p) != nil {
            senden(text, an: t)
            DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) { App.sofortAbfragen() }
            return
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { [weak self] in
            MainActor.assumeIsolated { self?.skillSenden(id, text, rest: rest - 1) }
        }
    }

    // Fertige Wischgeste und Pfeil links/rechts in der Übersicht, links = zurück, rechts = hinein.
    // Session -> links -> Sessions des Projekts -> links -> Projektkarten.
    // Karten -> rechts -> markiertes Projekt -> rechts -> markierte Session (Projekte.seitwaerts).
    // Hoch und runter markiert dazwischen das Projekt oder die Session (Scroll in der Übersicht).
    func wischAusloesen(rechts: Bool) -> Bool {
        if inSession {
            guard !rechts else { return false }
            zurProjekt()
            return true
        }
        guard uebersichtFrei else { return false }
        return projekte.seitwaerts(rechts: rechts, vorgabe: aktuell.flatMap { ordner[$0] }) { sessionWieder() }
    }

    // Die Übersicht nimmt Gesten nur an, solange nirgends ein Name getippt wird.
    var uebersichtFrei: Bool {
        projekte.umbenennt == nil && projekte.benennt == nil && projekte.entwurfPfad == nil && !(fenster.firstResponder is NSText)
    }

    // Aus der Übersicht in die markierte Session. Im offenen Projekt zählt nur eine Markierung, die dort steht
    // (in der Liste oder als die Session, aus der man gerade zurückkam). Ohne sie passiert nichts.
    // Ohne offenes Projekt (Reiter „Aktiv“) ohne Markierung in die zuletzt offene.
    func sessionWieder() -> Bool {
        if let pfad = projekte.offen {
            guard let m = projekte.markiert else { return false }
            if let s = projekte.sichtbareFolge().first(where: { $0.id == m }) { projekte.sessionOeffnen?(s); return true }
            // Rückkehr aus der Session: sie kann in einer zugeklappten Gruppe oder einem anderen Projektreiter stehen.
            guard m == aktuell, let o = ordner[m], AgentSession.projekt(von: o) == pfad else { return false }
            if let s = projekte.sessions.first(where: { $0.id == m }) { projekte.sessionOeffnen?(s); return true }
            if terminals[m] != nil { zeigeSession(m); return true }
            return false
        }
        for id in [projekte.markiert, aktuell].compactMap({ $0 }) {
            if let s = projekte.sessions.first(where: { $0.id == id }) { projekte.sessionOeffnen?(s); return true }
            if terminals[id] != nil { zeigeSession(id); return true }
        }
        return false
    }

    // Zurück in die Übersicht, an die Stelle der Session, die gerade offen ist: sie ist markiert.
    // Kam sie aus dem Reiter „Aktiv“, geht es dorthin zurück, sonst in ihr Projekt.
    func zurProjekt() {
        if let k = aktuell {
            if let o = ordner[k], !(projekte.ansicht == .aktiv && projekte.offen == nil) {
                // Ordner ohne eigenes Projekt haben keine Karte: zurück geht es nach „Aktiv“.
                let pfad = AgentSession.projekt(von: o)
                if projekte.reihenfolge.contains(pfad) { projekte.offen = pfad } else { projekte.ansicht = .aktiv; projekte.offen = nil }
            }
            projekte.markiert = k
        }
        zeigeUebersicht()
    }

    // Die offene Session gilt ab jetzt als gelesen. Neue Antworten danach zeigen den Punkt „ungelesen“.
    func sitzungVerlassen() {
        guard let k = aktuell, projekte.sichtbar.contains(k) else { return }
        projekte.sichtbar.remove(k)
        projekte.gesehenSetzen(k)
    }

    // Ungesendeten Prompt der offenen Session aufheben. Leeres Feld löscht den Entwurf.
    func entwurfSichern() {
        guard let k = aktuell, terminals[k] != nil || chats[k] != nil else { return }
        let b = aktiveEingabe.bildZustand
        projekte.entwurfMerken(k, text: aktiveEingabe.entwurfText, bilder: b.pfade, zaehler: b.zaehler)
    }

    func zeigeSession(_ key: String) {
        if aktuell != key || !inSession { entwurfSichern() }
        sitzungVerlassen()
        projekte.sichtbar.insert(key)
        projekte.gesehenSetzen(key)
        for (k, t) in terminals { t.isHidden = k != key }
        aktuell = key
        Suche.merken(key)
        uebersichtEinhaengen(false)
        sitzung.wechseln(zu: key)
        sitzung.markieren()
        sitzung.laden()
        reiter.zuruecksetzen()
        dialogZ.zeigen(nil)
        eingabeGesehen = false
        vorabText = ""
        angezeigtSeit = Date()
        mitschrift.laden(sessionID: sitzung.sessionID, ordner: ordner[key] ?? "")
        eingabe.ordner = ordner[key] ?? NSHomeDirectory()
        titelSetzen()
        eingabe.befehle = Befehle.ausDatei("\(Sitzung.basis)/\(sitzung.sessionID).befehle.json") ?? Befehle.fuer(eingabe.ordner)
        befehleStand = nil
        eingabe.setzen(projekte.entwuerfe[key] ?? "")
        if let b = projekte.entwurfBilder[key] { eingabe.bilderLaden(b.pfade, zaehler: b.zaehler) } else { eingabe.bilderLeeren() }
        chatZeigen(key)
        fussPruefen()
        tastaturZurueck()
    }

    // Session aus der Projektansicht öffnen. Läuft sie in einem Fenster dieser App: nur zeigen. Hintergrund-Sessions per attach.
    // Alle anderen mit --bg --resume unter derselben ID fortsetzen, erst nach der Prüfung auf einen zweiten Prozess (Doppelstart.swift).
    func oeffnen(_ s: AgentSession) {
        if offenZeigen(s.id) { return }
        let name = s.name.isEmpty ? Projekte.name(s.projekt) : s.name
        if s.kind == "background" {
            starten(key: s.id, ordner: s.cwd, befehl: "attach \(q(s.kurz))")
            titel[s.id] = name
            return zeigeSession(s.id)
        }
        // Eine ausgeblendete Session wird wieder sichtbar.
        if s.kind == "beendet" { projekte.einblenden(s.id) }
        weiterfuehren(s.id, cwd: s.cwd, titel: name)
    }

    // Neue Sessions laufen im Hintergrund: Sie überleben einen Neustart der App und stehen in der Projektansicht.
    // Mit Namen: Claude Code bekommt ihn beim Start (--name), die Liste zeigt ihn sofort.
    func neueSession(in ordner: String, gruppe: String? = nil, name: String? = nil) {
        // Chat-Ansicht AN: neue Session ohne Terminal direkt als Chat.
        // Der Chat (claude -p) überspringt Claudes Vertrauensfrage: vorher selbst fragen.
        if AppEinstellungen.shared.chatAnsicht {
            return mitVertrauen(ordner) { [weak self] in self?.chatNeu(ordner: ordner, gruppe: gruppe, name: name) }
        }
        hintergrund(ordner: ordner, fortsetzen: nil, titel: name ?? Projekte.name(ordner), gruppe: gruppe, name: name)
    }

    // Jeder Hintergrund-Start: erst das Vertrauen, sonst bricht claude --bg ab.
    func hintergrund(ordner: String, fortsetzen id: String?, titel name: String, gruppe: String? = nil, name sessionName: String? = nil,
                     zeigen: Bool = true, abbruch: (() -> Void)? = nil, danach: ((String) -> Void)? = nil) {
        mitVertrauen(ordner, abbruch: abbruch) { [weak self] in
            self?.hintergrundStarten(ordner: ordner, fortsetzen: id, titel: name, gruppe: gruppe, name: sessionName,
                                     zeigen: zeigen, nachgefragt: false, abbruch: abbruch, danach: danach)
        }
    }

    // abbruch: Fortsetzen gescheitert (auch: Kopie statt derselben ID, sofort wieder entfernt). Dazu immer ein Ton.
    // nachgefragt: Claude hat den Start schon einmal wegen fehlenden Vertrauens abgelehnt.
    private func hintergrundStarten(ordner: String, fortsetzen id: String?, titel name: String, gruppe: String?, name sessionName: String?,
                                    zeigen: Bool, nachgefragt: Bool, abbruch: (() -> Void)?, danach: ((String) -> Void)?) {
        // Ansicht und Fokus zum Zeitpunkt des Klicks. Der Start dauert Sekunden: hat man inzwischen die Ansicht gewechselt
        // oder tippt in einem Feld, entsteht die Session nur im Hintergrund und reißt nichts an sich.
        let startAnsicht = ansichtStand()
        let startTippt = fenster.firstResponder is NSText
        // Fortsetzen: ein zweiter Klick während des Starts startet nichts (Doppelstart.swift).
        if let id { guard Fenster.imStart.insert(id).inserted else { return } }
        // Sterne der Kopfleiste nur für eine neue Session, hier auf dem Hauptthread gelesen.
        let sterne = id == nil ? StandardSterne.shared.stand : StandardStart.Stand()
        DispatchQueue.global(qos: .userInitiated).async {
            let neu = ClaudeAufruf.hintergrund(ordner: ordner, fortsetzen: id, name: sessionName, sterne: sterne)
            let kopie = ClaudeAufruf.kopieGeblieben
            DispatchQueue.main.async {
                MainActor.assumeIsolated {
                    if let id { Fenster.imStart.remove(id) }
                    let springen = zeigen && self.ansichtStand() == startAnsicht && (startTippt || !(self.fenster.firstResponder is NSText))
                    guard let neu else {
                        // Claude lehnt trotz Prüfung ab: einmal fragen und neu versuchen.
                        if ClaudeAufruf.nichtVertraut, !nachgefragt {
                            return self.mitVertrauen(ordner, immer: true, abbruch: abbruch) { [weak self] in
                                self?.hintergrundStarten(ordner: ordner, fortsetzen: id, titel: name, gruppe: gruppe, name: sessionName,
                                                         zeigen: zeigen, nachgefragt: true, abbruch: abbruch, danach: danach)
                            }
                        }
                        // Danach eine neue Session sichtbar starten: Claudes Vertrauens-Dialog steht dann im Terminal.
                        if ClaudeAufruf.nichtVertraut, id == nil { return self.sichtbarStarten(ordner: ordner, titel: name, name: sessionName, zeigen: springen) }
                        // Kopie, die `claude rm` behalten hat: nicht zeigen.
                        if let k = kopie { self.projekte.ausblenden(k) }
                        NSSound.beep()
                        abbruch?()
                        return App.sofortAbfragen()
                    }
                    // Der Name steht schon beim Start (--name): kein nachträgliches Umbenennen beim Einsortieren.
                    if let g = gruppe { self.projekte.legen(neu.voll, inGruppe: g, pfad: ordner, umbenennen: false) }
                    if let n = sessionName { self.projekte.namen[neu.voll] = n }
                    if self.terminals[neu.voll] == nil {
                        self.starten(key: neu.voll, ordner: ordner, befehl: "attach \(self.q(neu.kurz))")
                        self.titel[neu.voll] = name
                        if !springen { self.terminals[neu.voll]?.isHidden = true }
                    }
                    if springen { self.zeigeSession(neu.voll) }
                    danach?(neu.voll)
                    App.sofortAbfragen()
                }
            }
        }
    }

    // Welche Ansicht gerade offen ist: Übersicht oder Session, und darin Projekt und Session.
    func ansichtStand() -> String { "\(inSession)|\(aktuell ?? "-")|\(projekte.offen ?? "-")" }

    func sichtbarStarten(ordner: String, titel name: String, name sessionName: String? = nil, zeigen: Bool = true) {
        let id = UUID().uuidString.lowercased()
        // Neue Session: Sterne der Kopfleiste als Flags (StandardStart), Testschalter mit Vorrang.
        let flags = StandardStart.neu(StandardSterne.shared.stand, ordner: ordner).map { q($0) + " " }.joined()
        starten(key: id, ordner: ordner, befehl: flags + "--session-id \(q(id))" + (sessionName.map { " --name \(q($0))" } ?? ""))
        if let n = sessionName { projekte.namen[id] = n }
        titel[id] = name
        if zeigen { zeigeSession(id) } else { terminals[id]?.isHidden = true }
        App.sofortAbfragen()
    }

    // Start mit --resume <id> (Aufruf von außen): wie jedes Fortsetzen im Hintergrund unter derselben ID.
    func fortsetzen(_ id: String, ordner: String) {
        if offenZeigen(id) { return }
        weiterfuehren(id, cwd: ordner, titel: Projekte.name(ordner))
    }

    func q(_ s: String) -> String { "'" + s.replacingOccurrences(of: "'", with: "'\\''") + "'" }

    // Feste Farben der gerade geltenden Variante: Grund unter Terminal und Chat, Terminalfarben aller Sessions.
    func designAnwenden() {
        let grund = Design.ns(Design.t.terminalGrund).cgColor
        for v in [inhalt, fussDecke, chatHalter] { v.layer?.backgroundColor = grund }
        for t in terminals.values { terminalFarben(t) }
    }

    func starten(key: String, ordner: String, befehl: String) {
        let t = OrchesterTerminal(frame: terminalHalter.bounds)
        // Reiter Terminal: reines Terminal, Text und Einfügen gehen an Claude, nie ins eigene Feld.
        t.gesperrt = { [weak self] in self.map { !$0.eingabeView.isHidden && $0.aktuell == key && $0.reiter.aktiv != .terminal } ?? false }
        t.textUmleiten = { [weak self] text in self?.eingabe.textWeiter(text) }
        t.einfuegenUmleiten = { [weak self] in self?.eingabe.einfuegen() }
        t.font = NSFont.monospacedSystemFont(ofSize: 13, weight: .regular)
        terminalFarben(t)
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
        if chatAktion(art, wert) { return }
        switch art {
        case "uebersicht": zurProjekt()
        case "neuesession": neueSessionBenennen()
        // Nur für diese Session: Claude speichert /model und /effort sonst als Standard, NurSitzung setzt das zurück.
        case "modell", "effort":
            let befehl = art == "modell" ? "model" : "effort"
            if !sitzung.sessionID.isEmpty { NurSitzung.beobachten(befehl, befehlPfad: Sitzung.befehlPfad(sitzung.sessionID)) }
            sitzung.befehl(befehl, wert)
        case "modus": modusSetzen(wert, rest: 8)
        default: break
        }
        if art != "uebersicht", art != "neuesession", let t = terminal { fenster.makeFirstResponder(t) }
    }

    // Grünes Plus der Kopfleiste: in die Projektansicht des Ordners der offenen Session springen und dort den Namen abfragen.
    // Die Session entsteht erst mit Enter (Projekte.entwurfFertig). Ordner ohne eigene Karte bekommen eine, sonst gäbe es keine Zeile.
    func neueSessionBenennen() {
        guard let k = aktuell, let o = ordner[k] else { return NSSound.beep() }
        let pfad = AgentSession.projekt(von: o)
        projekte.hinzufuegen(pfad)
        zurProjekt()
        projekte.ansicht = .projekte
        projekte.offen = pfad
        projekte.entwurfBeginnen(pfad, gruppe: nil)
    }

    // Claude Code kennt für den Modus nur das Weiterschalten (Shift+Tab): so oft drücken, bis der gewählte Modus gemeldet wird.
    // `key` ist die Session, für die der Wechsel gestartet wurde: wird inzwischen eine andere gezeigt, hört er auf.
    func modusSetzen(_ ziel: String, rest: Int, key: String? = nil) {
        guard rest > 0, inSession, let k = key ?? aktuell, aktuell == k, let t = terminals[k], sitzung.modusLesen() != ziel else { return }
        t.send(txt: "\u{1b}[Z")
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.3) { [weak self] in
            MainActor.assumeIsolated { self?.modusSetzen(ziel, rest: rest - 1, key: k) }
        }
    }

    // MARK: Eigenes Eingabefeld

    // Tastatur dorthin, wo geschrieben werden soll: ins eigene Eingabefeld, bei Claudes Dialogen ins Terminal.
    func tastaturZurueck() {
        guard inSession else { return }
        if chat != nil { return chatTastatur() }
        if !eingabeView.isHidden, reiter.aktiv != .terminal { eingabe.fokus() } else if let t = terminal { fenster.makeFirstResponder(t) }
    }

    // Text als Bracketed Paste an Claude, danach Enter. Bilder liegen schon in Claudes Eingabe (Ctrl+V beim Einfügen).
    // Nicht, solange statt Claudes Eingabezeile ein Dialog steht: Enter bestätigte dort die Freigabe.
    @discardableResult
    func senden(_ text: String, an ziel: LocalProcessTerminalView? = nil) -> Bool {
        guard let t = ziel ?? terminal, sendenErlaubt(t) else { return false }
        if !text.isEmpty {
            let paste = Fenster.puffer(t)?.bracketedPasteMode ?? true
            t.send(txt: paste ? "\u{1b}[200~" + text + "\u{1b}[201~" : text.replacingOccurrences(of: "\n", with: " "))
        }
        // Das Terminal ist festgehalten, nicht die gerade offene Session. Enter nur, wenn dort weiter Claudes Eingabezeile steht.
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.12) { [weak self] in
            MainActor.assumeIsolated {
                guard let s = self, s.sendenErlaubt(t) else { return }
                t.send(txt: "\r")
            }
        }
        return true
    }

    // Claudes Eingabezeile ist da (kein Dialog). Ist der Puffer nicht lesbar, gilt Senden wie bisher als erlaubt.
    func sendenErlaubt(_ t: LocalProcessTerminalView?) -> Bool {
        guard let t else { return false }
        guard let p = Fenster.puffer(t) else { return true }
        return Fenster.eingabeZeile(p) != nil
    }

    // Tippen in den ersten Sekunden, bevor Claudes Eingabezeile und damit das eigene Feld da sind: Zeichen und Löschen merken wir uns.
    // Nicht bei Dialogen (Vertrauensfrage, Auswahl) und nicht, wenn das Feld schon einmal da war: dort braucht Claude die Tasten.
    func vorabAbfangen(_ e: NSEvent) -> Bool {
        guard !eingabeGesehen, dialogKarte.isHidden, Date().timeIntervalSince(angezeigtSeit) < 6,
              e.modifierFlags.intersection([.command, .control, .option]).isEmpty,
              let t = terminal, let p = Fenster.puffer(t) else { return false }
        let z = Fenster.zeilen(p)
        guard TerminalDialog.lesen(z) == nil, !Fenster.agentsAnsicht(z) else { return false }
        if e.keyCode == 51 {
            if !vorabText.isEmpty { vorabText.removeLast() }
            return true
        }
        guard Fenster.istZeichen(e), let c = e.characters else { return false }
        vorabText += c
        return true
    }

    // Pfeil links geht nur an Claude, wenn dort sicher etwas anderes passiert als die Agents-Ansicht (Pfeiltasten.linksAnClaude):
    // Dialog, offene Agents-Ansicht, Text links von der Schreibstelle. Sonst, auch wenn der Puffer nicht lesbar ist, nimmt die App die Taste.
    func pfeilLinksAbfangen(_ t: LocalProcessTerminalView) -> Bool {
        guard let p = Fenster.puffer(t) else { return true }
        return Pfeiltasten.linksAnClaude(Fenster.bild(p)) == nil
    }

    func fehltNochmal() -> Int {
        fehltSeit += 1
        return fehltSeit
    }

    static func istRand(_ z: String) -> Bool { TerminalStatus.istRand(z) }

    // Claudes Eingabezeile: zwei waagrechte Linien, dazwischen eine Zeile mit „❯“ (keine nummerierte Auswahl).
    // Gibt die Zeile der oberen Linie zurück. nil = gerade ein Dialog (Freigabe, Frage, Auswahl): dann bleibt das Terminal bedienbar.
    // Claudes Agents-Ansicht im Terminal (Liste aller Hintergrund-Sessions). Sie hat eine eigene ❯-Zeile, ist aber keine Eingabe.
    // Die Prüfungen rechnen auf einer Kopie der Zeilen (`zeilen`), die unter terminalLock entsteht: SwiftTerms Lesethread ändert den Puffer parallel.
    static func agentsAnsicht(_ p: Terminal) -> Bool { agentsAnsicht(zeilen(p)) }

    static func agentsAnsicht(_ zeilen: [String]) -> Bool { TerminalStatus.agentsMarke(zeilen) != nil }

    static func eingabeZeile(_ p: Terminal) -> Int? { eingabeZeile(zeilen(p)) }

    static func eingabeZeile(_ zeilen: [String]) -> Int? {
        guard let r = TerminalStatus.eingabeRahmen(zeilen), !agentsAnsicht(zeilen) else { return nil }
        return r.oben
    }

    // MARK: Zeile unter der Eingabe abdecken

    // Alle sichtbaren Zeilen gebündelt unter der Sperre lesen (eine Sperre je Aufruf, nie verschachtelt).
    static func zeilen(_ p: Terminal) -> [String] {
        p.terminalLock.withLock {
            (0..<p.rows).map { p.getLine(row: $0)?.translateToString(trimRight: true) ?? "" }
        }
    }

    // Für Pfeil links: Zeilen, je Zeile die erste invertierte Zelle (Claudes Schreibstelle) und der Terminal-Cursor, wenn er
    // sichtbar ist. Ob er sichtbar ist, gibt SwiftTerm nicht öffentlich heraus: per Spiegelung, sonst gilt er als unsichtbar.
    static func bild(_ p: Terminal) -> Pfeiltasten.Bild {
        p.terminalLock.withLock {
            var zeilen: [String] = []
            var invers: [Int: Int] = [:]
            for r in 0..<p.rows {
                guard let l = p.getLine(row: r) else { zeilen.append(""); continue }
                zeilen.append(l.translateToString(trimRight: true))
                for c in 0..<min(l.count, p.cols) where l[c].attribute.style.contains(.inverse) {
                    invers[r] = c
                    break
                }
            }
            let versteckt = Mirror(reflecting: p).children.first { $0.label == "cursorHidden" }?.value as? Bool ?? true
            let c = p.getCursorLocation()
            return Pfeiltasten.Bild(zeilen: zeilen, invers: invers, cursor: versteckt ? nil : (zeile: c.y, spalte: c.x))
        }
    }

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

    // So viel rückt das Terminal nach oben, wenn das Feld höher ist als Claudes Eingabebereich. Immer ganze Zeilen:
    // dann bleibt Claudes Bereich gleich hoch, und die Zeile über dem Feld ist ganz sichtbar.
    static func terminalAbzug(feld: CGFloat, claude: CGFloat, zeile: CGFloat) -> CGFloat {
        guard zeile > 0, feld > claude + 0.5 else { return 0 }
        return ceil((feld - claude - 0.5) / zeile) * zeile
    }

    func fussPruefen() {
        // Der Puffer wird einmal gebündelt unter der Sperre kopiert, alle Prüfungen darunter rechnen auf der Kopie.
        let z: [String] = inSession ? (terminal.flatMap { Fenster.puffer($0) }.map { Fenster.zeilen($0) } ?? []) : []
        // Ohne Prozess (beendete Session): der Chat zeigt kein „arbeitet“ und keine alte Terminal-Arbeitszeile.
        let ohneProzess = inSession && terminal == nil
        if mitschrift.beendet != ohneProzess { mitschrift.beendet = ohneProzess }
        if ohneProzess, mitschrift.terminalStatus != nil { mitschrift.terminalStatus = nil }
        guard inSession, let t = terminal, z.count > 2 else {
            if !fussDecke.isHidden { fussDecke.isHidden = true }
            if !eingabeView.isHidden { eingabeView.isHidden = true }
            return
        }
        // Arbeitet Claude, zeigt der Chat dieselbe Zeile wie das Terminal.
        let arbeit = TerminalStatus.arbeitsZeile(z)
        if mitschrift.terminalStatus != arbeit { mitschrift.terminalStatus = arbeit }
        // Eigenes Eingabefeld über Claudes Eingabebereich legen, solange es den gibt.
        let zh = Fenster.zeilenHoehe(t.font)
        if let oben = Fenster.eingabeZeile(z) {
            fehltSeit = 0
            eingabeGesehen = true
            // Genau ab Claudes oberem Rand. Ein Zuschlag schnitt die Zeile darüber an (Hinweise wie „Auto-update failed“).
            let h = ceil(t.bounds.height - CGFloat(oben) * zh)
            if reiter.aktiv == .terminal {
                // Reines Terminal: nichts kürzen, Claudes Eingabe zeigt sich ganz.
                if terminalUnten.constant != 0 { terminalUnten.constant = 0 }
            }
            if eingabeView.isHidden {
                eingabeView.isHidden = false
                if reiter.aktiv != .terminal, fenster.firstResponder === t || fenster.firstResponder === fenster { eingabe.fokus() }
                if !vorabText.isEmpty, reiter.aktiv != .terminal { eingabe.textWeiter(vorabText); vorabText = "" }
            }
        } else if !eingabeView.isHidden, Fenster.agentsAnsicht(z) || fehltNochmal() >= 4 {
            // Erst nach 1 Sekunde ohne Eingabezeile ausblenden: beim Neuzeichnen fehlt sie kurz, Tippen darf dann nicht ins Terminal fallen.
            let hatteFokus = eingabe.hatFokus
            eingabeView.isHidden = true
            if hatteFokus {
                fenster.makeFirstResponder(t)
                // Wer gerade tippt, soll mit dem nächsten Enter keine aufgesprungene Freigabe bestätigen.
                tastenSperreBis = Date().addingTimeInterval(1.5)
            }
        }
        // Dialog = Claudes Eingabezeile fehlt. Direkt nach dem Öffnen erst nach 4 s, sonst springt jeder Start kurz aufs Terminal.
        let istDialog = eingabeView.isHidden && (eingabeGesehen || Date().timeIntervalSince(angezeigtSeit) > 4)
        // Auswahldialog lesbar: eigene Karte, kein Sprung ins Terminal. Sonst wie bisher aufs Terminal.
        dialogZ.zeigen(istDialog && reiter.aktiv != .terminal && rueckfrage.frage == nil && !Fenster.agentsAnsicht(z) ? TerminalDialog.lesen(z) : nil)
        reiter.dialogSetzen(istDialog && dialogZ.dialog == nil)
        anordnen()
        let zeile = z.last ?? ""
        let decken = false && Fenster.istModusZeile(zeile)   // Reines Terminal: Claudes Modus-Zeile bleibt sichtbar
        if decken {
            // Die Zeilen stehen von oben: die letzte beginnt bei (Zeilen − 1) × Zeilenhöhe. Alles darunter abdecken.
            let hoehe = t.bounds.height
            let zh = min(max(Fenster.zeilenHoehe(t.font), hoehe / CGFloat(z.count + 1)), hoehe / CGFloat(z.count))
            let h = ceil(hoehe - CGFloat(z.count - 1) * zh) + 3
            if abs(fussHoehe.constant - h) > 0.5 { fussHoehe.constant = h }
        }
        if fussDecke.isHidden == decken { fussDecke.isHidden = !decken }
    }

    // MARK: Session im Terminal erkennen

    // In einem angehängten Terminal kann man mit ← in Claudes Agents-Ansicht wechseln und eine andere Session öffnen.
    func sessionAbgleichen() {
        guard let key = aktuell else { return }
        let t = titel[key] ?? ""
        // Passt der Name der aktuellen Session noch zum Titel, wird nie gewechselt (mehrere Sessions können denselben Namen tragen).
        // Gewechselt wird nur, wenn der Titel den Namen genau EINER anderen Session trägt.
        if Sitzung.passtZumTitel(id: sitzung.sessionID, name: sitzung.name, titel: t) { return }
        if let id = Sitzung.sessionFuerTitel(t, aktuell: sitzung.sessionID, eigenerName: sitzung.name), id != sitzung.sessionID {
            sitzung.wechseln(zu: id)
        } else if let id = eigeneSession() {
            sitzung.wechseln(zu: id)
        } else if sitzung.sessionID != key, !sitzung.name.isEmpty, !t.isEmpty {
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
        // Ungesendeten Prompt der Session aufheben, solange ihr Terminal noch eingetragen ist und aktuell gesetzt ist.
        if k == aktuell { entwurfSichern() }
        source.removeFromSuperview()
        terminals[k] = nil
        titel[k] = nil
        if k == aktuell {
            aktuell = nil
            sitzung.markeEntfernen()
            zeigeUebersicht()
        }
    }

    // Session dieses Fensters wirklich beenden: Terminalprozess beenden oder Chat schließen. Liefert false, wenn sie hier nicht läuft.
    @discardableResult
    func vordergrundBeenden(_ id: String) -> Bool {
        let terminal = terminals[id], modell = chats[id]
        guard terminal != nil || modell != nil else { return false }
        if aktuell == id {
            aktuell = nil
            sitzung.markeEntfernen()
            zeigeUebersicht()
        }
        titel[id] = nil
        if let t = terminal {
            terminals[id] = nil   // so springt processTerminated nicht ein zweites Mal in die Übersicht
            t.removeFromSuperview()
            t.terminate()
        }
        if let m = modell {
            m.ende = nil
            chatEntfernen(id)
            m.schliessen(frist: 1)
        }
        return true
    }

    // MARK: Fenster

    func zeigen() {
        fenster.center()
        fenster.makeKeyAndOrderFront(nil)
        fenster.makeFirstResponder(nil) // kein Fokusrahmen auf irgendeinem Knopf
    }

    func windowWillClose(_ n: Notification) {
        // Vor allem anderen: danach sind aktuell und Terminals nicht mehr verlässlich.
        entwurfSichern()
        sitzungVerlassen()
        takt?.invalidate()
        fussTakt?.invalidate()
        sitzung.aktivSpeichern()
        sitzung.markeEntfernen()
        if let b = beobachter { NotificationCenter.default.removeObserver(b) }
        if let k = klickWaechter { NSEvent.removeMonitor(k) }
        if let k = eingabeWaechter { NSEvent.removeMonitor(k) }
        if let k = tastenWaechter { NSEvent.removeMonitor(k) }
        if let k = sucheWaechter { NSEvent.removeMonitor(k) }
        if let k = wischWaechter { NSEvent.removeMonitor(k) }
        for t in terminals.values { t.terminate() }
        chatsSchliessen()
        try? FileManager.default.removeItem(atPath: "\(Sitzung.basis)/fenster-\(sitzung.fenster).session")
        App.fenster.removeAll { $0 === self }
    }
}

@MainActor
final class App: NSObject, NSApplicationDelegate {
    static var fenster: [Fenster] = []
    var aussehen: AnyCancellable?   // Einstellung „Aussehen“ auf die App legen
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
        Bilderablage.starten()   // Bilder in /tmp/theorchestrator/bilder, älter als 7 Tage werden gelöscht
        signaleAbfangen()        // kill/SIGTERM endet wie Cmd+Q (Doppelstart.swift)
        aussehen = Design.folgen()   // vor dem ersten Fenster, sonst startet das Terminal in falschen Farben
        App.laufend = self
        projekte.sessionOeffnen = { [weak self] s in self?.vorn?.oeffnen(s) }
        projekte.verlaufLaden = { App.laufend?.verlaufAbfragen() }
        projekte.neueSessionInGruppe = { [weak self] o, g, name in self?.vorn?.neueSession(in: o, gruppe: g, name: name) }
        projekte.skillStarten = { [weak self] s, name in self?.vorn?.skillStarten(s, name) }
        // Beenden: Hintergrund-Session anhalten und aus Claudes Liste nehmen. Ein offenes Fenster dazu schließt sich von selbst.
        projekte.beenden = { [weak self] s in
            DispatchQueue.global(qos: .userInitiated).async {
                _ = ClaudeAufruf.ausfuehren(["stop", s.kurz])
                _ = ClaudeAufruf.ausfuehren(["rm", s.kurz])
                // Ergebnis prüfen: `claude rm` behält die Session zum Beispiel bei ungesicherten Änderungen im Worktree.
                // Steht sie danach noch in Claudes Liste, ist das Beenden gescheitert und sie bleibt sichtbar.
                let daten = ClaudeAufruf.ausfuehren(["agents", "--json", "--all"])
                let gueltig = daten.firstIndex(of: UInt8(ascii: "[")).map { (try? JSONSerialization.jsonObject(with: daten[$0...])) is [Any] } ?? false
                let bleibt = gueltig ? AgentSession.lesen(daten).contains { $0.id == s.id } : true
                DispatchQueue.main.async {
                    MainActor.assumeIsolated {
                        if bleibt { self?.projekte.einblenden(s.id); NSSound.beep() }
                        App.sofortAbfragen()
                    }
                }
            }
        }
        // Vordergrund-Sessions (Terminal) und Chats: den Prozess im Fenster wirklich beenden, nicht nur ausblenden.
        projekte.vordergrundBeenden = { s in
            for f in App.fenster where f.vordergrundBeenden(s.id) { break }
            App.sofortAbfragen()
        }
        // Laufende (arbeitende oder wartende) Session: /rename über den Mod, der die Datei dort abholt.
        // Ruhende und beendete Sessions holen nichts ab: Namenseintrag direkt im Verlauf.
        projekte.umbenennen = { s, name in
            if s.beendet || !(s.arbeitet || s.wartet) {
                if !Verlauf.umbenennen(id: s.id, cwd: s.cwd, name: name) { NSSound.beep() }
            } else {
                Sitzung.befehlSchreiben(sessionID: s.id, "rename", name)
            }
            DispatchQueue.main.asyncAfter(deadline: .now() + 3) { App.sofortAbfragen() }
        }
        projekte.neueSession = { [weak self] o, name in self?.vorn?.neueSession(in: o, name: name) }
        projekte.ordnerWaehlen = { [weak self] in self?.ordnerHinzufuegen(nil) }
        projekte.sucheOeffnen = { [weak self] in self?.vorn?.suche.oeffnen() }
        projekte.einstellungenOeffnen = { [weak self] in self?.vorn?.einstellungen.umschalten() }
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
            if let r = resume { f.fortsetzen(r, ordner: o) } else { projekte.offen = AgentSession.projekt(von: o) }
        }
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ s: NSApplication) -> Bool { true }

    // Cmd+Q (auch SIGTERM/SIGHUP/SIGINT, letztes Fenster zu): Entwürfe (Text und Bildpfade) aller Fenster sichern, bevor die App endet.
    // Danach die Chat-Prozesse (auch aus schon geschlossenen Fenstern) nach der Einstellung „Cmd+Q beendet Chats“:
    // an: synchron beenden. aus (Standard): kein Signal, nur stdin zu. Ein Chat im Zug rechnet ihn als Waise zu Ende.
    // Hintergrund-Sessions laufen ohnehin weiter, ihr attach im Terminal endet mit der App.
    func applicationWillTerminate(_ n: Notification) {
        for f in App.fenster { f.entwurfSichern() }
        projekte.entwuerfeSichern()
        Kindprozesse.appEnde(beenden: AppEinstellungen.shared.cmdQBeendetChats)
    }

    // Sessions aller Projekte holen, ohne die Oberfläche zu blockieren.
    static weak var laufend: App?
    static func sofortAbfragen() { laufend?.abfragen() }

    // Laufende Sessions aus `claude agents`, dazu beendete aus den Verläufen der Projektordner (letzte 7 Tage).
    func abfragen() {
        verlaufAbfragen()
        if abfrageLaeuft { return }
        abfrageLaeuft = true
        let ordner = projekte.reihenfolge
        let warten = Fenster.wartenAuf
        let chatsVorher = App.fenster.flatMap { $0.chatSessions() }
        DispatchQueue.global(qos: .utility).async {
            Rueckfrage.lebenszeichen()
            let daten = ClaudeAufruf.ausfuehren(["agents", "--json", "--all"])
            // Gültig ist die Antwort nur als JSON-Liste (auch leer). Fehler oder leere Ausgabe wegen Fehler lassen die Liste stehen.
            let gueltig = daten.firstIndex(of: UInt8(ascii: "[")).map { (try? JSONSerialization.jsonObject(with: daten[$0...])) is [Any] } ?? false
            // Waisen (Chats aus einem früheren App-Lauf, rechnen ihren Zug zu Ende) und Sessions, auf deren Waise die App wartet: „arbeitet“.
            let liste = SessionListe.arbeitend(Rueckfrage.wartend(AgentSession.lesen(daten)), ids: warten.union(SessionProzesse.waisen(agents: daten)))
            let ende = gueltig ? Verlauf.beendet(projekte: ordner, laufend: Set(liste.map(\.id))) : []
            let zusatz = SessionZusatz.lesen(liste + ende)
            // Eigene Titel aus den Verläufen (nur das Neue seit dem letzten Lesen): sie gehen vor den Namen aus `claude agents`.
            let eigene = EigenerTitel.lesen(fuer: liste + chatsVorher)
            DispatchQueue.main.async {
                MainActor.assumeIsolated {
                    self.abfrageLaeuft = false
                    // Chats laufen als eigener Prozess und kommen aus den Fenstern dazu. Jede ID nur einmal, die laufende gewinnt:
                    // `claude agents` meldet zwei Prozesse auf einer ID zweimal, ein Chat kann zugleich dort stehen.
                    let chatListe = App.fenster.flatMap { $0.chatSessions() }
                    if gueltig {
                        let roh = SessionListe.entdoppeln(agents: liste, beendet: ende, chats: chatListe)
                        self.projekte.setzen(EigenerTitel.anwenden(roh, titel: eigene))
                        Benachrichtigung.geteilt.pruefen(self.projekte.sessions, projekte: self.projekte)
                        self.projekte.zusatzSetzen(kontext: zusatz.kontext, antwort: zusatz.antwort)
                        self.projekte.aktivZeitenLesen()   // Aktivzeit je Session für die Übersicht
                    }
                }
            }
        }
    }

    // Reiter Resume: alle Verläufe des offenen Projekts. Eigener Thread, der erste Aufbau großer Projekte dauert Sekunden.
    var verlaufLaeuft = false
    func verlaufAbfragen() {
        guard let pfad = projekte.resumePfad, !verlaufLaeuft else { return }
        verlaufLaeuft = true
        DispatchQueue.global(qos: .utility).async {
            let t0 = Date()
            let alle = Verlauf.alle(pfad: pfad)
            if ProcessInfo.processInfo.environment["LEITSTAND_PROBE"] != nil { print("probe: verlauf alle=\(alle.count) in \(Int(Date().timeIntervalSince(t0) * 1000)) ms") }
            DispatchQueue.main.async {
                MainActor.assumeIsolated {
                    self.verlaufLaeuft = false
                    if self.projekte.verlaufAlle[pfad] != alle { self.projekte.verlaufAlle[pfad] = alle }
                    self.projekte.aktivZeitenLesen()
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
            projekte.offen = AgentSession.projekt(von: u.path)
            vorn?.zeigeUebersicht()
            // Neues Projekt: gleich nach dem Vertrauen fragen. Bei „Nein“ kommt die Frage beim Start einer Session wieder.
            vorn?.mitVertrauen(u.path) {}
        }
    }

    @objc func suchen(_ sender: Any?) { vorn?.suche.umschalten() }

    @objc func einstellungenOeffnen(_ sender: Any?) { vorn?.einstellungen.umschalten() }

    @objc func zurUebersicht(_ sender: Any?) {
        projekte.offen = nil
        vorn?.zeigeUebersicht()
    }

    // Tasten in einer offenen Session: „roh:links“ geht direkt ins Terminal, „links“, „runter“, „hoch“, „enter“ über den Tastenweg der App.
    // Nach jedem Schritt: Bildschirmende, Eingabefeld, Agents-Ansicht, offene Session.
    func tastentest(_ f: Fenster, _ schritte: [String]) {
        let codes: [String: (UInt16, String)] = ["links": (123, "\u{F702}"), "rechts": (124, "\u{F703}"), "runter": (125, "\u{F701}"), "hoch": (126, "\u{F700}"), "enter": (36, "\r")]
        func schritt(_ i: Int) {
            guard i < schritte.count else { return }
            let s = schritte[i]
            if s.hasPrefix("tippe:") { f.eingabe.textWeiter(String(s.dropFirst(6))) }
            else if s == "uebersicht" { f.zurProjekt() }
            else if s == "leeren" { f.eingabe.setzen("") }
            else if s == "wieder" { _ = f.sessionWieder() }
            else if s == "terminal" { f.reiter.waehlen(.terminal) }
            else if s.hasPrefix("zug:"), let t = f.terminal, let r = Int(s.dropFirst(4)) {
                // Zieht mit der Maus über Zeile r von Spalte 0 bis 30.
                let zh = Fenster.zeilenHoehe(t.font), bw = t.bounds.width / CGFloat(max(1, Fenster.puffer(t)?.cols ?? 80))
                let y = t.bounds.height - (CGFloat(r) + 0.5) * zh
                for (typ, x) in [(NSEvent.EventType.leftMouseDown, 2.0), (.leftMouseDragged, bw * 15), (.leftMouseDragged, bw * 30), (.leftMouseUp, bw * 30)] {
                    if let e = NSEvent.mouseEvent(with: typ, location: t.convert(NSPoint(x: x, y: y), to: nil), modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
                                                  windowNumber: f.fenster.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: typ == .leftMouseUp ? 0 : 1) {
                        // Wie das Fenster: Ansicht per hitTest wählen. Das unsichtbare Probefenster stellt Mausereignisse selbst nicht zu.
                        let ziel = f.fenster.contentView?.hitTest(f.fenster.contentView!.convert(e.locationInWindow, from: nil))
                        if typ == .leftMouseDown { print("  zug: getroffen=\(ziel.map { String(describing: type(of: $0)) } ?? "-")") }
                        guard let ot = ziel as? OrchesterTerminal else { continue }
                        switch typ {
                        case .leftMouseDown: ot.mouseDown(with: e)
                        case .leftMouseDragged: ot.mouseDragged(with: e)
                        default: ot.mouseUp(with: e)
                        }
                    }
                }
            }
            else if s.hasPrefix("roh:"), let t = f.terminal {
                t.send(txt: ["links": "\u{1b}[D", "runter": "\u{1b}[B", "hoch": "\u{1b}[A", "enter": "\r"][String(s.dropFirst(4))] ?? "")
            } else if let (code, z) = codes[s] {
                if let t = f.terminal { f.fenster.makeFirstResponder(t) }
                if let e = NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [.numericPad, .function], timestamp: ProcessInfo.processInfo.systemUptime,
                                            windowNumber: f.fenster.windowNumber, context: nil, characters: z, charactersIgnoringModifiers: z, isARepeat: false, keyCode: code) {
                    NSApp.postEvent(e, atStart: false)
                }
            }
            DispatchQueue.main.asyncAfter(deadline: .now() + 2.5) {
                MainActor.assumeIsolated {
                    let p = f.terminal.flatMap { Fenster.puffer($0) }
                    let z = p.map { Fenster.zeilen($0).filter { !$0.trimmingCharacters(in: .whitespaces).isEmpty }.suffix(8) } ?? []
                    print("tastentest \(i) \(s): feld=[\(f.eingabe.text)] entwurf=[\(f.aktuell.flatMap { f.projekte.entwuerfe[$0] } ?? "-")] inSession=\(f.inSession) aktuell=\(f.aktuell?.prefix(8) ?? "-") terminals=\(f.terminals.count) eingabeSichtbar=\(!f.eingabeView.isHidden) eingabeZeile=\(p.flatMap { Fenster.eingabeZeile($0) }.map(String.init) ?? "-") agents=\(p.map { Fenster.agentsAnsicht($0) } ?? false) auswahl=[\(f.terminal?.getSelection() ?? "-")] mausBericht=\(f.terminal?.allowMouseReporting ?? false)")
                    if let t = f.terminal, let p, let oben = Fenster.eingabeZeile(p), !f.eingabeView.isHidden {
                        let rand = t.convert(NSPoint(x: 0, y: t.bounds.height - CGFloat(oben) * Fenster.zeilenHoehe(t.font)), to: f.inhalt).y
                        print("  feldOben=\(f.eingabeView.frame.maxY) claudeRandOben=\(rand) reiter=\(f.reiter.aktiv)")
                    }
                    print(z.map { "  | " + $0 }.joined(separator: "\n"))
                    schritt(i + 1)
                }
            }
        }
        let start = Double(ProcessInfo.processInfo.environment["LEITSTAND_TASTENSTART"] ?? "") ?? 8
        DispatchQueue.main.asyncAfter(deadline: .now() + start) { MainActor.assumeIsolated { schritt(0) } }
    }

    // Strg+X, Strg+S, Strg+C, Esc, Strg+B über den Tastenweg aus dem Terminal (tasteWeiter) an einen echten PTY.
    // Dort läuft statt Claude „head -c 5“ im Raw-Modus und schreibt die Bytes unverändert in die Datei.
    // Danach Feldtest: Strg+A, Strg+E, Strg+K direkt im fokussierten Feld bearbeiten den Text und senden kein Byte,
    // Strg+X im Feld geht als Byte an einen zweiten PTY („head -c 1“, erwartet 18).
    func bytetest(_ f: Fenster, _ datei: String) {
        let pty = LocalProcessTerminalView(frame: NSRect(x: 0, y: 0, width: 400, height: 200))
        pty.startProcess(executable: "/bin/sh", args: ["-c", "stty raw -echo; head -c 5 > \(f.q(datei))"], environment: nil, execName: nil)
        let feldDatei = datei + ".feld"
        let pty2 = LocalProcessTerminalView(frame: NSRect(x: 0, y: 0, width: 400, height: 200))
        pty2.startProcess(executable: "/bin/sh", args: ["-c", "stty raw -echo; head -c 1 > \(f.q(feldDatei))"], environment: nil, execName: nil)
        f.eingabe.taste = { [weak pty] folge in pty?.send(txt: folge) }
        func taste(_ z: String, _ ohne: String, _ code: UInt16, _ mods: NSEvent.ModifierFlags) -> NSEvent? {
            NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: mods, timestamp: ProcessInfo.processInfo.systemUptime,
                             windowNumber: f.fenster.windowNumber, context: nil, characters: z, charactersIgnoringModifiers: ohne, isARepeat: false, keyCode: code)
        }
        let tasten: [(String, String, UInt16, NSEvent.ModifierFlags)] = [
            ("\u{18}", "x", 7, .control), ("\u{13}", "s", 1, .control), ("\u{03}", "c", 8, .control),
            ("\u{1b}", "\u{1b}", 53, []), ("\u{02}", "b", 11, .control)]
        DispatchQueue.main.asyncAfter(deadline: .now() + 2) {
            MainActor.assumeIsolated {
                f.eingabe.fokus()
                print("bytetest: feldFokus=\(f.eingabe.hatFokus)")
                for (z, ohne, code, mods) in tasten { if let e = taste(z, ohne, code, mods) { f.eingabe.tasteWeiter(e) } }
            }
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 3) {
            MainActor.assumeIsolated {
                f.eingabe.taste = { [weak pty2] folge in pty2?.send(txt: folge) }
                f.eingabe.fokus()
                guard let tv = f.fenster.firstResponder as? NSTextView else { print("feldtest: kein Feldfokus"); return }
                func stand() -> String { "text=[\(tv.string)] cursor=\(tv.selectedRange().location)" }
                tv.string = "eins zwei"
                tv.setSelectedRange(NSRange(location: 4, length: 0))
                print("feldtest: vorher \(stand())")
                for (z, ohne, code, name) in [("\u{01}", "a", UInt16(0), "Strg+A"), ("\u{05}", "e", 14, "Strg+E")] {
                    if let e = taste(z, ohne, code, .control) { tv.keyDown(with: e) }
                    print("feldtest: \(name) \(stand())")
                }
                tv.setSelectedRange(NSRange(location: 4, length: 0))
                if let e = taste("\u{0b}", "k", 40, .control) { tv.keyDown(with: e) }
                print("feldtest: Strg+K ab 4 \(stand())")
                if let e = taste("\u{18}", "x", 7, .control) { tv.keyDown(with: e) }
                print("feldtest: Strg+X \(stand())")
            }
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 5) {
            for (name, pfad) in [("bytetest: bytes=", datei), ("feldtest: bytes=", feldDatei)] {
                let d = FileManager.default.contents(atPath: pfad) ?? Data()
                print(name + d.map { String(format: "%02x", $0) }.joined(separator: " "))
            }
            _ = pty; _ = pty2
        }
    }

    // Probemodus für Tests: kein sichtbares Fenster, kein Fokus. Wartet und zeichnet das Fenster als PNG.
    // LEITSTAND_START=session startet dazu eine frische Session im Startordner, projekt öffnet die Projektansicht.
    func probe(_ bild: String) {
        let f = Fenster(projekte: projekte)
        App.fenster.append(f)
        f.fenster.setFrame(NSRect(x: 0, y: 0, width: 1500, height: 900), display: false)
        let start = ProcessInfo.processInfo.environment["LEITSTAND_START"] ?? ""
        let ordner = startOrdner ?? NSHomeDirectory()
        if start == "session" { f.neueSession(in: ordner, name: ProcessInfo.processInfo.environment["LEITSTAND_NAME"]) }
        if start == "sichtbar" { f.sichtbarStarten(ordner: ordner, titel: "Probe") }
        if start == "chat" { f.chatTest(ordner: ordner) }
        if start.hasPrefix("attach:") {
            let kurz = String(start.dropFirst(7))
            f.oeffnen(AgentSession(id: kurz, kurz: kurz, name: "", cwd: ordner, kind: "background", state: "", startedAt: 0))
        }
        if start == "projekt" { projekte.offen = ordner }
        if let schritte = ProcessInfo.processInfo.environment["LEITSTAND_VERTRAUENTEST"] { f.vertrauenTest(schritte.components(separatedBy: "|||"), bild: bild) }
        f.fenster.contentView?.layoutSubtreeIfNeeded()
        let warten = Double(ProcessInfo.processInfo.environment["LEITSTAND_PROBE_SEK"] ?? "") ?? 20
        if start == "session", ProcessInfo.processInfo.environment["LEITSTAND_KLICKTEST"] != nil { klicktest(f, nach: warten - 6) }
        if let schritte = ProcessInfo.processInfo.environment["LEITSTAND_SUCHE"] { suchtest(f, schritte.components(separatedBy: "|||"), bis: warten - 1) }
        if let schritte = ProcessInfo.processInfo.environment["LEITSTAND_EINSTELLTEST"] { einstelltest(f, schritte.components(separatedBy: "|||")) }
        if let schritte = ProcessInfo.processInfo.environment["LEITSTAND_UEBERSICHTTEST"] { uebersichttest(f, schritte.components(separatedBy: "|||")) }
        // Neue Session in der zweiten von zwei Gruppen, echter Start: landet sie in dieser Gruppe?
        if ProcessInfo.processInfo.environment["LEITSTAND_GRUPPENTEST"] != nil {
            projekte.hinzufuegen(ordner)
            projekte.gruppeAnlegen(ordner); projekte.gruppeAnlegen(ordner)
            projekte.benennt = nil
            let g = projekte.gruppen[ordner] ?? []
            projekte.gruppeAendern(g[1].id, pfad: ordner) { $0.name = "alpha" }
            projekte.gruppeAendern(g[0].id, pfad: ordner) { $0.name = "beta" }
            projekte.offen = ordner
            projekte.entwurfBeginnen(ordner, gruppe: g[1].id)
            projekte.entwurfText = "alpha - probe"
            projekte.entwurfFertig()
            for sek in [3.0, 8.0, 14.0] {
                DispatchQueue.main.asyncAfter(deadline: .now() + sek) {
                    MainActor.assumeIsolated {
                        let l = self.projekte.gruppen[ordner] ?? []
                        print("gruppentest \(Int(sek))s: " + l.map { "\($0.name)=\($0.sessions.map { String($0.prefix(8)) })" }.joined(separator: " ")
                              + " lose=\(self.projekte.lose(in: ordner).map(\.kurz)) aktuell=\(f.aktuell?.prefix(8) ?? "-")")
                    }
                }
            }
            DispatchQueue.main.asyncAfter(deadline: .now() + 15) {
                MainActor.assumeIsolated { for g in self.projekte.gruppen[ordner] ?? [] { self.projekte.gruppeLoeschen(g.id, pfad: ordner) }; self.projekte.entfernen(ordner) }
            }
        }
        if let schritte = ProcessInfo.processInfo.environment["LEITSTAND_TASTENTEST"] { tastentest(f, schritte.components(separatedBy: "|||")) }
        if let datei = ProcessInfo.processInfo.environment["LEITSTAND_BYTETEST"] { bytetest(f, datei) }
        if let wahl = ProcessInfo.processInfo.environment["LEITSTAND_DIALOGTEST"] {
            // Live-Test der Dialog-Karte: wartet auf einen erkannten Auswahldialog und klickt die Option mit dieser Nummer.
            var erledigt = false
            for sek in stride(from: 5.0, to: warten - 2, by: 1.0) {
                DispatchQueue.main.asyncAfter(deadline: .now() + sek) {
                    MainActor.assumeIsolated {
                        guard !erledigt, let d = f.dialogZ.dialog else { return }
                        erledigt = true
                        print("dialogtest: titel=[\(d.titel)] frage=[\(d.frage)] zeilen=\(d.zeilen.map { ($0.code ? "code:" : "") + $0.text }) optionen=\(d.optionen.map { "\($0.nr.map(String.init) ?? "-"):\($0.text)" }) markiert=\(d.markiert) abbrechbar=\(d.abbrechbar) karteSichtbar=\(!f.dialogKarte.isHidden) reiter=\(f.reiter.aktiv)")
                        if let o = d.optionen.first(where: { "\($0.index + 1)" == wahl || $0.text.hasPrefix(wahl) }) { f.dialogZ.waehlen(o) } else if wahl == "esc" { f.dialogZ.abbrechen() }
                        print("dialogtest: gewaehlt=\(wahl)")
                    }
                }
            }
        }
        if let name = ProcessInfo.processInfo.environment["LEITSTAND_SKILLTEST"] {
            // Live-Test des Skill-Starts: sobald eine Session offen ist, „/<name>“ wie aus dem Rechtsklick-Menü schicken.
            var gestartet = false
            for sek in stride(from: 6.0, to: warten - 4, by: 2.0) {
                DispatchQueue.main.asyncAfter(deadline: .now() + sek) {
                    MainActor.assumeIsolated {
                        guard !gestartet, let k = f.aktuell else { return }
                        gestartet = true
                        print("skilltest: warte auf Eingabezeile, sende /\(name)")
                        f.skillSenden(k, "/" + name, rest: 80)
                    }
                }
            }
            DispatchQueue.main.asyncAfter(deadline: .now() + warten - 2) {
                MainActor.assumeIsolated {
                    let id = f.sitzung.sessionID
                    print("skilltest: session=\(id.prefix(8)) skills=\(SkillListe.lesen(id: id, cwd: ordner).prefix(12))")
                }
            }
        }
        if let name = ProcessInfo.processInfo.environment["LEITSTAND_SKILLHINTERGRUND"] {
            // Live-Test: Skill in der ersten laufenden Session des Ordners starten, ohne sie zu öffnen.
            var ziel: AgentSession? = nil
            for sek in stride(from: 4.0, to: warten - 6, by: 2.0) {
                DispatchQueue.main.asyncAfter(deadline: .now() + sek) {
                    MainActor.assumeIsolated {
                        guard ziel == nil, let s = f.projekte.sessions.first(where: { $0.cwd == ordner && $0.kind == "background" }) else { return }
                        ziel = s
                        print("skillhintergrund: starte /\(name) in \(s.id.prefix(8)) inSession=\(f.inSession)")
                        f.skillStarten(s, name)
                    }
                }
            }
            DispatchQueue.main.asyncAfter(deadline: .now() + warten - 2) {
                MainActor.assumeIsolated {
                    guard let s = ziel else { return print("skillhintergrund: keine Session gefunden") }
                    let t = f.terminals[s.id]
                    print("skillhintergrund: inSession=\(f.inSession) terminal=\(t != nil) versteckt=\(t?.isHidden ?? false) aktuell=\(f.aktuell?.prefix(8) ?? "-")")
                }
            }
        }
        if let wahl = ProcessInfo.processInfo.environment["LEITSTAND_RUECKTEST"] {
            // Live-Test der Rückfrage-Karte: wartet auf eine Frage des Mods und wählt dann die Option mit dieser ID.
            var erledigt = false
            for sek in stride(from: 5.0, to: warten - 2, by: 1.0) {
                DispatchQueue.main.asyncAfter(deadline: .now() + sek) {
                    MainActor.assumeIsolated {
                        guard !erledigt, let fr = f.rueckfrage.frage else { return }
                        erledigt = true
                        print("ruecktest: art=\(fr.art) werkzeug=\(fr.werkzeug) beschreibung=[\(fr.beschreibung)] optionen=\(fr.optionen.map(\.id)) karteSichtbar=\(!f.karte.isHidden) reiter=\(f.reiter.aktiv)")
                        if let o = fr.optionen.first(where: { $0.id == wahl }) { f.rueckfrage.waehlen(o) } else if wahl == "terminal" { f.rueckfrage.imTerminal() }
                        // Auswahlfrage: je Teilfrage die Option mit diesem Label, sonst die erste.
                        else if !fr.fragen.isEmpty {
                            print("ruecktest: fragen=\(fr.fragen.map { "\($0.kopf): \($0.optionen.map(\.label))" })")
                            for (i, t) in fr.fragen.enumerated() { f.rueckfrage.antippen(i, t.optionen.first(where: { $0.label == wahl })?.label ?? t.optionen.first?.label ?? "") }
                            if f.rueckfrage.frage != nil { f.rueckfrage.bestaetigen() }
                        }
                        print("ruecktest: gewaehlt=\(wahl) karteDanach=\(f.rueckfrage.frage == nil ? "weg" : "da")")
                    }
                }
            }
        }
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
                        // „TASTE:esc“: Esc direkt ans Terminal (schließt Claudes Auswahl), ohne Eingabefeld.
                        if text == "TASTE:esc" {
                            f.terminal?.send(txt: "\u{1b}")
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
                    print("protokoll: sichtbar=\(!f.eingabeView.isHidden) zeile=\(Fenster.eingabeZeile(p).map(String.init) ?? "-") reiter=\(f.reiter.aktiv.rawValue) dialog=\(f.reiter.dialog)")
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
                    print("probe: letzte=[\(letzte)] decke=\(!f.fussDecke.isHidden) deckenHoehe=\(f.fussHoehe.constant) zeilen=\(p.rows) hoehe=\(t.bounds.height) zeilenHoehe=\(Fenster.zeilenHoehe(t.font)) maus=\(p.mouseMode) alternativ=\(p.isCurrentBufferAlternate) mausBericht=\(t.allowMouseReporting) halter=\(f.terminalHalter.bounds.height) rahmen=\(t.frame)")
                }
                let m = f.mitschrift
                print("probe: reiter=\(f.reiter.aktiv.rawValue) dialog=\(f.reiter.dialog) chat=\(m.chat.count) log=\(m.log.count) befehle=\(m.befehle.count) agents=\(m.agents.count) laeuft=\(m.laeuft)")
                for e in m.chat { print("probe: chat \(e.vonNutzer ? "nutzer" : "claude"): \(e.text.prefix(80).replacingOccurrences(of: "\n", with: " "))") }
                for e in m.log { print("probe: log \(e.vonNutzer ? "nutzer" : "claude"): \(e.text.prefix(80).replacingOccurrences(of: "\n", with: " "))") }
                for e in m.befehle { print("probe: befehl \(e.werkzeug) [\(e.titel.prefix(60))] beschreibung=[\(e.beschreibung)] fehler=\(e.fehler) ergebnis=[\(e.ergebnis.map { String($0.prefix(40)) } ?? "läuft")]") }
                // LEITSTAND_REITER=log,befehle: je Reiter ein weiteres Bild <bild>-<reiter>.png.
                let extra = (ProcessInfo.processInfo.environment["LEITSTAND_REITER"] ?? "").split(separator: ",").compactMap { Reiter(rawValue: String($0)) }
                self.reiterBilder(f, extra, bild) {
                    f.fenster.close()
                    NSApp.terminate(nil)
                }
            }
        }
    }

    func reiterBilder(_ f: Fenster, _ liste: [Reiter], _ bild: String, fertig: @escaping () -> Void) {
        guard let r = liste.first else { return fertig() }
        f.reiter.waehlen(r)
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.8) {
            MainActor.assumeIsolated {
                f.fenster.contentView?.layoutSubtreeIfNeeded()
                let pfad = (bild as NSString).deletingPathExtension + "-\(r.rawValue).png"
                if let v = f.fenster.contentView, let rep = v.bitmapImageRepForCachingDisplay(in: v.bounds) {
                    v.cacheDisplay(in: v.bounds, to: rep)
                    try? rep.representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: pfad))
                }
                print("probe: bild \(pfad)")
                self.reiterBilder(f, Array(liste.dropFirst()), bild, fertig: fertig)
            }
        }
    }

    // Übersicht prüfen: aktiv, projekte, projekt:<n> (n-tes Projekt öffnen), links, rechts, runter, hoch, return, umschalt:<pfeil>
    // (Tasten durch die Ereignisschlange), zurueck:<n> (so tun, als wäre die n-te sichtbare Session offen gewesen, dann zurück wie per Wischen),
    // klappen:<titel> (Ordner oder Projekt im Baum „Aktiv“), testdaten (erfundene Projekte und Sessions, die Abfrage hält an).
    func uebersichttest(_ f: Fenster, _ schritte: [String]) {
        let p = f.projekte
        // Der Test öffnet keine echte Session: er merkt sich nur, welche geöffnet würde.
        var geoeffnet: String? = nil
        var neu: String? = nil
        p.sessionOeffnen = { s in geoeffnet = s.id }
        p.neueSession = { _, name in neu = "Projekt:" + (name ?? "-") }
        p.neueSessionInGruppe = { _, g, name in neu = "Gruppe \(p.offen.flatMap { o in p.gruppen[o]?.first { $0.id == g }?.name } ?? "?"):" + (name ?? "-") }
        func feld() -> NSTextView? { f.fenster.firstResponder as? NSTextView }
        func taste(_ code: UInt16, _ z: String, _ mods: NSEvent.ModifierFlags = [.numericPad, .function]) {
            if let e = NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: mods, timestamp: ProcessInfo.processInfo.systemUptime,
                                        windowNumber: f.fenster.windowNumber, context: nil, characters: z, charactersIgnoringModifiers: z, isARepeat: false, keyCode: code) {
                NSApp.postEvent(e, atStart: false)
            }
        }
        let pfeile: [String: (UInt16, String)] = ["links": (123, "\u{F702}"), "rechts": (124, "\u{F703}"), "runter": (125, "\u{F701}"), "hoch": (126, "\u{F700}")]
        func schritt(_ i: Int) {
            guard i < schritte.count else { return }
            let s = schritte[i]
            // Erst ohne laufende Abfrage: sonst überschreibt ihr Ergebnis die erfundenen Sessions.
            if s == "testdaten", abfrageLaeuft || verlaufLaeuft {
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) { MainActor.assumeIsolated { schritt(i) } }
                return
            }
            if s == "aktiv" { p.ansicht = .aktiv; p.offen = nil }
            else if s == "projekte" { p.ansicht = .projekte; p.offen = nil }
            else if s.hasPrefix("projekt:"), let pfad = p.reihenfolge.first(where: { Projekte.name($0) == s.dropFirst(8) }) { p.ansicht = .projekte; p.offen = pfad }
            else if let (code, z) = pfeile[s] { taste(code, z) }
            else if s.hasPrefix("umschalt:"), let (code, z) = pfeile[String(s.dropFirst(9))] { taste(code, z, [.numericPad, .function, .shift]) }
            else if s == "return" { taste(36, "\r", []) }
            else if s == "testdaten" { testdatenSetzen(p) }
            else if s.hasPrefix("klappen:"), let z = (p.offen != nil && p.imProjekt == .aktiv ? p.aktivBaum(in: p.offen) : p.aktivBaum())
                        .first(where: { $0.session == nil && $0.titel == s.dropFirst(8) }) { p.aktivKlappen(z.id) }
            else if s == "projektaktiv" { p.nurAktivImProjekt = true }
            else if s == "projektalle" { p.nurAktivImProjekt = false }
            else if s == "projektresume" { p.imProjekt = .resume; p.verlaufLaden?() }
            else if s == "resumeliste" {
                print("  resume gesamt=\(p.fortsetzbar(in: p.offen ?? "").count) geladen=\(p.verlaufAlle[p.offen ?? ""]?.count ?? -1)")
                for (i, x) in p.fortsetzbar(in: p.offen ?? "").prefix(6).enumerated() {
                    print("  resume \(i): \(x.kurz) \(x.kind) ausgeblendet=\(p.ausgeblendet.contains(x.id)) \(Zeit.wann(x.startedAt))")
                }
            }
            else if s.hasPrefix("klick:"), let n = Int(s.dropFirst(6)), n < p.sichtbareFolge().count { p.auswaehlen(p.sichtbareFolge()[n].id, bereich: false) }
            else if s.hasPrefix("shift:"), let n = Int(s.dropFirst(6)), n < p.sichtbareFolge().count { p.auswaehlen(p.sichtbareFolge()[n].id, bereich: true) }
            else if s.hasPrefix("wisch:") { _ = f.wischAusloesen(rechts: s == "wisch:rechts") }
            else if s == "scroll:runter" || s == "scroll:hoch" { _ = p.scrollSchritt(runter: s == "scroll:runter") }
            else if s.hasPrefix("gruppe:"), let pfad = p.offen {
                p.gruppeAnlegen(pfad)
                if let g = p.gruppen[pfad]?.first { p.gruppeAendern(g.id, pfad: pfad) { $0.name = String(s.dropFirst(7)) } }
                p.benennt = nil
            }
            else if s.hasPrefix("gruppeweg:"), let pfad = p.offen, let g = p.gruppen[pfad]?.first(where: { $0.name == s.dropFirst(10) }) { p.gruppeLoeschen(g.id, pfad: pfad) }
            else if s == "entwurf", let pfad = p.offen { p.entwurfBeginnen(pfad, gruppe: nil) }
            else if s.hasPrefix("entwurfgruppe:"), let pfad = p.offen, let g = p.gruppen[pfad]?.first(where: { $0.name == s.dropFirst(14) }) { p.entwurfBeginnen(pfad, gruppe: g.id) }
            else if s.hasPrefix("umbenennen:"), let n = Int(s.dropFirst(11)), n < p.sichtbareFolge().count {
                let z = p.sichtbareFolge()[n]
                p.umbenennText = p.umbenennStart(z)
                p.umbenennt = z.id
            }
            else if s.hasPrefix("tippen:") { feld().map { $0.insertText(String(s.dropFirst(7)), replacementRange: $0.selectedRange()) } }
            else if s == "enter" { feld()?.doCommand(by: #selector(NSResponder.insertNewline(_:))) }
            else if s == "esc" { if let t = feld() { t.doCommand(by: #selector(NSResponder.cancelOperation(_:))) } else { _ = p.taste(53) } }
            else if s.hasPrefix("waehle:") || s.hasPrefix("bereich:"), let n = Int(s.split(separator: ":")[1]), n < p.sichtbareFolge().count {
                p.auswaehlen(p.sichtbareFolge()[n].id, bereich: s.hasPrefix("bereich:"))
            }
            else if s == "auswahlmenue" {
                let m = p.menueAuswahl()
                print("uebersichttest auswahlmenue: \(m.map(\.titel)) skills=\(m.first { $0.titel == "Skills" }?.unter?.count ?? 0)")
            }
            else if s.hasPrefix("skills:"), let n = Int(s.dropFirst(7)), n < p.sichtbareFolge().count {
                let z = p.sichtbareFolge()[n]
                let l = p.skillsLesen(z)
                print("uebersichttest skills \(z.id.prefix(8)): \(l.count) finish=\(l.contains { $0.hasSuffix(":finish") || $0 == "finish" }) erste=\(l.prefix(8))")
            }
            else if s.hasPrefix("zurueck:"), let n = Int(s.dropFirst(8)) {
                let folge = p.sichtbareFolge()
                if n < folge.count {
                    let ziel = folge[n]
                    p.offen = nil
                    p.markiert = nil
                    f.aktuell = ziel.id
                    f.ordner[ziel.id] = ziel.cwd
                    f.zurProjekt()
                    f.aktuell = nil
                }
            }
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) {
                MainActor.assumeIsolated {
                    let folge = p.sichtbareFolge()
                    let stelle = p.markiert.flatMap { m in folge.firstIndex { $0.id == m } }.map(String.init) ?? "-"
                    print("uebersichttest \(i) \(s): ansicht=\(p.ansicht.rawValue) projekt=\(p.offen.map(Projekte.name) ?? "-") karte=\(p.markiertProjekt.map(Projekte.name) ?? "-") reiter=\(p.imProjekt.rawValue) sessions=\(folge.count) markiert=\(p.markiert?.prefix(8) ?? "-") stelle=\(stelle) aktiv=\(p.aktive().count) geoeffnet=\(geoeffnet?.prefix(8) ?? "-") auswahl=\(p.auswahl.count) kontext=\(folge.filter { p.kontext[$0.id] != nil }.count) ungelesen=\(folge.filter(p.ungelesen).count)")
                    geoeffnet = nil
                    let t = feld()
                    print("uebersichttest feld: fokus=\(t != nil) text=[\(t?.string ?? "-")] markiert=\(t.map { $0.selectedRange().length } ?? 0) entwurf=\(p.entwurfPfad != nil ? "[\(p.entwurfText)]" : "-") umbenennt=\(p.umbenennt?.prefix(8) ?? "-") umbenennText=[\(p.umbenennText)] neu=\(neu ?? "-")")
                    neu = nil
                }
            }
            DispatchQueue.main.asyncAfter(deadline: .now() + 1) { MainActor.assumeIsolated { schritt(i + 1) } }
        }
        // Erst loslegen, wenn die Session-Liste geladen ist.
        func warten(_ n: Int) {
            if p.geladen, !p.sessions.isEmpty || n > 60 { return schritt(0) }
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { MainActor.assumeIsolated { warten(n + 1) } }
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 2) { MainActor.assumeIsolated { warten(0) } }
    }

    // Erfundene Projekte und Sessions für den Übersichtstest: drei Karten, Ordner „Sprint 12“ und „Release 2.4“, zwei Verläufe für Resume.
    // Die Abfrage von `claude agents` und der Verläufe hält an, sonst stünden gleich wieder die echten Sessions da.
    func testdatenSetzen(_ p: Projekte) {
        abfrageTakt?.invalidate()
        abfrageTakt = nil
        abfrageLaeuft = true
        verlaufLaeuft = true
        let basis = "/Users/demo/Projekte"
        let web = "\(basis)/website-relaunch", mobil = "\(basis)/mobile-app", daten = "\(basis)/data-pipeline"
        func sess(_ id: String, _ name: String, _ pfad: String, _ state: String, _ zeit: Double, kind: String = "background") -> AgentSession {
            AgentSession(id: id, kurz: id + "000000", name: Projekte.name(pfad) + " - " + name, cwd: pfad, kind: kind, state: state, startedAt: zeit)
        }
        p.reihenfolge = [web, mobil, daten]
        for (pfad, name) in [(web, "Sprint 12"), (mobil, "Release 2.4")] where !(p.gruppen[pfad] ?? []).contains(where: { $0.name == name }) {
            p.gruppeAnlegen(pfad)
            if let g = p.gruppen[pfad]?.first { p.gruppeAendern(g.id, pfad: pfad) { $0.name = name } }
        }
        p.benennt = nil
        p.setzen([
            sess("a1", "_ - Login-Seite überarbeiten", web, "blocked", 1796727412),
            sess("a2", "Sprint 12 - API-Tests reparieren", web, "working", 1796735584),
            sess("a6", "Sprint 12 - Suchindex aufbauen", web, "blocked", 1796720000),
            sess("a3", "_ - Release-Notes schreiben", web, "done", 1796700000),
            sess("b1", "_ - Push-Benachrichtigungen", mobil, "working", 1796730000),
            sess("b3", "Release 2.4 - Login per Face-ID", mobil, "blocked", 1796736000),
        ])
        p.verlaufAlle = [web: [sess("r1", "_ - Cookie-Banner prüfen", web, "", 1796400000, kind: "beendet"),
                               sess("r2", "_ - Sitemap erzeugen", web, "", 1796100000, kind: "beendet")]]
        p.verlaufLaden = nil
        p.ansicht = .projekte
        p.offen = nil
        p.markiert = nil
        p.markiertProjekt = nil
    }

    // Einstellungsmenü prüfen, ohne zu klicken: Schritte im Abstand von 1 s über die Logik des Menüs.
    // oeffnen, esc, gruppe:<Name>, suche:<Text>, setze:<Schlüssel>=<JSON>, standard:<Schlüssel>, eingabe:<Schlüssel>=<Text>.
    // Nach jedem Schritt: Zustand und Inhalt der Datei.
    func einstelltest(_ f: Fenster, _ schritte: [String]) {
        let z = f.einstellungen
        func eintrag(_ k: String) -> Einstellung? { Einstellungen.katalog.first { $0.schluessel == k } }
        func schritt(_ i: Int) {
            guard i < schritte.count else { return }
            let s = schritte[i]
            if s == "oeffnen" { z.oeffnen() }
            else if s == "esc", let e = NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: f.fenster.windowNumber, context: nil, characters: "\u{1b}", charactersIgnoringModifiers: "\u{1b}", isARepeat: false, keyCode: 53) { NSApp.postEvent(e, atStart: false) }
            else if s.hasPrefix("gruppe:") { z.gruppe = String(s.dropFirst(7)) }
            else if s.hasPrefix("suche:") { z.text = String(s.dropFirst(6)) }
            else if s.hasPrefix("standard:"), let e = eintrag(String(s.dropFirst(9))) { z.setzen(e, nil) }
            else if s.hasPrefix("setze:"), let gl = s.firstIndex(of: "="), let e = eintrag(String(s[s.index(s.startIndex, offsetBy: 6)..<gl])) {
                z.setzen(e, JWert.lesen(String(s[s.index(after: gl)...])))
            } else if s.hasPrefix("eingabe:"), let gl = s.firstIndex(of: "="), let e = eintrag(String(s[s.index(s.startIndex, offsetBy: 8)..<gl])) {
                z.eingabe(e, String(s[s.index(after: gl)...]))
            }
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) {
                MainActor.assumeIsolated {
                    let datei = (try? String(contentsOfFile: z.datei, encoding: .utf8)) ?? "-"
                    print("einstelltest \(i) \(s): offen=\(z.offen) eingehaengt=\(f.einstellungenView.superview != nil) gruppe=\(z.gruppe) zeilen=\(z.eintraege().count) gesetzt=\(z.gesetzteEintraege().count) fehler=\(z.fehler) lesefehler=\(z.lesefehler ?? "-")")
                    print("einstelltest datei:\n\(datei)")
                }
            }
            DispatchQueue.main.asyncAfter(deadline: .now() + 1) { MainActor.assumeIsolated { schritt(i + 1) } }
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 3) { MainActor.assumeIsolated { schritt(0) } }
    }

    // Schnellsuche prüfen: Schritte im Abstand von 1 s vor dem Bild. cmdk geht durch die Ereignisschlange (mit allen
    // Tastenwächtern). runter, hoch, esc und Text gehen als Tastendruck ans Fenster: das Probefenster ist nie Key-Fenster,
    // AppKit stellt ihm sonst keine Tasten zu. terminal gibt dem Terminal die Tastatur.
    // Jeder Schritt plant den nächsten: weit im Voraus geplante Timer feuern im Hintergrund bis zu 1 s später.
    func suchtest(_ f: Fenster, _ schritte: [String], bis: Double) {
        let tasten: [String: (String, UInt16, NSEvent.ModifierFlags)] = [
            "cmdk": ("k", 40, .command), "runter": ("\u{F701}", 125, [.numericPad, .function]),
            "hoch": ("\u{F700}", 126, [.numericPad, .function]), "esc": ("\u{1b}", 53, []),
        ]
        func taste(_ z: String, _ code: UInt16, _ mods: NSEvent.ModifierFlags) -> NSEvent? {
            NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: mods, timestamp: ProcessInfo.processInfo.systemUptime,
                             windowNumber: f.fenster.windowNumber, context: nil, characters: z, charactersIgnoringModifiers: z,
                             isARepeat: false, keyCode: code)
        }
        func zustand(_ wo: String) {
            let r = f.fenster.firstResponder.map { String(describing: type(of: $0)) } ?? "nil"
            let t0 = Date()
            let teile = f.suche.abschnitte().map { "\($0.titel) \($0.treffer.count)" }.joined(separator: ", ")
            print("suchtest \(wo): ms=\(Int(Date().timeIntervalSince(t0) * 1000)) offen=\(f.suche.offen) text=[\(f.suche.text)] wahl=\(f.suche.wahl) fokus=\(f.suche.hatFokus) ersterAntworter=\(r) eingabe=[\(f.eingabe.text)] eingabeFokus=\(f.eingabe.hatFokus) abschnitte=[\(teile)]")
        }
        func schritt(_ i: Int) {
            guard i < schritte.count else { return }
            let s = schritte[i]
            if s == "terminal" {
                if let t = f.terminal { f.fenster.makeFirstResponder(t) }
            } else if let t = tasten[s], let e = taste(t.0, t.1, t.2) {
                if t.2.contains(.command) { NSApp.postEvent(e, atStart: false) } else { f.fenster.sendEvent(e) }
            } else {
                for z in s { if let e = taste(String(z), 0, []) { f.fenster.sendEvent(e) } }
            }
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.6) { MainActor.assumeIsolated { zustand("\(i) \(s)") } }
            DispatchQueue.main.asyncAfter(deadline: .now() + 1) { MainActor.assumeIsolated { schritt(i + 1) } }
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + max(1, bis - Double(schritte.count) - 1)) {
            MainActor.assumeIsolated {
                zustand("start")
                schritt(0)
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
        eintrag(app, "Einstellungen …", #selector(App.einstellungenOeffnen(_:)), ",")
        app.addItem(.separator())
        eintrag(app, "The Orchestrator ausblenden", #selector(NSApplication.hide(_:)), "h")
        app.addItem(.separator())
        eintrag(app, "The Orchestrator beenden", #selector(NSApplication.terminate(_:)), "q")
        let ablage = NSMenu(title: "Ablage")
        eintrag(ablage, "Projekte", #selector(App.zurUebersicht(_:)), "0")
        eintrag(ablage, "Suchen …", #selector(App.suchen(_:)), "k")
        eintrag(ablage, "Neuer Tab", #selector(App.neuerTab(_:)), "t")
        eintrag(ablage, "Ordner hinzufügen …", #selector(App.ordnerHinzufuegen(_:)), "n")
        eintrag(ablage, "Schließen", #selector(NSWindow.performClose(_:)), "w")
        let bearbeiten = NSMenu(title: "Bearbeiten")
        // Ohne diese Einträge gehen Cmd+Z, Cmd+Shift+Z und Cmd+X in keinem Textfeld: das Menü ist der Weg der Kürzel zum Feld.
        eintrag(bearbeiten, "Rückgängig", Selector(("undo:")), "z")
        eintrag(bearbeiten, "Wiederholen", Selector(("redo:")), "z", [.command, .shift])
        bearbeiten.addItem(.separator())
        eintrag(bearbeiten, "Ausschneiden", #selector(NSText.cut(_:)), "x")
        eintrag(bearbeiten, "Kopieren", #selector(NSText.copy(_:)), "c")
        eintrag(bearbeiten, "Einfügen", #selector(NSText.paste(_:)), "v")
        eintrag(bearbeiten, "Alles auswählen", #selector(NSText.selectAll(_:)), "a")
        let fensterM = NSMenu(title: "Fenster")
        // Strg gehört Claude Code, Tabs wechseln deshalb mit Cmd+Option+Pfeil.
        eintrag(fensterM, "Nächster Tab", #selector(NSWindow.selectNextTab(_:)), String(UnicodeScalar(UInt16(NSRightArrowFunctionKey))!), [.command, .option])
        eintrag(fensterM, "Vorheriger Tab", #selector(NSWindow.selectPreviousTab(_:)), String(UnicodeScalar(UInt16(NSLeftArrowFunctionKey))!), [.command, .option])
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
