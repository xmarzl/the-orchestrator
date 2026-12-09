import AppKit
import SwiftUI
import Kern

// Zeichnet die Ansichten offscreen als PNG (kein Fenster, kein Fokus) und prüft den Parser.
// Alle Daten sind erfunden: keine echten Projekte, Sessions oder Pfade.
// Aufruf: bilder <zielordner>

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
precondition(b.map { $0.punkte.count } == [3, 1, 1, 2, 1, 1], "Punktzahl je Block: \(b.map { $0.punkte.count })")
precondition(b[0].punkte[0].d == ["Folge: kein neues Paket nötig"])
precondition(b[1].punkte[0].d.count == 2)
precondition(Zeit.dauer(sekunden: 26 * 3600 + 5 * 60) == "01:02:05")
precondition(Zeit.epoche("2026-12-11T09:59:59.627401+00:00") == 1796983199.627, "ISO")
precondition(Zeit.epoche(NSNumber(value: 12)) == 12)
var r = Rueckmeldung()
r.haken = ["weg": "an", b[3].punkte[0].k: "an"]
precondition(r.gestutzt(auf: b).haken.count == 1)
print("Selbsttest 8/8 grün")

let s = Sitzung(fenster: "bild", ordner: "/tmp", sessionID: "3f9c2a71-5b8e-4d2c-9a1f-7e6b0c4d2e18")
s.modus = "bypassPermissions"
s.modell = "Fable 5.2"
s.effort = "medium"
s.balken = [
    Balken(name: "Kontext", prozent: 21, text: "21 %"), Balken(name: "5h", prozent: 74, text: "74 % · 260 min"),
    Balken(name: "7 Tage", prozent: 43, text: "43 % · Fr. 11:00"), Balken(name: "Fable", prozent: 30, text: "30 % · Fr. 11:00"),
]
s.bloecke = b
s.aufgeklappt = ["4", "1", "2"]
s.rueck.haken = [b[0].punkte[0].k: "gesendet", b[3].punkte[0].k: "an"]
s.rueck.antworten = [b[3].punkte[0].k: "Ja, an. Die meisten melden sich vom eigenen Gerät an."]
s.start = 1796727412
s.ende = 1796735584
s.claudeSek = 1511
s.aktivSek = 4380

