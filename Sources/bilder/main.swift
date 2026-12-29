import AppKit
import SwiftUI
import Kern

// Zeichnet die Ansichten offscreen als PNG (kein Fenster, kein Fokus) und prüft den Parser.
// Alle Daten sind erfunden: keine echten Projekte, Sessions oder Pfade.
// Aufruf: bilder <zielordner>
//         bilder --mitschrift <verlauf.jsonl> [<subagents-ordner>]   Parser an einem echten Verlauf prüfen, nur Zählung, keine Bilder
//         bilder --titel <verlauf.jsonl>                                 eigenen Titel aus einem echten Verlauf lesen, mit Lesezeiten
//         bilder --update-einrichten <heim> <installierte version>       Update aus der App echt durchspielen, in ein anderes Benutzerverzeichnis
//         claude --doppel-schlaefer <INT,TERM|keine> …                 Testprozess des Doppelstart-Selbsttests (exec -a claude)
//         claude --doppel-arbeiter <sekunden> <datei> …                Testwaise, endet von selbst und schreibt dann die Datei
//         claude --doppel-chat <datei> …                               Test-Chat: liest stdin bis EOF, schreibt danach weiter, dann die Datei

if CommandLine.arguments.count > 2, CommandLine.arguments[1] == "--doppel-schlaefer" { doppelSchlaefer(CommandLine.arguments[2]) }
if CommandLine.arguments.count > 3, CommandLine.arguments[1] == "--doppel-arbeiter" { doppelArbeiter(CommandLine.arguments[2], CommandLine.arguments[3]) }
if CommandLine.arguments.count > 2, CommandLine.arguments[1] == "--doppel-chat" { doppelChat(CommandLine.arguments[2]) }
if CommandLine.arguments.count > 3, CommandLine.arguments[1] == "--update-einrichten" { updateEinrichten(heim: CommandLine.arguments[2], installiert: CommandLine.arguments[3]) }
if CommandLine.arguments.count > 2, CommandLine.arguments[1] == "--mitschrift" {
    let a = CommandLine.arguments
    let t0 = Date()
    let d = MitschriftDatei(pfad: a[2])
    d.nachladen()
    let ruhe = d.ruhePruefen()
    let l = d.leser
    let ms = Int(Date().timeIntervalSince(t0) * 1000)
    let werkzeuge = Dictionary(grouping: l.befehle, by: \.werkzeug).mapValues(\.count).sorted { $0.value > $1.value }
    print("verlauf: abMitte=\(d.abMitte) dauer=\(ms)ms laeuft=\(l.laeuft) ruheAbgeschlossen=\(ruhe)")
    print("chat=\(l.chat.count) (nutzer=\(l.chat.filter(\.vonNutzer).count) claude=\(l.chat.filter { !$0.vonNutzer }.count))")
    print("log=\(l.log.count) (claude=\(l.log.filter { !$0.vonNutzer }.count))")
    print("befehle=\(l.befehle.count) shell=\(l.befehle.filter(\.istShell).count) fehler=\(l.befehle.filter(\.fehler).count) offen=\(l.offeneBefehle)")
    print("werkzeuge=\(werkzeuge.prefix(8).map { "\($0.key):\($0.value)" }.joined(separator: " "))")
    // Nachladen ohne neue Bytes ändert nichts.
    precondition(!d.nachladen(), "zweites Nachladen ohne Änderung")
    if a.count > 3 {
        let fm = FileManager.default
        for n in ((try? fm.contentsOfDirectory(atPath: a[3])) ?? []).sorted() where n.hasPrefix("agent-") && n.hasSuffix(".jsonl") {
            let s = MitschriftDatei(pfad: "\(a[3])/\(n)", nebenlinie: true)
            s.nachladen()
            let metaPfad = "\(a[3])/\(n.dropLast(6)).meta.json"
            let meta = fm.contents(atPath: metaPfad).flatMap { (try? JSONSerialization.jsonObject(with: $0)) as? [String: Any] } ?? [:]
            let k: (auftrag: String?, start: Date?) = s.abMitte ? s.kopf() : (nil, nil)
            let geaendert = (try? fm.attributesOfItem(atPath: s.pfad)[.modificationDate]) as? Date
            let info = AgentInfo(id: String(n.dropFirst(6).dropLast(6)), meta: meta, leser: s.leser, auftrag: k.auftrag, start: k.start, geaendert: geaendert)
            print("agent \(info.id.prefix(8)): zustand=\(info.zustand.rawValue) typ=\(info.typ) modell=\(info.modell) auftrag=\(info.auftrag.count)Z log=\(info.log.count) befehle=\(info.befehle.count) meta=\(!meta.isEmpty)")
        }
    }
    exit(0)
}

if CommandLine.arguments.count > 2, CommandLine.arguments[1] == "--titel" {
    // Erstes Lesen (Ende der Datei), dann ohne neue Bytes (aus dem Stand): so teuer ist der Titel in der Abfrage alle 4 s.
    let t0 = Date()
    let erst = EigenerTitel.lesen(pfad: CommandLine.arguments[2])
    let t1 = Date()
    let dann = EigenerTitel.lesen(pfad: CommandLine.arguments[2])
    let t2 = Date()
    print("titel: \(erst ?? "-") erst=\(Int(t1.timeIntervalSince(t0) * 1000))ms dann=\(Int(t2.timeIntervalSince(t1) * 1_000_000))µs gleich=\(erst == dann)")
    exit(0)
}

let ziel = CommandLine.arguments.count > 1 ? CommandLine.arguments[1] : "docs/bilder"
try? FileManager.default.createDirectory(atPath: ziel, withIntermediateDirectories: true)

let notiz = """
&4Selbst entschieden:
&4- Login-Formular nutzt die vorhandene Validierung
&4  - Folge: kein neues Paket nötig
&4- Fehlermeldungen stehen direkt unter dem Feld
&4- Tests laufen jetzt parallel

&1Entscheidung zu treffen:
&1- Passwort-Regeln verschärfen?
&1  - a) ja: mindestens 12 Zeichen
&1  - b) nein: bisherige Regel bleibt
&1- Wo liegen die Sicherungen?
&1  - Kosten: etwa gleich
&1  - a: lokal auf dem Server
&1  - (b) beim Hoster, verschlüsselt

&2Ausstehende Fragen:
&2- Soll „Angemeldet bleiben“ standardmäßig an sein?
&2- Welche Sprache zuerst übersetzen?

&6Ungeprüft:
&6- Darstellung auf kleinen Bildschirmen
&6  - Grund: kein Gerät zum Testen

&3ToDo AI:
&3- Screenshots für die Doku erneuern

&5ToDo:
&5- Texte für die Fehlermeldungen freigeben
&5  - Quelle Planung Montag
"""

// Selbsttest des Parsers.
let b = Bloecke.lesen(notiz)
precondition(b.map(\.titel) == ["Selbst entschieden", "Entscheidung zu treffen", "Unklarheiten / Ungeprüft", "Ausstehende Fragen", "ToDo", "ToDo AI"])
precondition(b.map { $0.punkte.count } == [3, 2, 1, 2, 1, 1], "Punktzahl je Block: \(b.map { $0.punkte.count })")
precondition(b[0].punkte[0].d == ["Folge: kein neues Paket nötig"])
precondition(b[1].punkte[0].d.count == 2)
precondition(Zeit.dauer(sekunden: 26 * 3600 + 5 * 60) == "01:02:05")
precondition(Zeit.epoche("2026-12-11T09:59:59.627401+00:00") == 1796983199.627, "ISO")
precondition(Zeit.epoche(NSNumber(value: 12)) == 12)
var r = Rueckmeldung()
r.haken = ["weg": "gesendet", b[3].punkte[0].k: "an"]
precondition(r.gestutzt(auf: b).haken.count == 1, "gesendeter verwaister Haken fällt weg")
r.haken = ["weg": "an", b[3].punkte[0].k: "an"]
precondition(r.gestutzt(auf: b).haken.count == 2, "ungesendeter verwaister Haken bleibt (Punkt umformuliert)")
var geprueft = 8
func pruefe(_ ok: Bool, _ was: String) {
    precondition(ok, was)
    geprueft += 1
}

// Optionen in Entscheidungen: „a) …“, „a: …“, „(a) …“. Andere Detailzeilen bleiben Text.
let e1 = b[1].punkte[0], e2 = b[1].punkte[1]
pruefe(e1.optionen.map(\.antwort) == ["a) ja: mindestens 12 Zeichen", "b) nein: bisherige Regel bleibt"], "Optionen a) b)")
pruefe(e1.ohneOptionen.isEmpty && e1.d.count == 2, "Optionszeilen nicht doppelt")
pruefe(e2.optionen.map(\.antwort) == ["a) lokal auf dem Server", "b) beim Hoster, verschlüsselt"], "Optionen a: (b)")
pruefe(e2.ohneOptionen == ["Kosten: etwa gleich"], "Detail ohne Option bleibt")
pruefe(b[0].punkte[0].optionen.isEmpty, "„Folge: …“ ist keine Option")
pruefe(Bloecke.lesen("Entscheidung zu treffen:\n- Ort?\n  - Zeitplan: offen\n  - ab: Montag\n")[1].punkte[0].optionen.isEmpty, "nur ein Buchstabe ist eine Marke")
pruefe(Bloecke.knoepfe("1", e1).map(\.titel) == ["a) ja: mindestens 12 Zeichen", "b) nein: bisherige Regel bleibt"], "Knöpfe Entscheidung")
pruefe(Bloecke.knoepfe("2", b[3].punkte[0]).map(\.titel) == ["Ja", "Nein"], "Ja/Nein bei ?")
pruefe(Bloecke.knoepfe("2", Bloecke.lesen("Ausstehende Fragen:\n- Farbe für den Knopf nennen\n")[3].punkte[0]).isEmpty, "kein Ja/Nein ohne ?")
pruefe(Bloecke.knoepfe("4", b[0].punkte[0]).map(\.titel) == ["Passt", "Einspruch"], "Knöpfe Selbst entschieden")
pruefe(Knopf.beginnt("Ja. Aber später", "Ja.") && !Knopf.beginnt("Jahre", "Ja") && Knopf.beginnt("Ja.", "Ja."), "Anfang einer Antwort")

// Knöpfe und Haken ohne Datei (leere Session-ID schreibt nichts).
let t = Sitzung(fenster: "test", ordner: "/tmp", sessionID: "")
t.bloecke = b
let ok = Bloecke.knoepfe("1", e1)
t.knopf(e1.k, ok[0], ok)
pruefe(t.rueck.haken[e1.k] == "an" && t.rueck.antworten[e1.k] == "a) ja: mindestens 12 Zeichen", "Option wählen")
pruefe(t.panelJSON()?.contains("\"antwort\": \"a) ja: mindestens 12 Zeichen\"") == true, "Option im JSON")
t.knopf(e1.k, ok[1], ok)
pruefe(t.rueck.antworten[e1.k] == "b) nein: bisherige Regel bleibt" && t.gewaehlt(e1.k, ok) == ok[1], "Option wechseln")
t.antwort(e1.k, "b) nein: bisherige Regel bleibt\nGilt erst ab Januar")
t.knopf(e1.k, ok[0], ok)
pruefe(t.rueck.antworten[e1.k] == "a) ja: mindestens 12 Zeichen\nGilt erst ab Januar", "eigener Text bleibt beim Wechsel")
t.knopf(e1.k, ok[0], ok)
pruefe(t.rueck.antworten[e1.k] == "Gilt erst ab Januar" && t.rueck.haken[e1.k] == "an", "Option zurück, Text bleibt")
t.antwort(e1.k, "")
t.knopf(e1.k, ok[1], ok)
t.knopf(e1.k, ok[1], ok)
pruefe(t.rueck.haken[e1.k] == nil && t.rueck.antworten[e1.k] == nil, "zweiter Klick nimmt die Option zurück")

let s1 = b[0].punkte[1], sk = Bloecke.knoepfe("4", s1)
t.knopf(s1.k, sk[0], sk)
pruefe(t.panelJSON()?.contains("\"antwort\": \"Bestätigt.\"") == true, "Passt")
t.alleGesendet()
pruefe(t.rueck.haken[s1.k] == "gesendet" && t.panelJSON() == nil, "nach dem Senden nichts offen")
t.klick(s1.k)
pruefe(t.rueck.haken[s1.k] == "an" && t.wahl == s1.k, "gesendeten Punkt öffnen")
t.klick(s1.k)
pruefe(t.rueck.haken[s1.k] == "gesendet" && t.rueck.antworten[s1.k] == "Bestätigt." && t.wahl == nil, "zu ohne Änderung: wieder gesendet")
t.knopf(s1.k, sk[1], sk)
pruefe(t.rueck.antworten[s1.k] == "Einspruch: " && t.wahl == s1.k && t.gewaehlt(s1.k, sk) == sk[1], "Einspruch öffnet das Feld")
t.knopf(s1.k, sk[1], sk)
pruefe(t.rueck.haken[s1.k] == "gesendet" && t.rueck.antworten[s1.k] == "Bestätigt." && t.wahl == nil, "Einspruch zurück: wieder gesendet")
t.knopf(s1.k, sk[0], sk)
pruefe(t.rueck.haken[s1.k] == "gesendet", "gewählter Knopf am gesendeten Punkt ändert nichts")

let f1 = b[3].punkte[1]
t.klick(f1.k)
t.klick(f1.k)
pruefe(t.rueck.haken[f1.k] == nil, "Klick auf und zu ohne Text: offen")
t.klick(f1.k)
t.antwort(f1.k, "Zuerst Englisch")
t.klick(f1.k)
pruefe(t.rueck.haken[f1.k] == "an" && t.rueck.antworten[f1.k] == "Zuerst Englisch" && t.wahl == nil, "zu mit Text: Entwurf bleibt")

let alt = try JSONDecoder().decode(Rueckmeldung.self, from: Data("{\"haken\":{\"x\":\"gesendet\"}}".utf8))
pruefe(alt.haken == ["x": "gesendet"] && alt.antworten.isEmpty && alt.gesendet.isEmpty, "alte Datei ohne neue Felder")
precondition(Bloecke.istWFrage("Welche Sprache zuerst übersetzen?") && !Bloecke.istWFrage("Soll der Knopf grün sein?"), "W-Frage")
// Eingabefeld ohne sichtbares Zeichen zählt als leer: Pfeil links führt zurück, kein Entwurf.
pruefe(EingabeZustand.leer("") && EingabeZustand.leer(" \n\t") && EingabeZustand.leer("\u{00A0}"), "Leerraum ist leer")
pruefe(EingabeZustand.leer("\u{200B}") && EingabeZustand.leer("\u{FEFF}") && EingabeZustand.leer("\u{FFFC}") && EingabeZustand.leer("\u{F702}"), "unsichtbare Zeichen sind leer")
pruefe(!EingabeZustand.leer("a") && !EingabeZustand.leer("\u{200B}x") && !EingabeZustand.leer("[Bild 1]") && !EingabeZustand.leer("ü"), "sichtbarer Text ist nicht leer")
// Das Eingabefeld meldet seine Höhe: wächst mit den Zeilen, schrumpft beim Löschen. Daran kürzt die App das Terminal.
let hz = EingabeZustand()
let hv = NSHostingView(rootView: EingabeAnsicht(hz))
hv.frame = NSRect(x: 0, y: 0, width: 900, height: 400)
func feldHoehe(_ text: String) -> CGFloat {
    hz.text = text
    RunLoop.main.run(until: Date().addingTimeInterval(0.05))
    hv.layoutSubtreeIfNeeded()
    return hv.intrinsicContentSize.height
}
let h0 = feldHoehe(""), h11 = feldHoehe(Array(repeating: "test", count: 11).joined(separator: "\n")), hLeer = feldHoehe("")
print("feldhoehe leer=\(h0) elf=\(h11) wieder=\(hLeer)")
pruefe(h0 > 0 && h11 > h0 + 100 && abs(hLeer - h0) < 0.5, "Feldhöhe wächst und schrumpft")
print("Selbsttest \(geprueft)/\(geprueft) grün")
doppelSelbsttest()   // doppelte Sessions: Erkennung, Fortsetzen, Liste, Waisen (DoppelSelbsttest.swift)
nameSelbsttest()     // Sessionname: eigener Titel vor Agent-Name, Fortsetzen mit --name, kein Umbenennen (NameSelbsttest.swift)
befehlSelbsttest()   // alte Befehle: Zeitstempel, Verwerfen vor dem Fortsetzen, Chat-Fortsetzen mit --name (BefehlSelbsttest.swift)
MainActor.assumeIsolated { kontingentSelbsttest() }   // Prognose „reicht bis …“ in 5h, 7 Tage, Fable (KontingentSelbsttest.swift)
sterneSelbsttest()   // Sterne: Flags für neue Sessions, Speicher, Wechsel nur für die Session (SterneSelbsttest.swift)

let s = Sitzung(fenster: "bild", ordner: "/tmp", sessionID: "3f9c2a71-5b8e-4d2c-9a1f-7e6b0c4d2e18")
s.modus = "bypassPermissions"
s.modell = "Fable 5.2"
s.effort = "medium"
// Demo-Limits mit festem „jetzt“: 5h reicht bis zur Uhrzeit, 7 Tage reicht bis zum Reset, Fable reicht bis zum Wochentag.
let demoJetzt: Double = 1796735584
s.balken = [
    Balken(name: "Kontext", prozent: 21, text: "21 %"),
    .limit(name: "5h", prozent: 74, reset: demoJetzt + 260 * 60, fenster: Kontingent.fuenfStunden, wochentag: false, jetzt: demoJetzt),
    .limit(name: "7 Tage", prozent: 43, reset: demoJetzt + 3.2 * 86400, fenster: Kontingent.woche, wochentag: true, jetzt: demoJetzt),
    .limit(name: "Fable", prozent: 30, reset: demoJetzt + 5 * 86400, fenster: Kontingent.woche, wochentag: true, jetzt: demoJetzt),
]
s.bloecke = b
s.aufgeklappt = ["4", "1", "2"]
s.rueck.haken = [
    b[0].punkte[0].k: "gesendet", b[0].punkte[1].k: "an", b[0].punkte[2].k: "an",
    b[1].punkte[0].k: "an", b[3].punkte[0].k: "an", b[5].punkte[0].k: "an",
]
s.rueck.antworten = [
    b[0].punkte[0].k: "Bestätigt.", b[0].punkte[1].k: "Bestätigt.",
    b[0].punkte[2].k: "Einspruch: lieber nacheinander, die Tests teilen sich eine Datenbank",
    b[1].punkte[0].k: "b) nein: bisherige Regel bleibt",
    b[3].punkte[0].k: "Ja. Die meisten melden sich vom eigenen Gerät an.",
    b[5].punkte[0].k: "Bitte jetzt erledigen.",
]
s.start = 1796727412
s.ende = 1796735584
s.claudeSek = 1511
s.aktivSek = 4380

func png<V: View>(_ v: V, _ breite: CGFloat, _ hoehe: CGFloat, _ name: String) {
    let h = NSHostingView(rootView: v.frame(width: breite, height: hoehe))
    h.frame = NSRect(x: 0, y: 0, width: breite, height: hoehe)
    h.appearance = Design.erscheinung ?? NSAppearance(named: .aqua)   // ohne LEITSTAND_DESIGN: hell (tag)
    h.layoutSubtreeIfNeeded()
    guard let rep = h.bitmapImageRepForCachingDisplay(in: h.bounds) else { return }
    h.cacheDisplay(in: h.bounds, to: rep)
    let pfad = "\(ziel)/\(name).png"
    // In sRGB speichern: so zeigt jeder Betrachter die Farben der Tokens, auch ohne Farbmanagement.
    let srgb = rep.converting(to: .sRGB, renderingIntent: .default) ?? rep
    try? srgb.representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: pfad))
    print(pfad)
}

_ = NSApplication.shared

// Erfundene Projekte und Sessions.
let basis = "/Users/demo/Projekte"
let pr = Projekte(reihenfolge: ["\(basis)/website-relaunch", "\(basis)/mobile-app", "\(basis)/data-pipeline", "\(basis)/docs"])
pr.setzen([
    AgentSession(id: "a1", kurz: "a1", name: "Login-Seite überarbeiten", cwd: "\(basis)/website-relaunch", kind: "background", state: "blocked", startedAt: 1796727412),
    AgentSession(id: "a2", kurz: "a2", name: "API-Tests reparieren", cwd: "\(basis)/website-relaunch", kind: "background", state: "working", startedAt: 1796735584),
    AgentSession(id: "a3", kurz: "a3", name: "Release-Notes schreiben", cwd: "\(basis)/website-relaunch", kind: "background", state: "done", startedAt: 1796700000),
    AgentSession(id: "a4", kurz: "a4", name: "Bilder komprimieren", cwd: "\(basis)/website-relaunch", kind: "interactive", state: "working", startedAt: 1796690000),
    AgentSession(id: "a5", kurz: "a5", name: "Navigation vereinfachen", cwd: "\(basis)/website-relaunch", kind: "background", state: "done", startedAt: 1796680000),
    AgentSession(id: "b1", kurz: "b1", name: "Push-Benachrichtigungen", cwd: "\(basis)/mobile-app", kind: "background", state: "working", startedAt: 1796730000),
    AgentSession(id: "b2", kurz: "b2", name: "Dunkles Design", cwd: "\(basis)/mobile-app", kind: "background", state: "done", startedAt: 1796720000),
    AgentSession(id: "c1", kurz: "c1", name: "Import beschleunigen", cwd: "\(basis)/data-pipeline", kind: "background", state: "done", startedAt: 1796710000),
    AgentSession(id: "d1", kurz: "d1", name: "Anleitung gliedern", cwd: "\(basis)/docs", kind: "background", state: "done", startedAt: 1796700000),
])
let web = "\(basis)/website-relaunch"
// Kontext je Session und zwei ungelesene Antworten.
pr.gesehenBasis = 1796700000
pr.zusatzSetzen(kontext: ["a1": 42, "a2": 76, "a3": 18, "a4": 93, "a5": 55, "b1": 31, "b2": 12], antwort: ["a1": 1796740000, "a5": 1796740000])
pr.pinUmschalten("a3", pfad: web)
pr.gruppeAnlegen(web)
pr.benennt = nil
if let g = pr.gruppen[web]?.first {
    pr.gruppeAendern(g.id, pfad: web) { $0.name = "Sprint 12" }
    pr.legen("a2", inGruppe: g.id, pfad: web)
    pr.legen("a5", inGruppe: g.id, pfad: web)
}

// Terminalfläche als Bild: so sieht Claude Code darin aus (das echte Terminal lässt sich offscreen nicht zeichnen).
struct BeispielTerminal: View {
    // Farben wie im echten Terminal der Variante: Schrift, ANSI-Grau (8) und ANSI-Grün (2).
    static let schrift = Color(nsColor: Design.farbe("terminalText") { $0.terminalText })
    let zeilen: [(String, Color)] = [
        ("❯ Die Fehlermeldungen im Login sollen direkt unter dem Feld stehen.", Self.schrift),
        ("", Self.schrift),
        ("⏺ Ich passe das Formular an und nutze die vorhandene Validierung.", Self.schrift),
        ("", Self.schrift),
        ("⏺ Update(src/login/Formular.tsx)", Self.schrift),
        ("  ⎿  12 Zeilen geändert", Color(nsColor: Design.farbe("ansi8") { $0.ansi[8] })),
        ("", Self.schrift),
        ("⏺ Bash(npm test -- login)", Self.schrift),
        ("  ⎿  Tests: 18 bestanden, 18 gesamt", Color(nsColor: Design.farbe("ansi2") { $0.ansi[2] })),
        ("", Self.schrift),
        ("⏺ Fertig: Die Fehlermeldung steht jetzt unter jedem Feld.", Self.schrift),
        ("  Offen ist die Frage zu „Angemeldet bleiben“ rechts im Panel.", Self.schrift),
    ]
    var body: some View {
        VStack(alignment: .leading, spacing: 3) {
            ForEach(Array(zeilen.enumerated()), id: \.offset) { _, z in
                Text(z.0.isEmpty ? " " : z.0).font(.system(size: 13, design: .monospaced)).foregroundColor(z.1)
            }
            Spacer()
        }
        .padding(14)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background(Farbe.inhalt)
    }
}

let eingabe = EingabeZustand()
eingabe.setzen("Bitte auch die Fehlermeldung für das Passwortfeld")
png(
    HStack(spacing: 0) {
        VStack(spacing: 0) {
            KopfLeiste(s)
            BeispielTerminal()
            EingabeAnsicht(eingabe).frame(height: 70)
        }
        RechteSpalte(s, pr).frame(width: 450)
    }, 1500, 900, "fenster")

png(KopfLeiste(s), 1060, 48, "kopf")
// Haken = offene Session, gefüllter Stern = Standard für neue Sessions. Modus: beides auf Bypass, Modell und Effort: verschieden.
png(HStack(alignment: .top, spacing: 12) {
    Auswahl.vorschau(Auswahl.modi, aktuell: "bypassPermissions", sterne: true, stern: "bypassPermissions").frame(width: 214)
    Auswahl.vorschau(Auswahl.modelle, aktuell: "fable", sterne: true, stern: "opus").frame(width: 214)
    Auswahl.vorschau(Auswahl.efforts, aktuell: "medium", sterne: true, stern: "high").frame(width: 214)
}.padding(12).background(Farbe.flaeche), 702, 210, "dropdowns")
MainActor.assumeIsolated {
    precondition(UpdateInfo.neuer("0.19.0", als: "0.18.7") && UpdateInfo.neuer("0.18.10", als: "0.18.9") && UpdateInfo.neuer("1.0", als: "0.99.9"), "Update: neuere Version erkannt")
    precondition(!UpdateInfo.neuer("0.18.7", als: "0.18.7") && !UpdateInfo.neuer("0.18.2", als: "0.18.7") && !UpdateInfo.neuer("abc", als: "0.18.7"), "Update: gleiche, ältere und ungültige Version nicht")
    UpdatePruefung.geteilt.vorfuehren(installiert: "0.18.7", neu: nil)   // Hinweis auf eine neue Version: UpdateSelbsttest.swift
}
MainActor.assumeIsolated {
    // Aktivzeit je Session für die Spalte „Aktiv“ und die Summe am Ordner.
    pr.aktivSekunden = ["a1": 2 * 3600 + 300, "a2": 1500, "a3": 40, "a4": 600, "a5": 5400, "b1": 90, "b2": 3600]
}
png(UebersichtAnsicht(pr), 1100, 420, "karten")
MainActor.assumeIsolated { png(updateBild([.ruht, .fragt, .laeuft("Update wird installiert …"), .fertig]), 872, 490, "update") }
png(RechteSpalte(s, pr), 450, 900, "rechts")
// Alle 6 Blöcke offen: Knöpfe je Block, gewählte Option, Passt, Einspruch mit Feld, Ja mit eigenem Text.
s.aufgeklappt = Set(b.map(\.c))
png(PanelAnsicht(s), 450, 1330, "knoepfe")
s.aufgeklappt = ["4", "1", "2"]
// Demo-Skills statt der Skills auf diesem Rechner: das Bild ist öffentlich.
pr.skillsLesen = { _ in ["commit", "review-pr", "release-notes", "team:finish", "team:summary", "team:kimai", "docs:pdf", "code-review", "simplify"] }
pr.favoriten = ["team:finish", "review-pr"]
let menue = pr.menue(fuer: pr.sessions[0], pfad: web)
png(Menue.vorschau(menue, offen: menue.first { $0.titel == "In Gruppe hinzufügen" }?.id).padding(12), 500, 300, "menue")
png(Menue.vorschau(menue, offen: menue.first { $0.titel == "Skills" }?.id, nachOben: true).padding(12), 500, 300, "menue-skills")
// Reiter „Aktiv“ (aktiv.png, projekt-aktiv.png) zeichnet der Aktiv-Selbsttest mit eigenen Daten (AktivSelbsttest.swift).
// Die zuletzt offene Session ist markiert.
pr.markiert = pr.aktive().dropFirst().first?.id
pr.offen = web
// Ungesendeter Prompt: die Session zeigt „Entwurf“.
pr.entwuerfe = ["a4": "Tabelle nach Datum sortieren"]
png(UebersichtAnsicht(pr), 1100, 420, "projekt")
pr.entwuerfe = [:]
pr.markiert = nil
// Mehrfachauswahl: zwei Sessions gewählt, Rechtsklick zeigt das Menü für beide.
pr.auswahl = ["a2", "a5"]
png(UebersichtAnsicht(pr), 1100, 420, "auswahl")
let mehr = pr.menueAuswahl()
png(Menue.vorschau(mehr, offen: mehr.first { $0.titel == "Skills" }?.id).padding(12), 500, 300, "menue-auswahl")
pr.auswahl = []
// Neue Session in einer Gruppe: erst benennen, der Gruppenname steht mit Bindestrich schon im Feld.
if let g = pr.gruppen[web]?.first {
    pr.entwurfBeginnen(web, gruppe: g.id)
    pr.entwurfText = pr.entwurfVorgabe + "Startseite"
}
png(UebersichtAnsicht(pr), 1100, 480, "neue-session")
pr.entwurfAbbrechen()

// Schnellsuche (Cmd+K) über der Projektansicht: leer, mit Suchtext, mit ausgeblendeten Sessions.
let ps = Projekte(reihenfolge: ["\(basis)/website-relaunch", "\(basis)/mobile-app", "\(basis)/blog-system", "\(basis)/data-pipeline"])
let mob = "\(basis)/mobile-app", blog = "\(basis)/blog-system"
ps.setzen(pr.sessions + [
    AgentSession(id: "b3", kurz: "b3e17c40", name: "Login per Face-ID", cwd: mob, kind: "background", state: "blocked", startedAt: 1796736000),
    AgentSession(id: "e1", kurz: "e1a90d2f", name: "Kommentare moderieren", cwd: blog, kind: "background", state: "working", startedAt: 1796733000),
    AgentSession(id: "e2", kurz: "e2c4b871", name: "Logo-Varianten testen", cwd: blog, kind: "background", state: "done", startedAt: 1796725000),
    AgentSession(id: "f1", kurz: "f1d03a6e", name: "Login-Fehler in Safari", cwd: web, kind: "beendet", state: "beendet", startedAt: 1796650000),
    AgentSession(id: "f2", kurz: "f27be915", name: "Logdateien aufräumen", cwd: "\(basis)/data-pipeline", kind: "beendet", state: "beendet", startedAt: 1796640000),
])
ps.gruppeAnlegen(web)
ps.benennt = nil
if let g = ps.gruppen[web]?.first {
    ps.gruppeAendern(g.id, pfad: web) { $0.name = "Login & Konto" }
    ps.legen("a1", inGruppe: g.id, pfad: web)
}
ps.offen = web
// Reiter „Resume“: Verläufe des Projekts wie claude --resume, die der Projektreiter nicht führt (ausgeblendete, entfernte).
func verlauf(_ id: String, _ name: String, _ zeit: Double) -> AgentSession {
    AgentSession(id: id, kurz: id + "00000", name: name, cwd: web, kind: "beendet", state: "beendet", startedAt: zeit)
}
ps.verlaufAlle[web] = [verlauf("a3", "Release-Notes schreiben", 1796700000), verlauf("f1", "Login-Fehler in Safari", 1796650000),
                       verlauf("g1", "Cookie-Banner prüfen", 1796400000), verlauf("g2", "Sitemap erzeugen", 1796100000)]