func png<V: View>(_ v: V, _ breite: CGFloat, _ hoehe: CGFloat, _ name: String) {
    let h = NSHostingView(rootView: v.frame(width: breite, height: hoehe))
    h.frame = NSRect(x: 0, y: 0, width: breite, height: hoehe)
    h.appearance = NSAppearance(named: .aqua)
    h.layoutSubtreeIfNeeded()
    guard let rep = h.bitmapImageRepForCachingDisplay(in: h.bounds) else { return }
    h.cacheDisplay(in: h.bounds, to: rep)
    let pfad = "\(ziel)/\(name).png"
    try? rep.representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: pfad))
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
    let zeilen: [(String, Color)] = [
        ("❯ Die Fehlermeldungen im Login sollen direkt unter dem Feld stehen.", Farbe.text),
        ("", Farbe.text),
        ("⏺ Ich passe das Formular an und nutze die vorhandene Validierung.", Farbe.text),
        ("", Farbe.text),
        ("⏺ Update(src/login/Formular.tsx)", Farbe.text),
        ("  ⎿  12 Zeilen geändert", Farbe.leise),
        ("", Farbe.text),
        ("⏺ Bash(npm test -- login)", Farbe.text),
        ("  ⎿  Tests: 18 bestanden, 18 gesamt", Farbe.hex(0x3DA35D)),
        ("", Farbe.text),
        ("⏺ Fertig: Die Fehlermeldung steht jetzt unter jedem Feld.", Farbe.text),
        ("  Offen ist die Frage zu „Angemeldet bleiben“ rechts im Panel.", Farbe.text),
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
        .background(Color.white)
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
png(HStack(alignment: .top, spacing: 12) {
    Auswahl.vorschau(Auswahl.modi, aktuell: "bypassPermissions").frame(width: 190)
    Auswahl.vorschau(Auswahl.modelle, aktuell: "fable").frame(width: 190)
    Auswahl.vorschau(Auswahl.efforts, aktuell: "medium").frame(width: 190)
}.padding(12), 630, 210, "dropdowns")
png(UebersichtAnsicht(pr), 1100, 420, "karten")
png(RechteSpalte(s, pr), 450, 900, "rechts")
let menue = pr.menue(fuer: pr.sessions[0], pfad: web)
png(Menue.vorschau(menue, offen: menue[2].id).padding(12), 500, 200, "menue")
pr.offen = web
png(UebersichtAnsicht(pr), 1100, 420, "projekt")

// MARK: - Logo: schwarze Wolke, aus der viele verschieden gekrümmte Pfeile in alle Richtungen laufen.

struct Zufall {
    var s: UInt64
    mutating func naechste() -> Double {
        s = s &* 6364136223846793005 &+ 1442695040888963407
        return Double((s >> 33) % 100000) / 100000
    }
    mutating func zwischen(_ a: Double, _ b: Double) -> Double { a + (b - a) * naechste() }
}

func logo(_ kante: Int, _ pfad: String) {
    let n = CGFloat(kante)
    guard let rep = NSBitmapImageRep(
        bitmapDataPlanes: nil, pixelsWide: kante, pixelsHigh: kante, bitsPerSample: 8, samplesPerPixel: 4,
        hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0),
        let g = NSGraphicsContext(bitmapImageRep: rep)?.cgContext else { return }
    g.scaleBy(x: n / 1024, y: n / 1024)

    // Weiße Kachel mit runden Ecken, wie ein macOS-Icon.
    g.addPath(CGPath(roundedRect: CGRect(x: 62, y: 62, width: 900, height: 900), cornerWidth: 200, cornerHeight: 200, transform: nil))
    g.setFillColor(CGColor(gray: 1, alpha: 1))
    g.fillPath()

    let mitte = CGPoint(x: 512, y: 512)
    var z = Zufall(s: 20261209)
    g.setStrokeColor(CGColor(gray: 0, alpha: 1))
    g.setFillColor(CGColor(gray: 0, alpha: 1))
    g.setLineCap(.round)
    g.setLineJoin(.round)

    // 18 Pfeile: jeder mit eigener Länge, eigener Krümmung und eigenem Schwung.
    let zahl = 18
    for i in 0..<zahl {
        let winkel = (Double(i) + z.zwischen(-0.3, 0.3)) / Double(zahl) * 2 * .pi
        let richtung = CGPoint(x: cos(winkel), y: sin(winkel))
        let quer = CGPoint(x: -richtung.y, y: richtung.x)
        let start = CGPoint(x: mitte.x + richtung.x * 150, y: mitte.y + richtung.y * 90)
        let laenge = z.zwischen(250, 335)
        let dreh = z.zwischen(-0.5, 0.5)
        let ende = CGPoint(
            x: mitte.x + cos(winkel + dreh) * (laenge + 60), y: mitte.y + sin(winkel + dreh) * (laenge + 20))
        let vorz: Double = z.naechste() < 0.5 ? -1 : 1
        let a1 = z.zwischen(70, 190) * vorz
        let a2 = z.zwischen(60, 200) * -vorz * (z.naechste() < 0.25 ? -1 : 1)
        let t1 = z.zwischen(0.25, 0.45), t2 = z.zwischen(0.6, 0.85)
        func punkt(_ t: Double, _ a: Double) -> CGPoint {
            CGPoint(
                x: start.x + (ende.x - start.x) * t + quer.x * a,
                y: start.y + (ende.y - start.y) * t + quer.y * a)
        }
        let c1 = punkt(t1, a1), c2 = punkt(t2, a2)
        g.setLineWidth(z.zwischen(9, 12))
        g.move(to: start)
        g.addCurve(to: ende, control1: c1, control2: c2)
        g.strokePath()

        let tang = atan2(ende.y - c2.y, ende.x - c2.x)
        let gross = z.zwischen(40, 52), breit = z.zwischen(0.42, 0.55)
        let spitze = CGPoint(x: ende.x + cos(tang) * gross * 0.45, y: ende.y + sin(tang) * gross * 0.45)
        g.move(to: spitze)
        g.addLine(to: CGPoint(x: spitze.x - cos(tang - breit) * gross, y: spitze.y - sin(tang - breit) * gross))
        g.addLine(to: CGPoint(x: spitze.x - cos(tang) * gross * 0.55, y: spitze.y - sin(tang) * gross * 0.55))
        g.addLine(to: CGPoint(x: spitze.x - cos(tang + breit) * gross, y: spitze.y - sin(tang + breit) * gross))
        g.closePath()
        g.fillPath()
    }

    // Wolke aus überlappenden Kreisen, liegt über den Pfeilanfängen.
    let kreise: [(CGFloat, CGFloat, CGFloat)] = [
        (400, 540, 92), (492, 578, 112), (598, 556, 98), (668, 500, 76), (352, 478, 74),
        (430, 452, 88), (540, 438, 98), (636, 452, 80), (512, 505, 120),
    ]
    for (x, y, r) in kreise { g.fillEllipse(in: CGRect(x: x - r, y: y - r, width: 2 * r, height: 2 * r)) }

    try? rep.representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: pfad))
    print(pfad)
}

logo(1024, "\(ziel)/logo.png")