ps.ausblenden("g1")
ps.imProjekt = .resume
png(UebersichtAnsicht(ps), 1100, 360, "resume")
ps.imProjekt = .alle
ps.einblenden("g1")
ps.verlaufAlle = [:]
MainActor.assumeIsolated {
    let su = Suche(ps)
    su.zuletzt = ["a3", "e2", "b2"]
    func sucheBild(_ name: String) {
        png(ZStack { UebersichtAnsicht(ps); SucheAnsicht(su) }, 1100, 640, name)
    }
    sucheBild("suche-leer")
    ps.ausblenden("e2")
    ps.ausblenden("a5")
    su.mitAusgeblendeten = true
    su.text = "log"
    su.wahl = 1
    sucheBild("suche-text")
    su.text = ""
    su.wahl = 0
    sucheBild("suche-ausgeblendet")

    // Selbsttest der Suche: erster Treffer je Suchtext, Abschnitte, Einblenden.
    @MainActor func erster(_ t: String) -> String {
        su.text = t
        switch su.flach().first?.art {
        case .session(let s)?, .ausgeblendet(let s)?: return s.id
        case .projekt(let pfad)?: return pfad
        case .gruppe(let g, _)?: return g.name
        case nil: return "-"
        }
    }
    precondition(erster("lsü") == "a1", "Wortanfänge")
    precondition(erster("uberarb") == "a1", "ohne Umlaut")
    precondition(erster("b3e1") == "b3", "kurze ID")
    precondition(erster("mob push") == "b1", "zwei Wörter")
    precondition(erster("mobile") == mob, "Projekt vor seinen Sessions")
    precondition(erster("sprint") == "-", "keine Treffer")
    su.text = "log"
    precondition(su.abschnitte().map(\.titel) == ["Sessions", "Gruppen", "Beendet", "Projekte", "Ausgeblendet"], "\(su.abschnitte().map(\.titel))")
    precondition(!su.flach().contains { $0.id == "s:e1" }, "Projektname nur ab Wortanfang")
    su.text = ""
    precondition(su.abschnitte().map(\.titel) == ["Wartet", "Zuletzt", "Arbeitet", "Ausgeblendet"])
    su.nehmen(su.flach().firstIndex { $0.id == "a:e2" } ?? -1)
    precondition(!ps.ausgeblendet.contains("e2") && ps.ausgeblendet.contains("a5"), "Wieder einblenden")
    // Ohne Schalter keine ausgeblendeten Sessions. Tippfehler per Levenshtein-Abstand.
    su.mitAusgeblendeten = false
    su.text = "log"
    precondition(!su.abschnitte().map(\.titel).contains("Ausgeblendet"), "Schalter aus")
    su.text = ""
    precondition(!su.abschnitte().map(\.titel).contains("Ausgeblendet"), "Schalter aus, Leerliste")
    su.mitAusgeblendeten = true
    precondition(erster("kommnetare") == "e1", "Vertauschung")
    precondition(erster("websiet") == web, "Tippfehler im Projektnamen")
    precondition(erster("mobil-ap") == mob, "Tippfehler mit Bindestrich \(erster("mobil-ap"))")
    precondition(erster("xyzq") == "-", "kein Treffer bei zu vielen Fehlern")
    precondition(!Suche.tippfehler("log", ["blog"]), "kurze Wörter ohne Tippfehler")

    // Tasten und Aktionen ohne Fenster: Cmd+K öffnet, Cmd+2 öffnet den zweiten Treffer, Gruppe klappt auf.
    var geoeffnet = ""
    var angezeigt: [Bool] = []
    su.sessionOeffnen = { geoeffnet = "s:" + $0.id }
    su.projektOeffnen = { geoeffnet = "p:" + $0 }
    su.anzeigen = { angezeigt.append($0) }
    @MainActor func cmd(_ z: String) -> Bool {
        su.taste(NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: .command, timestamp: 0, windowNumber: 0, context: nil,
                                  characters: z, charactersIgnoringModifiers: z, isARepeat: false, keyCode: 0)!)
    }
    precondition(!cmd("2") && cmd("k") && su.offen && angezeigt == [true], "Cmd+K öffnet, Cmd+2 nur bei offener Suche")
    su.zuletzt = ["a3", "e2", "b2"]
    precondition(cmd("2") && geoeffnet == "s:a1" && !su.offen && angezeigt == [true, false], "Cmd+2 = zweiter Treffer der Leerliste")
    if let g = ps.gruppen[web]?.first { ps.gruppeAendern(g.id, pfad: web) { $0.zu = true } }
    su.text = "konto"
    su.nehmen(0)
    precondition(geoeffnet == "p:" + web && ps.gruppen[web]?.first?.zu == false, "Gruppe öffnet ihr Projekt aufgeklappt")
    su.text = "mobile"
    su.nehmen(0)
    precondition(geoeffnet == "p:" + mob, "Projekt öffnen")
    print("Suche-Selbsttest 20/20 grün")
}

// MARK: - Rückfragen: Freigabe, Auswahlfrage, Mehrfachauswahl, Plan (erfundene Daten)

let rfFreigabe = Rueckfrage(
    id: "demo-1", art: "freigabe", werkzeug: "Bash",
    beschreibung: "npm run test -- --filter login && npm run build",
    details: "Tests für das Login ausführen und danach bauen",
    optionen: [
        .init(id: "erlauben", label: "Erlauben"),
        .init(id: "ablehnen", label: "Ablehnen"),
    ])
let rfAuswahl = Rueckfrage(
    id: "demo-2", art: "auswahl", werkzeug: "AskUserQuestion",
    fragen: [.init(frage: "Wo sollen die Fehlermeldungen stehen?", kopf: "Anzeige", optionen: [
        .init("Unter dem Feld", "Direkt dort, wo der Fehler entsteht"),
        .init("Oben im Formular", "Alle Meldungen gesammelt an einer Stelle"),
        .init("Als Hinweis am Feld", "Erscheint beim Darüberfahren"),
    ], mehrfach: false)])
let rfMehrfach = Rueckfrage(
    id: "demo-3", art: "auswahl", werkzeug: "AskUserQuestion",
    fragen: [
        .init(frage: "Welche Sprachen zuerst übersetzen?", kopf: "Sprachen", optionen: [
            .init("Englisch"), .init("Französisch"), .init("Spanisch"), .init("Polnisch"),
        ], mehrfach: true),
        .init(frage: "Welche Datenbank für die Tests?", kopf: "Datenbank", optionen: [
            .init("SQLite", "Eine Datei, kein Server"), .init("Postgres", "Wie im Betrieb"),
        ], mehrfach: false),
    ])
let rfPlan = Rueckfrage(
    id: "demo-4", art: "plan", werkzeug: "ExitPlanMode",
    beschreibung: "/Users/demo/.claude/plans/login-fehlermeldungen.md",
    details: """
    # Fehlermeldungen im Login
    1. Validierung im Formular zusammenführen (Formular.tsx)
    2. Meldung direkt unter jedem Feld anzeigen
    3. Texte in die Übersetzungsdatei verschieben
    4. Tests für leere Felder und falsches Passwort ergänzen
    """,
    optionen: [
        .init(id: "auto", label: "Ja, Edits automatisch", modus: "acceptEdits"),
        .init(id: "einzeln", label: "Ja, Edits einzeln", modus: "default"),
        .init(id: "planen", label: "Weiter planen", mitText: true),
    ])

MainActor.assumeIsolated {
    // Selbsttest der Brückendateien mit einer erfundenen Session-ID: Frage lesen, Antwort schreiben, aufräumen.
    let sid = "00000000-0000-4000-8000-selbsttest00"
    let fp = Rueckfrage.pfad(sid, "frage.json"), ap = Rueckfrage.pfad(sid, "antwort.json")
    func ablegen(_ json: String) {
        try? FileManager.default.createDirectory(atPath: Sitzung.basis, withIntermediateDirectories: true)
        try? json.write(toFile: fp, atomically: true, encoding: .utf8)
    }
    func antwort() -> [String: Any] {
        (FileManager.default.contents(atPath: ap).flatMap { try? JSONSerialization.jsonObject(with: $0) } as? [String: Any]) ?? [:]
    }
    let rz = RueckfrageZustand()
    var modusGesetzt = ""
    rz.modusSetzen = { modusGesetzt = $0 }
    ablegen(#"{"version":1,"id":"t1","art":"freigabe","werkzeug":"Bash","beschreibung":"npm test","details":"Tests","optionen":[{"id":"erlauben","label":"Erlauben"},{"id":"ablehnen","label":"Ablehnen"}],"fragen":[],"seit":1}"#)
    rz.laden(sid)
    precondition(rz.frage?.id == "t1" && rz.frage?.optionen.map(\.id) == ["erlauben", "ablehnen"], "Freigabe lesen")
    precondition(Rueckfrage.wartend([AgentSession(id: sid, kurz: "x", name: "", cwd: "/", kind: "background", state: "working", startedAt: 0)])[0].fragt, "fragt")
    rz.waehlen(rz.frage!.optionen[1])
    precondition(antwort() as NSDictionary == ["id": "t1", "wahl": "ablehnen"] as NSDictionary, "Freigabe-Antwort \(antwort())")
    precondition(rz.frage == nil, "Karte weg nach der Antwort")
    rz.laden(sid)
    precondition(rz.frage == nil, "beantwortete Frage bleibt weg")

    ablegen(#"{"version":1,"id":"t2","art":"auswahl","werkzeug":"AskUserQuestion","beschreibung":"Datenbank","optionen":[],"fragen":[{"frage":"Welche Datenbank?","kopf":"Datenbank","optionen":[{"label":"SQLite","beschreibung":""},{"label":"Postgres","beschreibung":""}],"mehrfach":false},{"frage":"Welche Sprachen?","kopf":"Sprachen","optionen":[{"label":"Deutsch","beschreibung":""},{"label":"Englisch","beschreibung":""}],"mehrfach":true}],"seit":1}"#)
    rz.laden(sid)
    precondition(rz.frage?.fragen.count == 2 && !rz.sofort, "Auswahl lesen")
    rz.antippen(0, "Postgres")
    rz.antippen(1, "Englisch"); rz.antippen(1, "Deutsch")
    precondition(rz.frage != nil && rz.bereit, "mehrere Fragen: erst Bestätigen")
    rz.andersUmschalten(1); rz.anders[1] = "Polnisch"
    rz.bestaetigen()
    precondition((antwort()["antworten"] as? [String: String]) == ["Welche Datenbank?": "Postgres", "Welche Sprachen?": "Deutsch, Englisch, Polnisch"], "Auswahl-Antwort \(antwort())")

    ablegen(#"{"version":1,"id":"t3","art":"auswahl","werkzeug":"AskUserQuestion","beschreibung":"","optionen":[],"fragen":[{"frage":"Wo?","kopf":"","optionen":[{"label":"Oben","beschreibung":""},{"label":"Unten","beschreibung":""}],"mehrfach":false}],"seit":1}"#)
    rz.laden(sid)
    rz.antippen(0, "Unten")
    precondition((antwort()["antworten"] as? [String: String]) == ["Wo?": "Unten"] && rz.frage == nil, "eine Frage: Klick sendet")

    ablegen(#"{"version":1,"id":"t4","art":"plan","werkzeug":"ExitPlanMode","beschreibung":"/p/plan.md","details":"1. Schema","optionen":[{"id":"auto","label":"Ja, Edits automatisch","modus":"acceptEdits"},{"id":"einzeln","label":"Ja, Edits einzeln","modus":"default"},{"id":"planen","label":"Weiter planen","text":true}],"fragen":[],"seit":1}"#)
    rz.laden(sid)
    rz.waehlen(rz.frage!.optionen[2])
    precondition(rz.frage != nil && rz.textFuer == "planen", "Weiter planen öffnet das Textfeld")
    rz.text = "Erst die Tests"
    rz.textSenden()
    precondition(antwort() as NSDictionary == ["id": "t4", "wahl": "planen", "text": "Erst die Tests"] as NSDictionary, "Plan-Antwort \(antwort())")
    ablegen(#"{"version":1,"id":"t5","art":"plan","werkzeug":"ExitPlanMode","beschreibung":"","optionen":[{"id":"auto","label":"Ja, Edits automatisch","modus":"acceptEdits"},{"id":"planen","label":"Weiter planen","text":true}],"fragen":[],"seit":1}"#)
    rz.laden(sid)
    rz.waehlen(rz.frage!.optionen[0])
    precondition(modusGesetzt == "acceptEdits" && (antwort()["wahl"] as? String) == "auto", "Plan frei schaltet den Modus")

    ablegen(#"{"version":1,"id":"t6","art":"freigabe","werkzeug":"Bash","beschreibung":"ls","optionen":[{"id":"erlauben","label":"Erlauben"}],"fragen":[],"seit":1}"#)
    rz.laden(sid)
    rz.imTerminal()
    precondition(antwort() as NSDictionary == ["id": "t6", "terminal": true] as NSDictionary, "Im Terminal")
    try? FileManager.default.removeItem(atPath: fp)
    rz.laden(sid)
    precondition(rz.frage == nil && !Rueckfrage.istOffen(sid), "Datei weg = Karte weg")
    try? FileManager.default.removeItem(atPath: ap)
    print("Selbsttest Rückfrage 14/14 grün")

    @MainActor func karte(_ f: Rueckfrage, _ name: String, hoehe: CGFloat, gewaehlt: [Int: [String]] = [:], anders: [Int: String] = [:], textFuer: String? = nil) {
        let z = RueckfrageZustand()
        z.zeigen(f, gewaehlt: gewaehlt, anders: anders, textFuer: textFuer)
        png(RueckfrageKarte(z).background(Farbe.inhalt), 760, hoehe, name)
    }
    karte(rfFreigabe, "rueckfrage-freigabe", hoehe: 220)
    karte(rfAuswahl, "rueckfrage-auswahl", hoehe: 300)
    karte(rfMehrfach, "rueckfrage-mehrfach", hoehe: 520, gewaehlt: [0: ["Englisch", "Spanisch"], 1: []], anders: [1: "MariaDB wie im Betrieb"])
    karte(rfPlan, "rueckfrage-plan", hoehe: 400, textFuer: "planen")

    // Im Fenster: die Karte steht über dem Eingabefeld, das Terminal bleibt darüber sichtbar.
    let z = RueckfrageZustand()
    z.zeigen(rfFreigabe)
    png(
        HStack(spacing: 0) {
            VStack(spacing: 0) {
                KopfLeiste(s)
                ZStack(alignment: .bottom) {
                    BeispielTerminal()
                    RueckfrageKarte(z).padding(.horizontal, 2)
                }
                EingabeAnsicht(eingabe).frame(height: 70)
            }
            RechteSpalte(s, pr).frame(width: 450)
        }, 1500, 900, "rueckfrage-fenster")
}

// MARK: - Logo: Zeichnung liegt in Kern (Logo.swift), hier nur das App-Icon als PNG.

func logo(_ kante: Int, _ pfad: String) {
    guard let rep = Logo.bitmap(kante, kachel: true) else { return }
    try? rep.representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: pfad))
    print(pfad)
}

logo(1024, "\(ziel)/logo.png")

// MARK: - Reiter über dem Terminal: Selbsttest des Verlauf-Lesers und Bilder. Alle Zeilen erfunden.

func jz(_ o: [String: Any]) -> String {
    String(decoding: try! JSONSerialization.data(withJSONObject: o, options: [.withoutEscapingSlashes]), as: UTF8.self) + "\n"
}
var uhr = 0
func zeitpunkt() -> String {
    uhr += 17
    return String(format: "2026-12-09T09:%02d:%02d.000Z", 10 + uhr / 60, uhr % 60)
}
func nutzer(_ t: Any, meta: Bool = false, neben: Bool = false, jetzt: Bool = false) -> String {
    var o: [String: Any] = ["type": "user", "timestamp": jetzt ? ISO8601DateFormatter().string(from: Date()) : zeitpunkt(), "message": ["role": "user", "content": t]]
    if meta { o["isMeta"] = true }
    if neben { o["isSidechain"] = true }
    return jz(o)
}
var nachrichtNr = 0
func claude(_ bloecke: [[String: Any]], neu: Bool = true, neben: Bool = false) -> String {
    if neu { nachrichtNr += 1 }
    var o: [String: Any] = ["type": "assistant", "timestamp": zeitpunkt(), "message": ["id": "msg_\(nachrichtNr)", "role": "assistant", "content": bloecke]]
    if neben { o["isSidechain"] = true }
    return jz(o)
}
func text(_ t: String, neben: Bool = false) -> String { claude([["type": "text", "text": t]], neben: neben) }
var werkzeugNr = 0
func werkzeug(_ name: String, _ eingabe: [String: Any], neben: Bool = false) -> (String, String) {
    werkzeugNr += 1
    return (claude([["type": "tool_use", "id": "toolu_\(werkzeugNr)", "name": name, "input": eingabe]], neben: neben), "toolu_\(werkzeugNr)")
}
func ergebnis(_ id: String, _ inhalt: Any, fehler: Bool = false, neben: Bool = false) -> String {
    var o: [String: Any] = ["type": "user", "timestamp": zeitpunkt(),
                            "message": ["role": "user", "content": [["type": "tool_result", "tool_use_id": id, "content": inhalt, "is_error": fehler]]]]
    if neben { o["isSidechain"] = true }
    return jz(o)
}
func befehl(_ name: String, _ eingabe: [String: Any], _ aus: Any?, fehler: Bool = false, neben: Bool = false) -> String {
    let (z, id) = werkzeug(name, eingabe, neben: neben)
    return z + (aus.map { ergebnis(id, $0, fehler: fehler, neben: neben) } ?? "")
}
let rundeEnde = jz(["type": "system", "subtype": "turn_duration", "durationMs": 61000, "timestamp": zeitpunkt()])

let antwort = """
## Fehlermeldungen im Login
**Fertig: Die Meldung steht jetzt direkt unter jedem Feld.**
&4Vorhandene Validierung genutzt.
&4  - Folge: kein neues Paket nötig.
&2Soll „Angemeldet bleiben“ standardmäßig an sein?

- 18 Tests grün
- Lint sauber nach einem entfernten Import

| Datei | Änderung |
|---|---|
| `Formular.tsx` | Meldung je Feld |
| `Feld.tsx` | ungenutzter Import entfernt |
"""

// Testbild für die Vorschau in der Nachricht: bunter Verlauf, 400 x 260.
let vorschauBild = NSTemporaryDirectory() + "orchestrator-vorschau-test.png"
do {
    let b = NSImage(size: NSSize(width: 400, height: 260))
    b.lockFocus()
    NSGradient(colors: [NSColor.systemBlue, NSColor.systemPink, NSColor.systemOrange])!.draw(in: NSRect(x: 0, y: 0, width: 400, height: 260), angle: 25)
    b.unlockFocus()
    if let t = b.tiffRepresentation, let r = NSBitmapImageRep(data: t), let png = r.representation(using: .png, properties: [:]) {
        try? png.write(to: URL(fileURLWithPath: vorschauBild))
    }
}

var verlauf = ""
verlauf += nutzer("Die Fehlermeldungen im Login sollen direkt unter dem Feld stehen.")
verlauf += nutzer([["type": "text", "text": "Base directory for this skill: /demo"]], meta: true)
verlauf += text("Ich prüfe zuerst das Formular und die vorhandene Validierung.")
verlauf += befehl("Read", ["file_path": "/Users/demo/Projekte/website-relaunch/src/login/Formular.tsx"], "1\timport { Feld } from './Feld'\n2\t…")
verlauf += befehl("Grep", ["pattern": "fehlerText", "path": "/Users/demo/Projekte/website-relaunch/src"], "src/login/Feld.tsx\nsrc/login/Formular.tsx")
verlauf += text("Die Validierung ist schon da. Ich baue die Meldung direkt unter jedes Feld.")
verlauf += befehl("Edit", ["file_path": "/Users/demo/Projekte/website-relaunch/src/login/Formular.tsx", "old_string": "a", "new_string": "b"], "The file has been updated successfully.")
verlauf += befehl("Bash", ["command": "npm test -- login", "description": "Login-Tests ausführen"], "> website@2.4.0 test\n> vitest run login\n\n ✓ src/login/Formular.test.tsx (18)\n\n Tests  18 passed (18)\n Duration  1.42s")
verlauf += befehl("Bash", ["command": "npm run lint", "description": "Lint prüfen"], "Exit code 1\nsrc/login/Feld.tsx\n  12:8  error  'useMemo' is defined but never used  no-unused-vars\n\n✖ 1 problem (1 error, 0 warnings)", fehler: true)
verlauf += text("Lint meldet einen ungenutzten Import. Ich entferne ihn und prüfe noch einmal.")
verlauf += befehl("Edit", ["file_path": "/Users/demo/Projekte/website-relaunch/src/login/Feld.tsx", "old_string": "a", "new_string": "b"], "The file has been updated successfully.")
verlauf += befehl("Bash", ["command": "npm run lint && git status --short", "description": "Lint und geänderte Dateien"], " M src/login/Feld.tsx\n M src/login/Formular.tsx")
verlauf += befehl("Agent", ["description": "Tests für den Login schreiben", "subagent_type": "general-purpose", "prompt": "…"], "Agent gestartet.")
verlauf += text(antwort)
verlauf += rundeEnde
verlauf += nutzer("<task-notification>\n<task-id>x</task-id>\n</task-notification>")
verlauf += nutzer("<command-name>/model</command-name>\n<command-message>model</command-message>\n<command-args>haiku</command-args>")
verlauf += nutzer("<local-command-stdout>Set model to Haiku</local-command-stdout>")
verlauf += nutzer("Bitte auch die Fehlermeldung für das Passwortfeld \(vorschauBild)\n\nRückmeldungen aus dem Panel (JSON):\n```json\n[{\"nr\": 1, \"antwort\": \"a) ja\"}, {\"nr\": 2, \"antwort\": \"b) nein\"}]\n```")
verlauf += text("Ich passe das Passwortfeld an und prüfe die Länge der Meldung.")
verlauf += befehl("Bash", ["command": "npm test -- passwort", "description": "Passwort-Tests ausführen"], nil)
verlauf += nutzer("Fremde Zeile", neben: true)

// Selbsttest: ganze Datei auf einmal und in kleinen Stücken liefern dasselbe.
var leser = MitschriftLeser()
leser.hinzufuegen(verlauf)
var stueckweise = MitschriftLeser()
let bytes = Array(verlauf.utf8)
var pos = 0
while pos < bytes.count {
    let n = min(7 + pos % 13, bytes.count - pos)
    stueckweise.hinzufuegen(Data(bytes[pos..<(pos + n)]))
    pos += n
}
precondition(leser.chat.map(\.vonNutzer) == [true, false, false, false, false, true, true], "Chat: \(leser.chat.map { ($0.vonNutzer, $0.text.prefix(20)) })")
precondition(leser.chat[5].text == "/model haiku")
precondition(leser.chat[4].text == antwort.trimmingCharacters(in: .whitespacesAndNewlines) && !leser.chat[4].zwischen)
precondition(leser.chat.map(\.zwischen) == [false, true, true, true, false, false, false], "Zwischennachrichten eingeklappt: \(leser.chat.map(\.zwischen))")
precondition(leser.chat[1].text == "Ich prüfe zuerst das Formular und die vorhandene Validierung.")
precondition(leser.log.filter { !$0.vonNutzer }.count == 5 && leser.log.filter(\.vonNutzer).count == 3, "Log: \(leser.log.count)")
precondition(leser.befehle.count == 9 && leser.befehle.filter(\.fehler).count == 1 && leser.offeneBefehle == 1, "Befehle: \(leser.befehle.count)")
precondition(leser.befehle[0].titel == "/Users/demo/Projekte/website-relaunch/src/login/Formular.tsx")
precondition(leser.befehle[3].beschreibung == "Login-Tests ausführen" && leser.befehle[3].titel == "npm test -- login")
precondition(leser.laeuft && leser.zwischen == "Ich passe das Passwortfeld an und prüfe die Länge der Meldung.")
precondition(stueckweise.chat == leser.chat && stueckweise.log == leser.log && stueckweise.befehle == leser.befehle, "stückweise")
precondition(Mitschrift.nutzerText("<task-notification>x</task-notification>") == nil)
precondition(Mitschrift.modellName("claude-opus-5-5") == "Opus 5.5" && Mitschrift.modellName("claude-haiku-4-5-20251001") == "Haiku 4.5")
// Abbruch durch den Nutzer: die letzte Antwort erscheint trotzdem im Chat.
var abbruch = MitschriftLeser()
abbruch.hinzufuegen(nutzer("Frage") + text("Zwischenstand") + nutzer([["type": "text", "text": "[Request interrupted by user]"]]))
precondition(abbruch.chat.map(\.text) == ["Frage", "Zwischenstand"] && !abbruch.laeuft, "Abbruch")
// Nachricht während der Runde (queued_command) und Rundenende nach Stop-Hook.
var mitte = MitschriftLeser()
mitte.hinzufuegen(nutzer("Erste") + text("Arbeite") + jz(["type": "attachment", "attachment": ["type": "queued_command", "prompt": "Noch etwas", "commandMode": "prompt"]])
                  + text("Fertig") + jz(["type": "system", "subtype": "stop_hook_summary"]))
precondition(mitte.chat.map(\.text) == ["Erste", "Arbeite", "Noch etwas", "Fertig"] && mitte.laeuft && mitte.nachStopHook, "Mitte: \(mitte.chat.map(\.text))")
mitte.abschliessen()
precondition(mitte.chat.map(\.text) == ["Erste", "Arbeite", "Noch etwas", "Fertig"] && !mitte.laeuft)
// Blockierender Stop-Hook: Claude schreibt nach der Antwort weiter. Beide Texte stehen im Chat (Bug 10.12.).
var blockiert = MitschriftLeser()
let stopHook = jz(["type": "system", "subtype": "stop_hook_summary"])
blockiert.hinzufuegen(nutzer("Frage") + text("Die eigentliche Antwort") + stopHook + text("Nachtrag nach dem Hook") + stopHook + rundeEnde)
precondition(blockiert.chat.map(\.text) == ["Frage", "Die eigentliche Antwort", "Nachtrag nach dem Hook"] && !blockiert.laeuft, "Stop-Hook: \(blockiert.chat.map(\.text))")
// Runde endet ohne turn_duration (blockierender Stop-Hook), Session wird später geöffnet: Claude Code hängt Zeilen ohne
// Zeitstempel an, die Datei ist frisch. Ruhe zählt ab der letzten Zeile mit Zeitstempel, also kein „arbeitet“ (Bug 18.12.).
do {
    let pfad = NSTemporaryDirectory() + "orchestrator-ruhe.jsonl"
    let hook = jz(["type": "system", "subtype": "stop_hook_summary", "timestamp": zeitpunkt()])
    let ohneZeit = jz(["type": "last-prompt", "leafUuid": "x"]) + jz(["type": "cost-state", "totalCostUSD": 1]) + jz(["type": "api-request-route", "provider": "anthropic"])
    try? (nutzer("Frage") + text("Antwort") + hook + text("Nachtrag") + hook + ohneZeit).write(toFile: pfad, atomically: true, encoding: .utf8)
    let rd = MitschriftDatei(pfad: pfad)
    rd.nachladen()
    precondition(rd.leser.laeuft && rd.leser.nachStopHook, "Ruhe: Runde offen nach Stop-Hook")
    precondition(rd.ruhePruefen(jetzt: Date()) && !rd.leser.laeuft, "Ruhe: frische Datei ohne neue Zeitstempel beendet die Runde")
    try? FileManager.default.removeItem(atPath: pfad)
}
// Prompt mit eingefügtem Text: Claude Code legt ihn in pasted_content-Marken (Bug 10.12.: Prompt fehlte im Chat).
var eingefuegt = MitschriftLeser()
eingefuegt.hinzufuegen(nutzer("\n\n<pasted_content id=\"7b83\">\nEingefügter Text\nzweite Zeile\n</pasted_content id=\"7b83\">\n\nMeine Frage dazu"))
precondition(eingefuegt.chat.map(\.text) == ["Eingefügter Text\nzweite Zeile\n\n\nMeine Frage dazu"], "Eingefügt: \(eingefuegt.chat.map(\.text))")
precondition(Mitschrift.nutzerText("<pasted_content id=\"1\">\n<system-reminder>x</system-reminder>\n</pasted_content id=\"1\">") == nil)
// Große Verläufe: zuerst nur das Ende, „Ältere laden“ holt den Anfang dazu, nichts geht verloren.
do {
    let gross = NSTemporaryDirectory() + "orchestrator-grosse-mitschrift.jsonl"
    var inhalt = ""
    for i in 1...60 { inhalt += nutzer("Frage Nummer \(i) mit etwas Text zum Auffüllen der Datei, damit sie groß genug wird") + text("Antwort Nummer \(i) mit ebenfalls etwas Text zum Auffüllen der Datei") + rundeEnde }
    try? inhalt.write(toFile: gross, atomically: true, encoding: .utf8)
    let altAnfang = MitschriftDatei.anfang, altSchritt = MitschriftDatei.schritt
    MitschriftDatei.anfang = 4096
    MitschriftDatei.schritt = 4096
    let md = MitschriftDatei(pfad: gross)
    md.nachladen()
    precondition(md.abMitte && md.leser.chat.filter(\.vonNutzer).count < 60, "Große Datei: zuerst nur das Ende (\(md.leser.chat.filter(\.vonNutzer).count) Fragen)")
    precondition(!md.leser.chat.contains { $0.text.hasPrefix("Frage Nummer 1 ") }, "Anfang fehlt zuerst")
    md.mehrLaden()
    precondition(md.leser.chat.filter(\.vonNutzer).count > 15, "Mehr geladen")
    var runden = 0
    while md.abMitte, runden < 50 { md.mehrLaden(); runden += 1 }
    precondition(!md.abMitte && md.leser.chat.filter(\.vonNutzer).count == 60 && md.leser.chat.contains { $0.text.hasPrefix("Frage Nummer 1 ") }, "Alles geladen: \(md.leser.chat.filter(\.vonNutzer).count) Fragen")
    MitschriftDatei.anfang = altAnfang
    MitschriftDatei.schritt = altSchritt
    try? FileManager.default.removeItem(atPath: gross)
}
// Leertaste nach einem Befehl: Autofill des markierten Vorschlags, ein genauer Treffer geht vor, Text bleibt Text.
let vt = ["/skills", "/skill-doctor", "/run-skill-generator"]
precondition(EingabeZustand.leerzeichenZiel(wort: "/ski", titel: vt, wahl: 1) == 1, "Markierter Vorschlag wird übernommen")
precondition(EingabeZustand.leerzeichenZiel(wort: "/skills", titel: vt, wahl: 1) == 0, "Genauer Treffer geht vor")
precondition(EingabeZustand.leerzeichenZiel(wort: "hallo", titel: vt, wahl: 0) == nil && EingabeZustand.leerzeichenZiel(wort: "/ski", titel: [], wahl: 0) == nil, "Kein Befehl, kein Autofill")
precondition(EingabeZustand.leerzeichenZiel(wort: "@datei", titel: ["@datei.txt"], wahl: 0) == nil, "Dateien (@) füllen nicht automatisch")
// Ordner: anpinnen, leere Ordner rutschen alphabetisch ans Ende, Einstellung aus = gespeicherte Reihenfolge.
MainActor.assumeIsolated {
    let of = "/x/ordnertest"
    let po = Projekte(reihenfolge: [of])
    let suite = UserDefaults(suiteName: "orchestrator-ordnertest")!
    suite.removePersistentDomain(forName: "orchestrator-ordnertest")
    po.einstellungen = AppEinstellungen(defaults: suite, umgebung: [:])
    precondition(po.einstellungen.leereOrdnerUnten && !po.einstellungen.wartendeNachOben && po.einstellungen.benachrichtigungen, "Standardwerte der neuen Einstellungen")
    po.setzen([AgentSession(id: "o1", kurz: "o1000000", name: "A", cwd: of, kind: "background", state: "done", startedAt: 1),
               AgentSession(id: "o2", kurz: "o2000000", name: "B", cwd: of, kind: "background", state: "blocked", startedAt: 2)])
    for n in ["P", "A", "C", "B", "Z"] {   // Reihenfolge nach dem Anlegen: Z, B, C, A, P
        po.gruppeAnlegen(of)
        let id = po.gruppen[of]![0].id
        po.gruppeAendern(id, pfad: of) { $0.name = n }
        po.benennt = nil
    }
    func gid(_ n: String) -> String { po.gruppen[of]!.first { $0.name == n }!.id }
    po.legen("o1", inGruppe: gid("B"), pfad: of, umbenennen: false)
    po.legen("o2", inGruppe: gid("C"), pfad: of, umbenennen: false)
    po.gruppeAendern(gid("P"), pfad: of) { $0.angepinnt = true }
    var z = po.gruppenAnzeige(in: of)
    precondition(z.vorn.map(\.name) == ["P", "B", "C"], "Angepinnte zuerst, leere nicht: \(z.vorn.map(\.name))")
    precondition(z.unten.map(\.name) == ["A", "Z"], "Leere Ordner alphabetisch unten: \(z.unten.map(\.name))")
    po.einstellungen.wartendeNachOben = true
    z = po.gruppenAnzeige(in: of)
    precondition(z.vorn.map(\.name) == ["P", "C", "B"], "Wartende nach oben, Angepinnte bleiben vorn: \(z.vorn.map(\.name))")
    po.einstellungen.wartendeNachOben = false
    po.einstellungen.leereOrdnerUnten = false
    z = po.gruppenAnzeige(in: of)
    precondition(z.unten.isEmpty && z.vorn.map(\.name) == ["P", "Z", "B", "C", "A"], "Ohne Einstellung bleibt die gespeicherte Reihenfolge: \(z.vorn.map(\.name))")
    // Altes JSON ohne „angepinnt“ bleibt lesbar.
    let alt = Data(#"{"id":"g1","name":"Alt","zu":false,"sessions":["a"]}"#.utf8)
    let ag = try? JSONDecoder().decode(Gruppe.self, from: alt)
    precondition(ag?.name == "Alt" && ag?.angepinnt == false, "Altes Gruppen-JSON ohne angepinnt")
    suite.removePersistentDomain(forName: "orchestrator-ordnertest")
}
// Mehrere Befehle in einer Zeile werden getrennt.
let bek = ["ksms:finish", "ksms:kimai", "finish"]
precondition(Befehle.trennen("/ksms:finish /ksms:kimai 5 min", bekannt: bek) == ["/ksms:finish", "/ksms:kimai 5 min"], "Zwei Befehle getrennt: \(Befehle.trennen("/ksms:finish /ksms:kimai 5 min", bekannt: bek))")
precondition(Befehle.trennen("/finish nutze /skill dafür", bekannt: bek) == ["/finish nutze /skill dafür"], "Unbekannter Befehl im Text trennt nicht")
precondition(Befehle.trennen("hallo /ksms:finish", bekannt: bek) == ["hallo /ksms:finish"] && Befehle.trennen("/finish a\n/ksms:kimai", bekannt: bek).count == 1, "Nur einzeilig und am Anfang")
precondition(Befehle.trennen("/finish /ksms:kimai 5 min /ksms:finish", bekannt: bek).count == 3, "Drei Befehle")
// Ausstehende Nachricht mit Bildplatzhaltern im gesendeten Text passt zum Verlaufstext ohne Platzhalter.
MainActor.assumeIsolated {
    let pm = Mitschrift()
    var pl = MitschriftLeser()
    pm.vorschau(pl, sitzung: "s-platz")
    pm.vormerken("[Image #10] [Image #11]\n\nwenn ich zwei commands hintereinander eingebe")
    pl.hinzufuegen(Data(nutzer("wenn ich zwei commands hintereinander eingebe", jetzt: true).utf8))
    pm.vorschau(pl, sitzung: "s-platz")
    precondition(pm.ausstehend.isEmpty, "Bildplatzhalter verhindern den Abgleich nicht")
}
// Panel-Rückmeldungen als JSON-Anhang: Text und JSON getrennt, ohne Anhang bleibt alles Text.
let panelTeile = PanelAnhang.trennen("Meine Antwort\n\nRückmeldungen aus dem Panel (JSON):\n```json\n[{\"nr\": 1}, {\"nr\": 2}]\n```")
precondition(panelTeile.text == "Meine Antwort" && panelTeile.json == "[{\"nr\": 1}, {\"nr\": 2}]" && PanelAnhang.anzahl(panelTeile.json!) == 2, "Panel-Anhang: \(panelTeile)")
precondition(PanelAnhang.trennen("Nur Text").json == nil && PanelAnhang.trennen("Nur Text").text == "Nur Text", "Ohne Anhang")
precondition(PanelAnhang.trennen("Rückmeldungen aus dem Panel (JSON):\n```json\n[]\n```").text == "", "Nur Anhang")
// Randlinie der Eingabe: auch mit langem Sessionnamen darin (Fehler 17.12.: Feld fehlte, Fenster sprang aufs Terminal).
let langerName = String(repeating: "─", count: 56) + " tool-the-orchestrator - _ - Chat-Ansicht ohne Terminal bauen ─"
precondition(TerminalStatus.istRand(langerName), "Randlinie mit langem Namen")
precondition(TerminalStatus.istRand(String(repeating: "─", count: 90)) && TerminalStatus.istRand(String(repeating: "─", count: 70) + " login-seite ─"), "Randlinie ohne und mit kurzem Namen")
precondition(!TerminalStatus.istRand("Das ist ein ganz normaler Satz mit mehr als zwanzig Zeichen") && !TerminalStatus.istRand("──── kurz ─"), "Text und kurze Linie sind keine Randlinie")
// Arbeitszeile aus dem Terminal.
precondition(TerminalStatus.arbeitsZeile(["", "✶ Pollinating… (1m 54s · ↓ 824 tokens)", "", "───────", "❯ "]) == "Pollinating… (1m 54s · ↓ 824 tokens)", "Arbeitszeile erkannt")
precondition(TerminalStatus.arbeitsZeile(["* Crunching… (12s)"]) == "Crunching… (12s)", "Arbeitszeile mit Stern")
precondition(TerminalStatus.arbeitsZeile(["✻ Crunched for 28s · done Tuesday 12:20 PM", "❯ "]) == nil, "Fertig-Zeile ist keine Arbeit")
precondition(TerminalStatus.arbeitsZeile(["Hallo Welt…", "(5s)"]) == nil, "Normaler Text ist keine Arbeit")
// Bildpfade in Nachrichten: gefunden, mit Anführungszeichen, ohne Satzzeichen am Ende, Text ohne Pfade.
precondition(BildPfade.finden("Schau /tmp/a/b.png und \"/tmp/c d/e.JPG\". Ende.") == ["/tmp/a/b.png", "/tmp/c d/e.JPG"], "Bildpfade: \(BildPfade.finden("Schau /tmp/a/b.png und \"/tmp/c d/e.JPG\". Ende."))")
precondition(BildPfade.ohnePfade("Schau /tmp/a/b.png") == "Schau" && BildPfade.finden("kein Bild, nur /tmp/ordner/").isEmpty, "Bildpfade ohne Treffer")
// Ausstehende Nachricht: erscheint sofort, verschwindet, sobald der Verlauf sie enthält (auch mit anderem Bildpfad-Text).
MainActor.assumeIsolated {
    let am = Mitschrift()
    var ll = MitschriftLeser()
    am.vorschau(ll, sitzung: "s-aus")
    am.vormerken("Hallo Claude /tmp/x/bild.png")
    precondition(am.ausstehend.count == 1, "Nachricht sofort ausstehend")
    ll.hinzufuegen(Data(nutzer("Andere Nachricht", jetzt: true).utf8))
    am.vorschau(ll, sitzung: "s-aus")
    precondition(am.ausstehend.count == 1, "Andere Nachricht im Verlauf löst nichts")
    ll.hinzufuegen(Data(nutzer("Hallo Claude /tmp/x/bild.png", jetzt: true).utf8))
    am.vorschau(ll, sitzung: "s-aus")
    precondition(am.ausstehend.isEmpty, "Nachricht im Verlauf: nicht mehr ausstehend")
}
// Lokaler Befehl (/model) steht als system-Zeile im Verlauf: im Chat sichtbar, keine Runde.
var lokal = MitschriftLeser()
lokal.hinzufuegen(jz(["type": "system", "subtype": "local_command", "content": "<command-name>/model</command-name>\n  <command-message>model</command-message>\n  <command-args></command-args>"])
                  + jz(["type": "system", "subtype": "local_command", "content": "<local-command-stdout>Kept model</local-command-stdout>"]))
precondition(lokal.chat.map(\.text) == ["/model"] && !lokal.laeuft, "Lokal: \(lokal.chat.map(\.text))")
print("Selbsttest Mitschrift 18/18 grün")
reiterLadenSelbsttest()   // Reiter füllen über Mitschrift.laden: neue Zeilentypen, Subagenten, Wechsel A -> B -> A (ReiterLadenSelbsttest.swift)
// Echten Verlauf prüfen: MITSCHRIFT=<datei> zeigt die letzten Chat-Einträge.
if let pfad = ProcessInfo.processInfo.environment["MITSCHRIFT"] {
    let d = MitschriftDatei(pfad: pfad)
    d.nachladen()
    for e in d.leser.chat.suffix(Int(ProcessInfo.processInfo.environment["MITSCHRIFT_ANZAHL"] ?? "4") ?? 4) {
        print("mitschrift \(e.vonNutzer ? "nutzer" : "claude"): \(e.text.prefix(70).replacingOccurrences(of: "\n", with: " | "))")
    }
    exit(0)
}

// Erfundene Subagenten.
func subagent(_ auftrag: String, _ zeilen: String) -> MitschriftLeser {
    var l = MitschriftLeser(nebenlinie: true)
    l.hinzufuegen(nutzer(auftrag, neben: true) + zeilen)
    return l
}
let jetzt = Date()
let sa = subagent("Schreibe Tests für das Login-Formular: leere Felder, falsche E-Mail, zu kurzes Passwort. Nutze vitest.",
                  text("Ich lese zuerst die bestehenden Tests.", neben: true)
                  + befehl("Glob", ["pattern": "src/login/**/*.test.tsx"], "src/login/Formular.test.tsx", neben: true)
                  + text("Ich ergänze drei Fälle für leere Felder.", neben: true)
                  + befehl("Edit", ["file_path": "/Users/demo/Projekte/website-relaunch/src/login/Formular.test.tsx", "old_string": "a", "new_string": "b"], "ok", neben: true)
                  + befehl("Bash", ["command": "npx vitest run src/login", "description": "Neue Login-Tests ausführen"], nil, neben: true))
let sb = subagent("Prüfe alle Übersetzungsdateien auf fehlende Schlüssel.",
                  befehl("Bash", ["command": "node scripts/i18n-check.js", "description": "Fehlende Schlüssel suchen"], "de: 0 fehlend\nen: 2 fehlend (login.remember, login.hint)", neben: true)
                  + text("Im Englischen fehlen 2 Schlüssel: `login.remember` und `login.hint`.", neben: true))
let sc = subagent("Miss die Bildgrößen im Ordner public/img und nenne alle über 500 KB.",
                  befehl("Bash", ["command": "find public/img -size +500k -exec ls -lh {} +", "description": "Große Bilder finden"], "-rw-r--r--  1 demo  staff   1.2M  hero.jpg\n-rw-r--r--  1 demo  staff   740K  team.png", neben: true)
                  + text("Zwei Bilder liegen über 500 KB: hero.jpg (1,2 MB) und team.png (740 KB).", neben: true))
let agents = [
    AgentInfo(id: "a1", meta: ["description": "Tests für den Login schreiben", "agentType": "general-purpose", "model": "claude-opus-5-5"], leser: sa,
              geaendert: jetzt, jetzt: jetzt),
    AgentInfo(id: "a2", meta: ["description": "Übersetzungen prüfen", "agentType": "general-purpose", "model": "claude-sonnet-5-5", "finished": true], leser: sb,
              geaendert: jetzt.addingTimeInterval(-600), jetzt: jetzt),
    AgentInfo(id: "a3", meta: ["agentType": "Explore", "model": "claude-haiku-5-5"], leser: sc,
              geaendert: jetzt.addingTimeInterval(-1300), jetzt: jetzt),
]
precondition(agents.map(\.zustand) == [.arbeitet, .fertig, .fertig], "Agents: \(agents.map(\.zustand))")
precondition(agents[2].beschreibung.hasPrefix("Miss die Bildgrößen") && agents[0].log.count == 2 && agents[0].befehle.count == 3)

let mitschrift = Mitschrift()
mitschrift.vorschau(leser, agents: agents)
let reiter = ReiterZustand()
let feld = EingabeZustand()

func reiterBild(_ r: Reiter, _ name: String, breite: CGFloat = 1050, hoehe: CGFloat = 760) {
    reiter.waehlen(r)
    png(VStack(spacing: 0) {
        ReiterLeiste(reiter, mitschrift)
        ReiterInhalt(reiter, mitschrift)
        EingabeAnsicht(feld).frame(height: 62)
    }, breite, hoehe, name)
}

reiter.waehlen(.chat)
png(
    HStack(spacing: 0) {
        VStack(spacing: 0) {
            KopfLeiste(s)
            ReiterLeiste(reiter, mitschrift)
            ReiterInhalt(reiter, mitschrift)
            EingabeAnsicht(feld).frame(height: 62)
        }
        RechteSpalte(s, pr).frame(width: 450)
    }, 1500, 900, "fenster-tabs")
reiterBild(.log, "tabs-log")
// Claude zeigt einen Dialog, der Nutzer hat danach selbst „Befehle“ gewählt: orangener Punkt am Terminal.
reiter.dialogSetzen(true)
precondition(reiter.aktiv == .terminal)
reiterBild(.befehle, "tabs-befehle")
reiter.dialogSetzen(false)
precondition(reiter.aktiv == .befehle)
reiter.waehlen(.log)
reiter.dialogSetzen(true)
reiter.dialogSetzen(false)
precondition(reiter.aktiv == .log, "Dialog: zurück zum Reiter davor")
reiterBild(.agents, "tabs-agents")
mitschrift.agentOffen = "a1"
reiterBild(.agents, "tabs-agent")
mitschrift.agentOffen = nil

// MARK: - Dialog-Karte: Claudes Auswahldialog aus dem Terminal (erfundene Bildschirme)

let randLinie = String(repeating: "─", count: 90)
let strichLinie = String(repeating: "╌", count: 90)
let bildschirmFreigabe = [
    "⏺ Ich lege die Sicherung jetzt an.",
    "",
    "  Running 1 shell command…",
    "",
    randLinie,
    " Bash command",
    " Run shell command",
    strichLinie,
    " │ npm run backup -- --ziel /tmp/sicherung",
    strichLinie,
    "",
    " │ Hook PreToolUse:Bash requires confirmation for this command:",
    " │ Sicherung nach /tmp schreiben.",
    "",
    " Do you want to proceed?",
    " ❯ 1. Yes",
    "   2. Yes, and always allow access to /tmp from this project and every",
    "      other session",
    "   3. No",
    "",
    " tab to amend · ctrl+x r to report unwanted prompt · esc to cancel",
    String(repeating: "─", count: 70) + " login-seite ─",
]
let bildschirmVertrauen = [
    randLinie,
    " Accessing workspace:",
    " /Users/demo/projekte/website",
    " Quick safety check: Is this a project you created or one you trust?",
    " ❯ No, exit",
    "   Yes, I trust this folder",
    " enter to confirm · esc to cancel",
]
let bildschirmText = [
    "⏺ Drei Schritte fehlen noch:",
    "  1. Tests ergänzen",
    "  2. Texte übersetzen",
    "  3. Bilder tauschen",
    "",
    randLinie,
    "❯ ",
    randLinie,
]
do {
    var geprueft = 0
    func pruef(_ ok: Bool, _ was: String) { precondition(ok, "Dialog: " + was); geprueft += 1 }
    let d = TerminalDialog.lesen(bildschirmFreigabe)
    pruef(d != nil, "Freigabe erkannt")
    pruef(d?.titel == "Bash command", "Titel \(d?.titel ?? "-")")
    pruef(d?.frage == "Do you want to proceed?", "Frage")
    pruef(d?.optionen.map(\.text) == ["Yes", "Yes, and always allow access to /tmp from this project and every other session", "No"], "Optionen \(d?.optionen.map(\.text) ?? [])")
    pruef(d?.zeilen.first(where: \.code)?.text == "npm run backup -- --ziel /tmp/sicherung", "Befehl als Code")
    pruef(d?.abbrechbar == true && d?.markiert == 0, "abbrechbar und markiert")
    pruef(d.map { $0.tasten($0.optionen[2]) } == "3", "Ziffer als Taste")
    let v = TerminalDialog.lesen(bildschirmVertrauen)
    pruef(v?.optionen.map(\.text) == ["No, exit", "Yes, I trust this folder"], "ohne Ziffern \(v?.optionen.map(\.text) ?? [])")
    pruef(v.map { $0.tasten($0.optionen[1]) } == "\u{1b}[B\r", "Pfeil und Enter")
    pruef(TerminalDialog.lesen(bildschirmText) == nil, "nummerierte Liste im Text ist kein Dialog")
    let mitNull = bildschirmFreigabe.map { $0.replacingOccurrences(of: " ", with: "\u{0}") }
    pruef(TerminalDialog.lesen(mitNull)?.optionen.first?.nr == 1, "Nullzeichen statt Leerzeichen")
    let huelle = Huelle(rootView: Color.white.frame(width: 100, height: 100))
    huelle.frame = NSRect(x: 0, y: 0, width: 100, height: 100)
    let ueber = NSView(frame: huelle.frame)
    ueber.addSubview(huelle)
    pruef(ueber.hitTest(NSPoint(x: 50, y: 50)) != nil, "sichtbare Fläche fängt Klicks")
    huelle.isHidden = true
    pruef(ueber.hitTest(NSPoint(x: 50, y: 50)) === ueber, "versteckte Fläche lässt Klicks durch")
    print("Selbsttest Dialog \(geprueft)/\(geprueft) grün")
}
do {
    var geprueft = 0
    func pruef(_ ok: Bool, _ was: String) { precondition(ok, "Skills: " + was); geprueft += 1 }
    let befehle = ["harness", "team:finish", "clear", "code-review", "docs", "pane", "exit", "lage"]
    let verlauf = ["harness", "code-review", "anthropic-skills:docs"]
    let platte = ["harness", "lage"]
    pruef(SkillListe.auswaehlen(befehle: befehle, verlauf: verlauf, platte: platte) == ["harness", "team:finish", "code-review", "docs", "lage"],
          "Auswahl \(SkillListe.auswaehlen(befehle: befehle, verlauf: verlauf, platte: platte))")
    pruef(SkillListe.auswaehlen(befehle: nil, verlauf: verlauf, platte: platte) == ["harness", "lage", "code-review", "anthropic-skills:docs"], "ohne Befehlsliste")
    pruef(SkillListe.auswaehlen(befehle: [], verlauf: verlauf, platte: platte).isEmpty, "leere Befehlsliste")
    let zeilen = [
        #"{"type":"user","message":{"content":"skill_listing ist hier nur Text"}}"#,
        #"{"type":"attachment","attachment":{"type":"skill_listing","names":["a","team:b"],"isInitial":true}}"#,
        #"{"type":"assistant","message":{"content":"x"}}"#,
        #"{"type":"attachment","attachment":{"type":"skill_listing","names":["team:b","c"],"isInitial":false}}"#,
    ]
    pruef(SkillListe.ausVerlauf(Data(zeilen.joined(separator: "\n").utf8)) == ["a", "team:b", "c"], "aus dem Verlauf \(SkillListe.ausVerlauf(Data(zeilen.joined(separator: "\n").utf8)))")
    let schirm = NSRect(x: 0, y: 25, width: 1440, height: 875)
    pruef(Auswahl.einpassen(NSRect(x: 100, y: -200, width: 230, height: 300), in: schirm).minY == 25, "unten abgeschnitten wird hochgeschoben")
    pruef(Auswahl.einpassen(NSRect(x: 1400, y: 300, width: 466, height: 300), in: schirm).maxX == 1440, "rechts abgeschnitten wird nach links geschoben")
    pruef(Auswahl.einpassen(NSRect(x: 10, y: 10, width: 230, height: 2000), in: schirm).height == 875, "höchstens so hoch wie der Bildschirm")
    pruef(Auswahl.einpassen(NSRect(x: 10, y: 100, width: 230, height: 300), in: schirm) == NSRect(x: 10, y: 100, width: 230, height: 300), "passt schon")
    print("Selbsttest Skills \(geprueft)/\(geprueft) grün")
}
do {
    var geprueft = 0
    func pruef(_ ok: Bool, _ was: String) { precondition(ok, "Übersicht: " + was); geprueft += 1 }
    // Letzte Antwort: der Zeitstempel der letzten Zeile von Claude, abgeschnittene erste Zeile zählt nicht.
    let verlauf = [
        #"ant","timestamp":"2026-12-09T08:00:00.000Z"}"#,
        #"{"type":"assistant","timestamp":"2026-12-09T09:00:00.000Z","message":{"content":"a"}}"#,
        #"{"type":"user","timestamp":"2026-12-09T09:05:00.000Z","message":{"content":"type assistant"}}"#,
    ].joined(separator: "\n")
    pruef(SessionZusatz.letzteAntwort(Data(verlauf.utf8)) == 1796806800, "letzte Antwort \(SessionZusatz.letzteAntwort(Data(verlauf.utf8)) ?? -1)")
    pruef(SessionZusatz.letzteAntwort(Data(#"{"type":"user","timestamp":"2026-12-09T09:05:00Z"}"#.utf8)) == nil, "ohne Antwort")
    pruef(SessionZusatz.prozent(Data(#"{"context_window":{"used_percentage":38,"remaining_percentage":62}}"#.utf8)) == 38, "Kontext")
    pruef(SessionZusatz.prozent(Data(#"{"model":{}}"#.utf8)) == nil, "ohne Kontext")
    // Favoriten stehen oben, ein umgeschalteter Stern sortiert sofort um.
    let punkte = ["a", "b", "c", "d"].map { n in MenuePunkt(n, favorit: n == "c") {} }
    pruef(Menue.reihenfolge(punkte) == ["c", "a", "b", "d"], "Favorit oben")
    pruef(Menue.reihenfolge(punkte, sterne: ["d": true, "c": false]) == ["d", "a", "b", "c"], "Stern umgeschaltet")
    // Projekte entstehen nur von Hand: Sessions in neuen Ordnern legen keine Karte an, bestehende Karten bleiben.
    let pb = Projekte(reihenfolge: ["/tot/a", "/lebt"])
    pb.setzen([
        AgentSession(id: "z1", kurz: "z1", name: "", cwd: "/lebt/.claude/worktrees/w", kind: "background", state: "working", startedAt: 1),
        AgentSession(id: "z2", kurz: "z2", name: "", cwd: "/fremd", kind: "background", state: "working", startedAt: 2),
    ])
    pruef(pb.reihenfolge == ["/tot/a", "/lebt"], "setzen legt keine Karte an \(pb.reihenfolge)")
    pruef(pb.aktiveProjekte() == ["/lebt", "/fremd"], "Aktiv: Karte zuerst, Ordner ohne Karte danach \(pb.aktiveProjekte())")
    pruef(Projekte(reihenfolge: ["/lebt/.claude/worktrees/w", "/lebt"]).reihenfolge == ["/lebt"], "Worktree-Pfad wird Projekt")
    // cwd aus einer Verlaufszeile lesen, auch hinter einem Bild über 64 KB.
    let bild = #"{"type":"user","image":""# + String(repeating: "A", count: 70_000) + #"","cwd":"/p/.claude/worktrees/x\\y","n":1}"#
    pruef(Verlauf.cwdAus(Data(bild.utf8)) == #"/p/.claude/worktrees/x\y"#, "cwd nach Bild")
    pruef(Verlauf.cwdAus(Data(#"{"type":"x"}"#.utf8)) == nil, "ohne cwd")
    // Auswahl: Cmd+Klick nimmt dazu und heraus, Shift+Klick nimmt den Bereich.
    let pt = Projekte(reihenfolge: [web])
    pt.setzen(pr.sessions.filter { $0.projekt == web })
    pt.offen = web
    let folge = pt.sichtbareFolge().map(\.id)
    pt.auswaehlen(folge[0], bereich: false)
    pt.auswaehlen(folge[3], bereich: true)
    pruef(pt.auswahl.count == 4, "Bereich \(pt.auswahl)")
    pt.auswaehlen(folge[1], bereich: false)
    pruef(pt.auswahl.count == 3 && !pt.auswahl.contains(folge[1]), "Cmd+Klick nimmt heraus")
    // Mehrfachmenü: nur Skills, die alle gewählten Sessions kennen.
    pt.skillsLesen = { s in s.id == folge[0] ? ["commit", "team:finish", "lint"] : ["team:finish", "commit"] }
    let m = pt.menueAuswahl()
    pruef(m.first { $0.titel == "Skills" }?.unter?.map(\.titel) == ["commit", "team:finish"], "gemeinsame Skills")
    pruef(m.contains { $0.titel == "In Gruppe hinzufügen" } && m.contains { $0.titel.hasPrefix("Aus der Liste entfernen (") }, "Punkte \(m.map(\.titel))")
    pruef(m.last?.titel.hasPrefix("Auch arbeitende beenden (") == true, "Arbeitende nur mit eigenem Punkt am Ende \(m.map(\.titel))")
    pruef(pt.taste(53) && pt.auswahl.isEmpty, "Esc leert die Auswahl")
    // Shift+Klick ohne Anker beginnt bei der geklickten Session, nie bei der Tastatur-Markierung.
    pt.markiert = folge[4]
    pt.auswaehlen(folge[1], bereich: true)
    pruef(pt.auswahl == [folge[1]], "Shift ohne Anker \(pt.auswahl)")
    pt.auswaehlen(folge[3], bereich: true)
    pruef(Set(pt.auswahl) == Set(folge[1...3]), "Bereich von oben nach unten \(pt.auswahl)")
    pt.auswaehlen(folge[2], bereich: true)
    pruef(Set(pt.auswahl) == Set(folge[1...2]), "neuer Bereich ersetzt den alten \(pt.auswahl)")
    pt.auswahl = []
    pt.auswaehlen(folge[0], bereich: true)
    pruef(pt.auswahl == [folge[0]], "nach dem Leeren kein alter Anker \(pt.auswahl)")
    pt.auswahl = []
    // Neue Session in einer Gruppe: Gruppenname mit Leerzeichen und Bindestrich.
    pt.gruppeAnlegen(web)
    let g1 = pt.gruppen[web]![0].id
    pt.gruppeAendern(g1, pfad: web) { $0.name = "e4" }
    pt.entwurfBeginnen(web, gruppe: g1)
    pruef(pt.entwurfText == "" && pt.entwurfVorgabe == "", "In der Gruppe steht kein Ordnername im Feld \(pt.entwurfText)")
    var gestartet: [(String, String?, String?)] = []
    pt.neueSessionInGruppe = { o, g, n in gestartet.append((o, g, n)) }
    pt.neueSession = { o, n in gestartet.append((o, nil, n)) }
    pt.entwurfText = "Mikes Liste"
    pt.entwurfFertig()
    pruef(gestartet.last?.2 == "\(Projekte.name(web)) - e4 - Mikes Liste" && gestartet.last?.1 == g1, "Name mit Projekt und Ordner \(gestartet)")
    pt.entwurfBeginnen(web, gruppe: nil)
    pt.entwurfText = "Ohne Ordner"
    pt.entwurfFertig()
    pruef(gestartet.last?.2 == "\(Projekte.name(web)) - _ - Ohne Ordner" && gestartet.last?.1 == nil, "Ohne Ordner steht der Platzhalter \(gestartet)")
    pt.entwurfBeginnen(web, gruppe: nil)
    pt.entwurfText = "E4 - Gewählt per Kürzel"
    pt.entwurfFertig()
    pruef(gestartet.last?.2 == "\(Projekte.name(web)) - e4 - Gewählt per Kürzel" && gestartet.last?.1 == g1, "Oben getipptes Kürzel wählt den Ordner \(gestartet)")
    // Name im Schema, Umzug zwischen Ordnern benennt um.
    let pn = Projekte(reihenfolge: [web])
    let pname = Projekte.name(web)
    func sess(_ id: String, _ name: String, kind: String = "background") -> AgentSession {
        AgentSession(id: id, kurz: id + "0000", name: name, cwd: web, kind: kind, state: "done", startedAt: 1796000000)
    }
    pn.setzen([sess("s1", "\(pname) - _ - Alpha"), sess("s2", "Altname ohne Schema")])
    pn.gruppeAnlegen(web)
    let ga = pn.gruppen[web]![0].id
    pn.gruppeAendern(ga, pfad: web) { $0.name = "Mystic" }
    pn.gruppeAnlegen(web)
    let gb = pn.gruppen[web]![0].id
    pn.gruppeAendern(gb, pfad: web) { $0.name = "Pink" }
    pn.benennt = nil   // Benennen beendet (Enter)
    var umbenannt: [String: String] = [:]
    pn.umbenennen = { s, n in umbenannt[s.id] = n }
    pn.legen("s1", inGruppe: ga, pfad: web)
    pruef(umbenannt["s1"] == "\(pname) - Mystic - Alpha", "Rein in den Ordner setzt den Ordner an die Stelle \(umbenannt)")
    pn.legen("s1", inGruppe: gb, pfad: web)
    pruef(umbenannt["s1"] == "\(pname) - Pink - Alpha", "Von Ordner zu Ordner ersetzt den Ordner \(umbenannt)")
    pn.legen("s1", inGruppe: nil, pfad: web)
    pruef(umbenannt["s1"] == "\(pname) - _ - Alpha", "Aus dem Ordner nimmt den Ordner heraus, Platzhalter bleibt \(umbenannt)")
    pn.legen("s2", inGruppe: ga, pfad: web)
    pruef(umbenannt["s2"] == "\(pname) - Mystic - Altname ohne Schema", "Alter Name ohne Schema bekommt das Schema \(umbenannt)")
    // Der Ordner steht im Namen: fortgesetzte Session liegt wieder im Ordner.
    pn.setzen([sess("s3", "\(pname) - Pink - Beta", kind: "beendet")])
    pruef(pn.gruppeVon("s3", pfad: web) == gb, "Session mit Ordner im Namen liegt im Ordner")
    pn.setzen([sess("s3", "\(pname) - _ - Beta")])
    pruef(pn.gruppeVon("s3", pfad: web) == nil, "Platzhalter im Namen nimmt die Session aus dem Ordner")
    // Fallback: laufende Session ohne Schema bekommt Name und Ordner aus dem alten Namensanfang.
    umbenannt = [:]
    pn.setzen([sess("s4", "Pink - Altfall")])
    pruef(umbenannt["s4"] == "\(pname) - Pink - Altfall" && pn.gruppeVon("s4", pfad: web) == gb, "Fallback für alten Namen mit Ordneranfang \(umbenannt)")
    pruef(pn.normiert(sess("s5", "Frei benannt")).voll == "\(pname) - _ - Frei benannt", "Fallback ohne Ordner: Platzhalter")
    // Schema-Parser
    pruef(SessionName.teile("a - b - c - d")?.name == "c - d" && SessionName.teile("a - b") == nil && SessionName.teile("a -  - c") == nil, "Parser")
    pt.gruppen[web] = nil
    // Reiter Resume: beendete Sessions, auch aus Gruppen.
    pt.imProjekt = .resume
    pruef(pt.sichtbareFolge().allSatisfy(\.beendet), "Resume nur beendete")
    // Resume mit Verläufen wie claude --resume: nur ausgeblendete und aus Claudes Liste entfernte, nichts aus dem Projektreiter.
    let laeuft = pt.sessions.first { $0.arbeitet }!
    let fertig = pt.sessions.first { !$0.beendet && !$0.arbeitet && !$0.wartet }!
    func eintrag(_ id: String, _ zeit: Double) -> AgentSession {
        AgentSession(id: id, kurz: String(id.prefix(8)), name: "Verlauf \(id)", cwd: web, kind: "beendet", state: "beendet", startedAt: zeit)
    }
    pt.verlaufAlle[web] = [eintrag("weg", 300), eintrag(laeuft.id, 200), eintrag(fertig.id, 100)]
    pt.ausblenden("weg")
    let rl = pt.sichtbareFolge()
    pruef(rl.first?.id == "weg", "entfernte und ausgeblendete Session steht in Resume \(rl.map(\.id))")
    pruef(!rl.contains { $0.id == laeuft.id }, "arbeitende Session fehlt in Resume")
    pruef(!rl.contains { $0.id == fertig.id }, "Session, die der Projektreiter führt, fehlt in Resume \(rl.map(\.id))")
    pruef(rl.map(\.id) == ["weg"], "Resume nur mit Verläufen außerhalb des Projektreiters \(rl.map(\.id))")
    pt.einblenden("weg")
    pt.verlaufAlle = [:]
    pt.imProjekt = .alle
    // Abgebrochener Zug: nach dem Loslassen ohne Ablegen gilt wieder der Stand vor dem Zug.
    pt.gruppeAnlegen(web)
    let gz = pt.gruppen[web]![0].id
    pt.zugBeginnen("a1")
    pt.legen("a1", inGruppe: gz, pfad: web)
    let t0 = Date()
    pt.ziehenAufraeumen(jetzt: t0, maustaste: false)
    pruef(pt.gruppeVon("a1", pfad: web) == gz, "während 1,5 s bleibt die Vorschau")
    pt.ziehenAufraeumen(jetzt: t0.addingTimeInterval(2), maustaste: false)
    pruef(pt.gruppeVon("a1", pfad: web) == nil && pt.zieht == nil, "abgebrochener Zug zurückgesetzt")
    pt.zugBeginnen("a1")
    pt.legen("a1", inGruppe: gz, pfad: web)
    pt.zugFertig()
    pt.ziehenAufraeumen(jetzt: t0.addingTimeInterval(5), maustaste: false)
    pruef(pt.gruppeVon("a1", pfad: web) == gz, "abgelegter Zug bleibt")
    pt.gruppeLoeschen(gz, pfad: web)
    // Prompt-Entwurf: bleibt je Session, leerer Text löscht ihn.
    pt.entwurfMerken("a1", text: "Halbfertiger Prompt", bilder: [:], zaehler: 0)
    pruef(pt.entwuerfe["a1"] == "Halbfertiger Prompt", "Entwurf gemerkt")
    pt.entwurfMerken("a1", text: "  ", bilder: [:], zaehler: 0)
    pruef(pt.entwuerfe["a1"] == nil, "leerer Entwurf gelöscht")
    // Ungelesen: neue Antwort nach dem letzten Öffnen, nicht während Claude arbeitet, nicht in offener Session.
    pt.gesehenBasis = 100
    pt.zusatzSetzen(kontext: [:], antwort: ["a1": 200, "a2": 200, "a5": 200, "a3": 50])
    let s = Dictionary(uniqueKeysWithValues: pt.sessions.map { ($0.id, $0) })
    pruef(pt.ungelesen(s["a1"]!) && !pt.ungelesen(s["a3"]!), "neue und alte Antwort")
    pruef(!pt.ungelesen(s["a2"]!), "arbeitet zählt nicht")
    pt.sichtbar = ["a5"]
    pruef(!pt.ungelesen(s["a5"]!), "offene Session zählt nicht")
    pt.gesehenSetzen("a1")
    pruef(!pt.ungelesen(s["a1"]!), "nach dem Öffnen gelesen")
    print("Selbsttest Übersicht \(geprueft)/\(geprueft) grün")
}
MainActor.assumeIsolated { scrollSelbsttest() }
// Popups oben rechts (Glühbirne, offen): Projekt, darunter Ordner, darunter nur der Sessionname.
do {
    var geprueft = 0
    func pruef(_ ok: Bool, _ was: String) { precondition(ok, "Popups: " + was); geprueft += 1 }
    let werkstatt = "\(basis)/Werkstatt", app = "\(basis)/mobile-app"
    func sess(_ id: String, _ name: String, _ cwd: String, _ state: String, _ zeit: Double) -> AgentSession {
        AgentSession(id: id, kurz: id + "000000", name: name, cwd: cwd, kind: "background", state: state, startedAt: zeit)
    }
    // Zustand je Session: aktiv (Glühbirne) oder alle fertig (offen).
    func daten(_ aktiv: Bool) -> [AgentSession] {
        [("k1", "Werkstatt - Stadthalle Nord - Hallenplan für Januar prüfen", "blocked"),
         ("k2", "Werkstatt - Stadthalle Nord - Newsletter Dezember entwerfen", "working"),
         ("k3", "Werkstatt - Stadthalle Nord - Rechnung Oktober", "working"),
         ("r1", "Werkstatt - Radverleih - Storno-Regeln klären", "blocked"),
         ("l1", "Werkstatt - _ - Steuerordner sortieren", "working"),
         ("m1", "mobile-app - Release 2.4 - Login per Face-ID", "blocked"),
         ("m2", "mobile-app - _ - Push-Benachrichtigungen", "working")]
            .enumerated().map { i, e in
                sess(e.0, e.1, e.0.hasPrefix("m") ? app : werkstatt, aktiv ? e.2 : "done", 1796736000 - Double(i) * 1000)
            }
    }
    let pa = Projekte(reihenfolge: [werkstatt, app])
    for name in ["Radverleih", "Stadthalle Nord"] {
        pa.gruppeAnlegen(werkstatt)
        pa.gruppeAendern(pa.gruppen[werkstatt]![0].id, pfad: werkstatt) { $0.name = name }
    }
    pa.benennt = nil
    pa.setzen(daten(true))
    let po = Projekte(reihenfolge: [werkstatt, app])
    po.setzen(daten(false))
    let k1 = pa.sessions.first { $0.id == "k1" }!, l1 = pa.sessions.first { $0.id == "l1" }!
    pruef(pa.ordnerUndName(k1) == ("Stadthalle Nord", "Hallenplan für Januar prüfen"), "Ordner und Name \(pa.ordnerUndName(k1))")
    pruef(pa.ordnerUndName(l1) == (nil, "Steuerordner sortieren"), "ohne Ordner nur der Name \(pa.ordnerUndName(l1))")
    pruef(pa.ordnerUndName(sess("x1", "Plakat drucken", werkstatt, "done", 0)) == (nil, "Plakat drucken"), "alter Name ohne Schema")
    pruef(pa.ordnerUndName(sess("x2", "Radverleih - Fahrplan", werkstatt, "done", 0)) == ("Radverleih", "Fahrplan"), "alter Name mit Ordneranfang")
    let bloecke = pa.ordnerBloecke(pa.alle(in: werkstatt).filter { $0.wartet || $0.arbeitet })
    pruef(bloecke.map(\.ordner) == [nil, "Stadthalle Nord", "Radverleih"], "erst ohne Ordner, dann die Ordner \(bloecke.map(\.ordner))")
    pruef(bloecke.map(\.sessions.count) == [1, 3, 1], "Sessions je Ordner \(bloecke.map(\.sessions.count))")
    let gross = po.ordnerBloecke([sess("y1", "Werkstatt - Radverleih - A", werkstatt, "done", 0), sess("y2", "Werkstatt - radverleih - B", werkstatt, "done", 0)])
    pruef(gross.count == 1 && gross[0].sessions.count == 2, "Ordner ohne Groß/Klein zusammen")
    pruef(po.nachProjekten(po.offeneSessions()).map(\.pfad) == [werkstatt, app], "offen: Projekte nach neuester Session")
    // Reiter: Projekt, darunter lose Sessions und Ordner eingerückt, im Ordner die Sessions weiter eingerückt. Jede Zeile nur ihr eigener Name.
    func baum(_ p: Projekte, _ offen: Bool) -> [String] { Meldungen.zeilen(p, offen: offen).map { "\($0.ebene) \($0.titel)" } }
    func reiter(_ p: Projekte, _ offen: Bool, _ titel: String) -> PopupZeile? { Meldungen.zeilen(p, offen: offen).first { $0.session == nil && $0.titel == titel } }
    let voll = ["0 Werkstatt", "1 Steuerordner sortieren", "1 Stadthalle Nord", "2 Hallenplan für Januar prüfen", "2 Newsletter Dezember entwerfen",
                "2 Rechnung Oktober", "1 Radverleih", "2 Storno-Regeln klären", "0 mobile-app", "1 Push-Benachrichtigungen", "1 Release 2.4", "2 Login per Face-ID"]
    pruef(baum(pa, false) == voll, "Glühbirne: alles aufgeklappt \(baum(pa, false))")
    pruef(baum(po, true) == voll, "offen: alles aufgeklappt \(baum(po, true))")
    pruef(Meldungen.zeilen(pa, offen: false).filter { $0.session != nil }.allSatisfy { !$0.titel.contains("Werkstatt") && !$0.titel.contains("mobile-app") }, "kein Projektname vor der Session")
    let zahlen = ["Werkstatt", "Stadthalle Nord", "Radverleih", "mobile-app", "Release 2.4"].map { t in reiter(pa, false, t).map { "\($0.zahl.warten)/\($0.zahl.arbeiten)" } ?? "-" }
    pruef(zahlen == ["2/3", "1/2", "1/0", "1/1", "1/0"], "Zahlen an Projekt und Ordner \(zahlen)")
    pruef(reiter(po, true, "Stadthalle Nord").map { $0.zahl.warten + $0.zahl.arbeiten } == 0, "offen: keine Zahlen für wartend oder arbeitend")
    let stadthalle = Meldungen.schluessel(offen: false, werkstatt, ordner: "Stadthalle Nord")
    pruef(stadthalle == Meldungen.schluessel(offen: false, werkstatt, ordner: " stadthalle nord"), "Ordnerschlüssel ohne Groß/Klein")
    pruef(stadthalle != Meldungen.schluessel(offen: true, werkstatt, ordner: "Stadthalle Nord"), "jedes Popup klappt für sich")
    Meldungen.klappen(pa, stadthalle)
    pruef(baum(pa, false) == voll.filter { !["2 Hallenplan für Januar prüfen", "2 Newsletter Dezember entwerfen", "2 Rechnung Oktober"].contains($0) },
          "Ordner zu blendet nur seine Sessions aus \(baum(pa, false))")
    pruef(reiter(pa, false, "Stadthalle Nord").map { "\($0.auf) \($0.zahl.warten)/\($0.zahl.arbeiten)" } == "false 1/2", "zugeklappter Ordner zeigt seine Zahlen")
    pruef(baum(po, true) == voll, "offen bleibt aufgeklappt")
    let werkstattZu = Meldungen.schluessel(offen: false, werkstatt)
    Meldungen.klappen(pa, werkstattZu)
    pruef(baum(pa, false) == ["0 Werkstatt", "0 mobile-app", "1 Push-Benachrichtigungen", "1 Release 2.4", "2 Login per Face-ID"], "Projekt zu blendet alles darunter aus \(baum(pa, false))")
    pruef(reiter(pa, false, "Werkstatt").map { "\($0.auf) \($0.zahl.warten)/\($0.zahl.arbeiten)" } == "false 2/3", "zugeklapptes Projekt zeigt seine Zahlen")
    Meldungen.klappen(pa, werkstattZu)
    pruef(baum(pa, false).count == 9 && reiter(pa, false, "Stadthalle Nord")?.auf == false, "Projekt wieder auf: Ordner bleibt zu")
    // Höhe: bis 12 Punkt über die Unterkante des Fensters, nie unter den Bildschirmrand.
    let schirm = NSRect(x: 0, y: 60, width: 1800, height: 1000)
    pruef(Meldungen.fensterHoehe(zeiger: NSPoint(x: 900, y: 900), fenster: NSRect(x: 100, y: 200, width: 1200, height: 740), schirm: schirm) == 672, "so hoch wie das Fenster")
    pruef(Meldungen.fensterHoehe(zeiger: NSPoint(x: 900, y: 900), fenster: NSRect(x: 100, y: -300, width: 1200, height: 1240), schirm: schirm) == 812, "Fenster ragt unten hinaus: Bildschirmrand")
    pruef(Meldungen.fensterHoehe(zeiger: NSPoint(x: 900, y: 250), fenster: NSRect(x: 100, y: 200, width: 1200, height: 80), schirm: schirm) == 160, "kleines Fenster: Mindesthöhe")
    // Rot, Orange, Grün: jede Session zählt einmal.
    let rot = AgentSession.lesen(Data(#"[{"sessionId":"q1","cwd":"/a","kind":"interactive","status":"waiting","waitingFor":"permission prompt"},{"sessionId":"q2","cwd":"/a","kind":"background","state":"blocked","status":"idle"},{"sessionId":"q3","cwd":"/a","kind":"background","state":"working","status":"busy"},{"sessionId":"q4","cwd":"/a","kind":"background","state":"working","status":"waiting"}]"#.utf8))
    let zr = Zaehler(rot)
    pruef(zr.fragen == 2 && zr.warten == 1 && zr.arbeiten == 1, "Erlaubnisfrage rot, fertig orange, arbeitet grün \(zr)")
    pruef(rot[0].wartet && rot[0].fragt && !rot[1].fragt, "eine Frage zählt auch als wartend, wartend nicht als Frage")
    Meldungen.klappen(pa, werkstattZu)
    Meldungen.klappen(pa, Meldungen.schluessel(offen: false, app))
    let zwei: CGFloat = 18 + 32 + 40, hZwei = Meldungen.hoehe(pa, offen: false)
    pruef(hZwei == zwei, "zwei zugeklappte Projekte \(hZwei)")
    pa.popupZu = []
    // Bild: oben beide aufgeklappt, unten in beiden der Ordner „Stadthalle Nord“ zugeklappt (eigene Projekte, damit oben nichts mitklappt).
    // Ganze Höhe aller Zeilen, im Popup scrollt, was unter das Fenster reicht.
    let paZu = Projekte(reihenfolge: [werkstatt, app]), poZu = Projekte(reihenfolge: [werkstatt, app])
    for name in ["Radverleih", "Stadthalle Nord"] {
        paZu.gruppeAnlegen(werkstatt)
        paZu.gruppeAendern(paZu.gruppen[werkstatt]![0].id, pfad: werkstatt) { $0.name = name }
    }
    paZu.benennt = nil
    paZu.setzen(daten(true))
    poZu.setzen(daten(false))
    Meldungen.klappen(paZu, stadthalle)
    Meldungen.klappen(poZu, Meldungen.schluessel(offen: true, werkstatt, ordner: "Stadthalle Nord"))
    func paar(_ a: Projekte, _ o: Projekte) -> (some View, CGFloat) {
        let ha = Meldungen.hoehe(a, offen: false), ho = Meldungen.hoehe(o, offen: true)
        return (HStack(alignment: .top, spacing: 16) {
            Meldungen.vorschau(a, offen: false).frame(width: Meldungen.breite, height: ha)
            Meldungen.vorschau(o, offen: true).frame(width: Meldungen.breite, height: ho)
        }.frame(height: max(ha, ho), alignment: .top), max(ha, ho))
    }
    let (auf, hAuf) = paar(pa, po), (zu, hZu) = paar(paZu, poZu)
    png(VStack(alignment: .leading, spacing: 16) { auf; zu }.padding(12).frame(maxHeight: .infinity, alignment: .top).background(Farbe.flaeche),
        Meldungen.breite * 2 + 40, hAuf + hZu + 40, "popups")
    // Popup in einem niedrigen Fenster: Balken steht fest, Rollen bewegt die Liste, die erste Zeile steht oben. Eine Session fragt (rot).
    let pr = Projekte(reihenfolge: [werkstatt, app])
    pr.setzen(daten(true).map { s in
        s.id != "k1" ? s : AgentSession(id: s.id, kurz: s.kurz, name: s.name, cwd: s.cwd, kind: s.kind, state: "blocked", startedAt: s.startedAt, fragt: true)
    })
    pruef(Meldungen.zeilen(pr, offen: false)[0].zahl == Zaehler(pr.sessions.filter { $0.projekt == werkstatt }) && Meldungen.zeilen(pr, offen: false)[0].zahl.fragen == 1, "Projekt zählt die Frage")
    for (hoehe, name) in [(CGFloat(240), "popup-rollen"), (CGFloat(560), "popup-hoch")] {
        let w = NSWindow(contentRect: NSRect(x: 0, y: 0, width: Meldungen.breite, height: hoehe), styleMask: [.borderless], backing: .buffered, defer: false)
        w.appearance = Design.erscheinung
        let v = NSHostingView(rootView: Meldungen.vorschau(pr, offen: false))
        w.contentView = v
        v.layoutSubtreeIfNeeded()
        func suche(_ v: NSView) -> NSScrollView? { (v as? NSScrollView) ?? v.subviews.lazy.compactMap(suche).first }
        guard let s = suche(v), let d = s.documentView else { preconditionFailure("Popups: kein Scrollbereich") }
        s.layoutSubtreeIfNeeded()
        pruef(s.scrollerStyle == .legacy && !s.autohidesScrollers && s.verticalScroller?.isHidden == false, "Scrollbalken immer sichtbar")
        pruef(abs(d.frame.minY) < 1 && s.documentVisibleRect.minY == 0, "Liste beginnt oben \(d.frame)")
        let ueber = d.frame.height - s.contentView.bounds.height
        pruef(hoehe < 300 ? ueber > 50 : ueber <= 0, "Überlauf bei Höhe \(hoehe): \(ueber)")
        if ueber > 0 {
            s.contentView.scroll(to: NSPoint(x: 0, y: ueber))
            s.reflectScrolledClipView(s.contentView)
            s.layoutSubtreeIfNeeded()
            pruef(abs(s.documentVisibleRect.maxY - d.frame.height) < 1 && abs(d.frame.minY) < 1, "Rollen bis zur letzten Zeile")
            s.contentView.scroll(to: .zero)
            s.reflectScrolledClipView(s.contentView)
        }
        if let rep = v.bitmapImageRepForCachingDisplay(in: v.bounds) {
            v.cacheDisplay(in: v.bounds, to: rep)
            try? rep.representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: "\(ziel)/\(name).png"))
        }
    }
    print("Selbsttest Popups \(geprueft)/\(geprueft) grün")
}
MainActor.assumeIsolated { aktivSelbsttest() }   // Reiter Aktiv als Baum, oben und im Projekt (AktivSelbsttest.swift)
MainActor.assumeIsolated {
    let dz = DialogZustand()
    dz.imTerminal = {}   // Terminal-Karte zeigt „Im Terminal“, im Chat fehlt der Knopf
    dz.zeigen(TerminalDialog.lesen(bildschirmFreigabe))
    precondition(dz.dialog != nil, "Karte zeigt den Dialog")
    png(DialogKarte(dz).background(Farbe.inhalt), 760, 470, "dialog-karte")
    var gesendet = ""
    dz.senden = { gesendet = $0 }
    dz.waehlen(dz.dialog!.optionen[0])
    precondition(gesendet == "1" && dz.dialog == nil, "Klick sendet die Ziffer")
    dz.zeigen(TerminalDialog.lesen(bildschirmFreigabe))
    precondition(dz.dialog == nil, "gleicher Dialog nach dem Klick keine zweite Karte")

    // Langer Diff (Edit file): ein Code-Block im Scrollbereich, Knöpfe bleiben sichtbar.
    var lang = [randLinie, " Edit file", " nextcloud.py", strichLinie]
    for i in 100..<130 { lang.append(" \(i) " + (i % 3 == 0 ? "+" : " ") + "    zeile\(i) = wert(\(i))") }
    lang += [strichLinie, " Do you want to make this edit to nextcloud.py?", " ❯ 1. Yes", "   2. Yes, allow all edits during this session", "   3. No", "", " esc to cancel", String(repeating: "─", count: 70) + " name ─"]
    let ld = TerminalDialog.lesen(lang)
    precondition(ld != nil && ld!.zeilen.count >= 30, "langer Diff wird gelesen")
    precondition(DialogKarte.gruppen(ld!.zeilen).count <= 2, "Diff-Zeilen werden ein Block")
    let lz = DialogZustand()
    lz.zeigen(ld)
    png(DialogKarte(lz).background(Farbe.inhalt), 760, 560, "dialog-karte-lang")
}

// MARK: - Bilderablage: neuer Ordner, Löschung nach 7 Tagen (Wegwerf-Ordner unter /tmp)

MainActor.assumeIsolated {
    var geprueft = 0
    func pruef(_ ok: Bool, _ was: String) { precondition(ok, "Bilderablage: " + was); geprueft += 1 }
    let fm = FileManager.default
    let wurzel = NSTemporaryDirectory() + "orchestrator-bilderablage-\(getpid())"
    let ordner = wurzel + "/theorchestrator/bilder"
    try? fm.createDirectory(atPath: ordner, withIntermediateDirectories: true)
    func datei(_ name: String, alter tage: Double, in o: String = ordner) -> String {
        let p = "\(o)/\(name)"
        fm.createFile(atPath: p, contents: Data("x".utf8))
        try? fm.setAttributes([.modificationDate: Date().addingTimeInterval(-tage * 86_400)], ofItemAtPath: p)
        return p
    }
    // Neuer Pfad wird genutzt: Bild einfügen legt die Datei unter /tmp/theorchestrator/bilder ab, nicht im Claude-Ordner.
    pruef(EingabeZustand.bilderOrdner == "/tmp/theorchestrator/bilder", "Ablageort \(EingabeZustand.bilderOrdner)")
    pruef(!EingabeZustand.bilderOrdner.contains(".claude"), "nicht im Claude-Ordner")
    let ez = EingabeZustand()
    let vorher = Set((try? fm.contentsOfDirectory(atPath: Bilderablage.ordner)) ?? [])
    let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: 4, pixelsHigh: 4, bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
                               colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
    ez.bildAblegen(rep.representation(using: .tiff, properties: [:])!)
    let neu = Set((try? fm.contentsOfDirectory(atPath: Bilderablage.ordner)) ?? []).subtracting(vorher)
    pruef(neu.count == 1 && neu.first!.hasSuffix(".png"), "eingefügtes Bild liegt im neuen Ordner (\(neu))")
    for n in neu { try? fm.removeItem(atPath: "\(Bilderablage.ordner)/\(n)") }
    // Löschung: 8 Tage alt weg, 6 Tage und neu bleiben, andere Ordner bleiben unberührt.
    let alt8 = datei("alt8.png", alter: 8), alt30 = datei("alt30.png", alter: 30)
    let jung6 = datei("jung6.png", alter: 6), neu0 = datei("neu0.png", alter: 0)
    let fremd = datei("fremd.png", alter: 30, in: wurzel)
    pruef(Bilderablage.aufraeumen(in: ordner) == 2, "genau 2 Dateien über 7 Tage gelöscht")
    pruef(!fm.fileExists(atPath: alt8) && !fm.fileExists(atPath: alt30), "alte Bilder weg")
    pruef(fm.fileExists(atPath: jung6) && fm.fileExists(atPath: neu0), "Bilder unter 7 Tagen bleiben")
    pruef(Bilderablage.aufraeumen(in: wurzel) == 0 && fm.fileExists(atPath: fremd), "Ordner ohne „theorchestrator/bilder“ wird nie angefasst")
    // Migration: PNG-Dateien wandern mit Änderungsdatum, der leere alte Ordner verschwindet, andere Dateien bleiben liegen.
    let alt = wurzel + "/altclaude/bilder"
    try? fm.createDirectory(atPath: alt, withIntermediateDirectories: true)
    let m1 = datei("m1.png", alter: 3, in: alt)
    let neuZiel = wurzel + "/migriert/theorchestrator/bilder"
    pruef(Bilderablage.migrieren(von: alt, nach: neuZiel) == 1, "1 Bild verschoben")
    pruef(fm.fileExists(atPath: neuZiel + "/m1.png") && !fm.fileExists(atPath: m1) && !fm.fileExists(atPath: alt), "Bild im neuen Ordner, alter Ordner entfernt")
    let datum = (try? fm.attributesOfItem(atPath: neuZiel + "/m1.png")[.modificationDate]) as? Date
    pruef(datum.map { abs($0.timeIntervalSinceNow + 3 * 86_400) < 120 } ?? false, "Änderungsdatum bleibt erhalten")
    try? fm.removeItem(atPath: wurzel)
    print("Selbsttest Bilderablage \(geprueft)/\(geprueft) grün")
}

// MARK: - Einstellungsmenü: JSON mit Reihenfolge und Schreiben nur der Abweichungen (Wegwerf-Dateien)

do {
    var geprueft = 0
    func pruef(_ ok: Bool, _ was: String) { precondition(ok, "Einstellungen: " + was); geprueft += 1 }
    let roh = "{\n  \"model\": \"opus\",\n  \"env\": {\n    \"A\": \"1\"\n  },\n  \"permissions\": {\n    \"allow\": [\n      \"Bash(ls:*)\"\n    ],\n    \"defaultMode\": \"default\"\n  },\n  \"text\": \"Grüße \\\"zitiert\\\" \\n neu \\ud83d\\ude00\",\n  \"zahl\": 1.50\n}"
    var w = JWert.lesen(roh)!
    pruef(w.holen(["permissions", "defaultMode"]) == .text("default"), "Pfad lesen")
    pruef(w.holen(["text"]) == .text("Grüße \"zitiert\" \n neu 😀"), "Escapes und Ersatzpaar")
    pruef(JWert.lesen(w.schreiben()) == w, "Rundlauf")
    pruef(w.schreiben().hasPrefix("{\n  \"model\": \"opus\",\n  \"env\""), "Reihenfolge bleibt")
    pruef(w.schreiben().contains("\"zahl\": 1.50"), "Zahl im Wortlaut")
    w.setzen(["effortLevel"], .text("high"))
    pruef(w.schreiben().hasSuffix("\"effortLevel\": \"high\"\n}"), "neuer Schlüssel am Ende")
    w.setzen(["sandbox", "enabled"], .bool(true))
    pruef(w.holen(["sandbox", "enabled"]) == .bool(true), "Elternobjekt angelegt")
    w.setzen(["sandbox", "enabled"], nil)
    pruef(w.holen(["sandbox"]) == nil, "leeres Elternobjekt entfernt")
    w.setzen(["permissions", "defaultMode"], nil)
    pruef(w.holen(["permissions", "allow"]) != nil && w.holen(["permissions", "defaultMode"]) == nil, "Geschwister bleiben")
    pruef(JWert.lesen("{\"a\": }") == nil && JWert.lesen("[1,]") == nil && JWert.lesen("{} x") == nil, "kaputtes JSON erkannt")
    pruef(JWert.gleich(.zahl("1"), .zahl("1.0")), "Zahlen nach Wert gleich")

    let ordner = NSTemporaryDirectory() + "orchestrator-einstellungen-\(getpid())"
    try? FileManager.default.createDirectory(atPath: ordner, withIntermediateDirectories: true)
    let datei = ordner + "/settings.json"
    try? "{\n  \"model\": \"opus\"\n}\n".write(toFile: datei, atomically: true, encoding: .utf8)
    try? FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: datei)
    MainActor.assumeIsolated {
        let z = Einstellungen(datei: datei, globalDatei: ordner + "/fehlt.json")
        z.laden()
        let kat = Einstellungen.katalog
        pruef(kat.count == 270 && Einstellungen.gruppen.count == 19, "Katalog eingebettet: \(kat.count)")
        guard let an = kat.first(where: { $0.typ == "bool" && $0.schreibbar && $0.standard == .bool(true) && !$0.schluessel.contains(".") }),
              let zahl = kat.first(where: { $0.typ == "zahl" && $0.schreibbar }) else { preconditionFailure("Testeinträge fehlen") }
        z.setzen(an, .bool(false))
        let s1 = (try? String(contentsOfFile: datei, encoding: .utf8)) ?? ""
        pruef(s1 == "{\n  \"model\": \"opus\",\n  \"\(an.schluessel)\": false\n}\n", "Abweichung geschrieben: \(s1)")
        z.setzen(an, .bool(true))
        let s2 = (try? String(contentsOfFile: datei, encoding: .utf8)) ?? ""
        pruef(s2 == "{\n  \"model\": \"opus\"\n}\n", "Standardwert entfernt den Schlüssel: \(s2)")
        let rechte = (try? FileManager.default.attributesOfItem(atPath: datei))?[.posixPermissions] as? Int
        pruef(rechte == 0o600, "Dateirechte bleiben")
        z.eingabe(zahl, "zwölf")
        pruef(z.fehler[zahl.id] == "Keine Zahl" && z.wert(zahl) == nil, "Zahl geprüft")
        z.eingabe(zahl, "12")
        pruef(z.wert(zahl) == .zahl("12") && z.fehler[zahl.id] == nil, "Zahl gespeichert")
        z.eingabe(zahl, "")
        pruef(z.wert(zahl) == nil, "leeres Feld = Standard")
        let perm = kat.first { $0.schluessel == "permissions.allow" }!
        z.eingabe(perm, "[\"Bash(git status)\"]")
        pruef(z.wert(perm) == .liste([.text("Bash(git status)")]), "Liste als JSON")
        z.eingabe(perm, "{\"x\": 1}")
        pruef(z.fehler[perm.id] == "Erwartet eine Liste", "Listenart geprüft")
        pruef(z.gesetzteEintraege().map(\.schluessel).sorted() == ["model", "permissions.allow"], "Gruppe Gesetzt: \(z.gesetzteEintraege().map(\.schluessel))")
        try? "{ kaputt".write(toFile: datei, atomically: true, encoding: .utf8)
        z.setzen(an, .bool(false))
        pruef(z.lesefehler != nil && (try? String(contentsOfFile: datei, encoding: .utf8)) == "{ kaputt", "kaputte Datei bleibt unberührt")

        // Bild fürs README: erfundene Datei, Gruppe Modell und Denken.
        try? "{\n  \"model\": \"opus\",\n  \"effortLevel\": \"high\",\n  \"alwaysThinkingEnabled\": true,\n  \"permissions\": {\n    \"allow\": [\n      \"Bash(npm run test:*)\"\n    ]\n  }\n}\n".write(toFile: datei, atomically: true, encoding: .utf8)
        let b = Einstellungen(datei: datei, globalDatei: ordner + "/fehlt.json")
        b.laden()
        b.gruppe = "Modell und Denken"
        b.pfadAnzeige = "~/.claude/settings.json"
        png(EinstellungenAnsicht(b).background(Farbe.flaeche), 1200, 820, "einstellungen")
    }
    try? FileManager.default.removeItem(atPath: ordner)
    print("Selbsttest Einstellungen \(geprueft)/\(geprueft) grün")
}
MainActor.assumeIsolated { chatSelbsttest(ziel) }
MainActor.assumeIsolated { reiterChatSelbsttest() }   // Reiter in der Chat-Session: Fläche, Wechsel ins Terminal (ReiterChatSelbsttest.swift)
MainActor.assumeIsolated { markierSelbsttest(ziel) }
MainActor.assumeIsolated { sekundenSelbsttest() }   // Zeitblöcke mit Sekunden (SekundenSelbsttest.swift)
MainActor.assumeIsolated { updateSelbsttest() }     // Nach Updates suchen: Texte, Ablauf ohne Netz, Zeilenzahl (UpdateSelbsttest.swift)
MainActor.assumeIsolated { designSelbsttest() }     // Hell/Dunkel: Variante je Erscheinung, Live-Wechsel (DesignSelbsttest.swift)
MainActor.assumeIsolated { pfeilSelbsttest() }      // Pfeiltasten wie Wischen und Scrollen, Kartenraster, Eingabefeld, Wischen über Listen (PfeilSelbsttest.swift)
pfeilLinksSelbsttest()   // Pfeil links in der Session: nur bei Dialog, Agents-Ansicht oder Text links von der Schreibstelle an Claude (PfeilLinksSelbsttest.swift)
MainActor.assumeIsolated { vertrauenSelbsttest(ziel) }   // Vertrauensfrage für neue Ordner (VertrauenSelbsttest.swift)
