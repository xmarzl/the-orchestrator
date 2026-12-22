import Foundation
import Kern

// Pfeil links in der Session (Pfeiltasten.linksAnClaude): Claude Code öffnet damit in leerer Eingabe seine Agents-Ansicht.
// Die Taste geht nur an Claude, wenn sicher ein Dialog, die offene Agents-Ansicht oder Text links von der Schreibstelle erkannt ist.
// Alle Bildschirmzeilen erfunden: leere Zeile, Platzhalter, Vorschlag, Claude arbeitet, Fußzeile „← 2 agents“, Modellwahl,
// Bash-Freigabe, Neuzeichnen, Agents-Ansicht, getippter Text.
func pfeilLinksSelbsttest() {
    var geprueft = 0
    func pruef(_ ok: Bool, _ was: String) {
        if !ok { fputs("Pfeil links: \(was)\n", stderr) }   // im Release-Build zeigt precondition keinen Text
        precondition(ok, "Pfeil links: " + was)
        geprueft += 1
    }
    typealias P = Pfeiltasten
    let rand = String(repeating: "─", count: 72)
    let ausgabe = ["⏺ Die Tests laufen wieder grün. Drei Dateien geändert.", "", "  ⎿  Tipp: /help zeigt alle Befehle", ""]
    let fuss = ["  ⏵⏵ accept edits on (shift+tab to cycle)"]
    // Claudes Bildschirm mit Eingabebereich. Gibt die Zeilen und den Index der Zeile mit „❯“ zurück.
    func bildschirm(_ eingabe: [String], ueber: [String] = ausgabe, unter: [String] = fuss) -> ([String], Int) {
        (ueber + [rand] + eingabe + [rand] + unter, ueber.count + 1)
    }
    func weg(_ z: [String], invers: [Int: Int] = [:], cursor: (zeile: Int, spalte: Int)? = nil) -> P.LinksGrund? {
        P.linksAnClaude(P.Bild(zeilen: z, invers: invers, cursor: cursor))
    }

    // MARK: Leere Eingabe: nie an Claude
    let (leer, l) = bildschirm(["❯ "])
    pruef(weg(leer, invers: [l: 2]) == nil, "leere Zeile, Schreibstelle invertiert")
    pruef(weg(leer) == nil, "leere Zeile ohne erkennbare Schreibstelle")
    pruef(weg(leer, cursor: (l, 2)) == nil, "leere Zeile, sichtbarer Terminal-Cursor am Anfang")
    pruef(weg(leer, invers: [l: 50]) == nil, "leere Zeile, invertierte Zelle weit rechts ohne Text davor")
    let (nbsp, n) = bildschirm(["❯\u{00A0}"])
    pruef(weg(nbsp, invers: [n: 2]) == nil, "leere Zeile mit geschütztem Leerzeichen")
    let (platz, pl) = bildschirm(["❯ Try \"fix lint errors\""])
    pruef(weg(platz, invers: [pl: 2]) == nil, "Platzhaltertext, Schreibstelle davor")
    pruef(weg(platz) == nil, "Platzhaltertext ohne erkennbare Schreibstelle")
    let (vorschlag, v) = bildschirm(["❯ commit the changes and push"])
    pruef(weg(vorschlag, invers: [v: 2]) == nil, "Vorschlag für den nächsten Prompt")
    pruef(weg(vorschlag, cursor: (v, 2)) == nil, "Vorschlag, sichtbarer Terminal-Cursor am Anfang")
    let (lang, lg) = bildschirm(["❯ a very long suggestion that wraps onto the next line because the terminal is", "  narrow"])
    pruef(weg(lang, invers: [lg: 2]) == nil, "umgebrochener Vorschlag über zwei Zeilen")

    // MARK: Claude arbeitet, Fußzeilen
    let (arbeit, a) = bildschirm(["❯ "], ueber: ausgabe + ["✶ Pollinating… (1m 54s · ↓ 824 tokens)", ""], unter: ["  esc to interrupt"])
    pruef(weg(arbeit, invers: [a: 2]) == nil, "Claude arbeitet mit Spinner")
    let (warteschlange, w) = bildschirm(["❯ "], ueber: ausgabe + ["✻ Crunching… (12s · esc to interrupt)", "", "  ⎿  noch eine Nachricht in der Warteschlange", ""])
    pruef(weg(warteschlange, invers: [w: 2]) == nil, "Claude arbeitet, Nachricht wartet")
    let (agentsFuss, af) = bildschirm(["❯ "], unter: ["  ⏵⏵ accept edits on · ← 2 agents"])
    pruef(weg(agentsFuss, invers: [af: 2]) == nil, "Fußzeile „← 2 agents“")
    let (hinweisFuss, hf) = bildschirm(["❯ "], unter: ["  ← 2 agents · → to accept · tab to switch"])
    pruef(weg(hinweisFuss, invers: [hf: 2]) == nil, "Fußzeile mit ← und → bei Claudes Eingabebereich")
    let (bash, b) = bildschirm(["! "], unter: ["  ! for bash mode"])
    pruef(weg(bash, invers: [b: 2]) == nil, "Bash-Modus mit leerer Zeile")

    // MARK: Neuzeichnen, unlesbar
    pruef(weg(ausgabe) == nil, "Neuzeichnen ohne Eingabezeile")
    pruef(weg(ausgabe + [rand, ""]) == nil, "Neuzeichnen, nur die obere Randlinie")
    pruef(weg(["Plan:", "1. Tests schreiben", "2. Code ändern", "3. Prüfen", rand]) == nil, "Neuzeichnen, nummerierte Liste in der Ausgabe")
    pruef(weg(["Plan:", rand, "Schritte", "1. Tests schreiben", "2. Code ändern", ""]) == nil, "Neuzeichnen, nummerierte Liste unter einer Linie ohne ❯")
    pruef(weg([]) == nil && weg(["❯ "]) == nil, "leerer oder zu kleiner Puffer")

    // MARK: Dialoge: an Claude
    let modell = [rand,
                  " Select model",
                  " Switch between models. Applies to this session and future sessions.",
                  "",
                  "   1. Default (recommended)   Balanced for everyday work",
                  " ❯ 2. Opus                     Most capable for complex work ✔",
                  "   3. Sonnet                   Fast for everyday tasks",
                  "   4. Haiku                    Fastest for quick answers",
                  "",
                  " ◐ Medium effort (default) ← → to adjust",
                  "",
                  " Enter to confirm · Esc to exit"]
    pruef(weg(ausgabe + modell) == .dialog, "Modellwahl mit Effort-Regler")
    let regler = [rand, " Effort", "", " ◑ High effort ← → to adjust", "", " Enter to confirm · Esc to exit"]
    pruef(weg(ausgabe + regler) == .dialog, "Effort-Regler ohne Optionen")
    let freigabe = [rand,
                    " Bash command",
                    "",
                    "   rm -rf build/",
                    "   Remove the build folder",
                    "",
                    " Do you want to proceed?",
                    " ❯ 1. Yes",
                    "   2. Yes, and don't ask again for rm commands in /Users/demo/projekt",
                    "   3. No, and tell Claude what to do differently (esc)",
                    "",
                    " Esc to cancel · Tab to amend"]
    pruef(weg(ausgabe + freigabe) == .dialog, "Bash-Freigabe")
    let vertrauen = [rand, " Do you trust the files in this folder?", "", " /Users/demo/projekt", "",
                     " ❯ 1. Yes, proceed", "   2. No, exit", "", " Enter to confirm · Esc to exit"]
    pruef(weg(vertrauen) == .dialog, "Vertrauensfrage beim Start")
    let reiter = [rand, "  Status   Config   Usage   (← → to switch tabs)", "", "  Version: 9.9.9", "  Model: Default", "", "  Esc to exit"]
    pruef(weg(ausgabe + reiter) == .dialog, "Reiter im Dialog")

    // MARK: Agents-Ansicht offen: an Claude wie bisher
    let agents = ["  Needs input", "    ● demo - Login-Seite", "  Working", "    ◐ demo - Tests", ""]
    let (offen, _) = bildschirm(["❯ describe a task for a new session"], ueber: agents, unter: ["  enter to return · space to reply · esc to exit"])
    pruef(weg(offen) == .agentsAnsicht, "Agents-Ansicht mit Platzhalter und Fußzeile")
    let (offenGetippt, _) = bildschirm(["❯ neue Aufgabe"], ueber: agents, unter: ["  enter to return · space to reply"])
    pruef(weg(offenGetippt) == .agentsAnsicht, "Agents-Ansicht, Fußzeile unter dem Eingabebereich")
    let (zitat, zi) = bildschirm(["❯ "], ueber: ausgabe + ["  if z.contains(\"describe a task for a new session\") {"])
    pruef(weg(zitat, invers: [zi: 2]) == nil, "Text der Agents-Ansicht nur in Claudes Ausgabe über dem Eingabebereich")

    // MARK: Text in Claudes Zeile (Reiter Terminal): an Claude, Cursor wandert
    let (text, t) = bildschirm(["❯ hallo welt"])
    pruef(weg(text, invers: [t: 12]) == .textLinks, "getippter Text, Schreibstelle am Ende")
    pruef(weg(text, invers: [t: 8]) == .textLinks, "getippter Text, Schreibstelle in der Mitte")
    pruef(weg(text, invers: [t: 2]) == nil, "getippter Text, Schreibstelle am Anfang: nicht an Claude")
    pruef(weg(text) == nil, "getippter Text ohne erkennbare Schreibstelle: nicht an Claude")
    pruef(weg(text, cursor: (t, 7)) == .textLinks, "getippter Text, sichtbarer Terminal-Cursor in der Mitte")
    pruef(weg(text, invers: [t: 2], cursor: (t, 7)) == nil, "invertierte Schreibstelle gilt vor dem Terminal-Cursor")
    pruef(weg(text, cursor: (t + 3, 7)) == nil, "Terminal-Cursor außerhalb des Eingabebereichs zählt nicht")
    let (zwei, zw) = bildschirm(["❯ erste Zeile", "  zweite Zeile"])
    pruef(weg(zwei, invers: [zw + 1: 2]) == .textLinks, "zweizeiliger Text, Schreibstelle in der zweiten Zeile")
    let (mitDialogText, md) = bildschirm(["❯ 1. Punkt notieren"])
    pruef(TerminalStatus.eingabeRahmen(mitDialogText) == nil && weg(mitDialogText, invers: [md: 12]) == nil,
          "Zeile mit „❯ 1.“ ist kein Eingabebereich und ohne Dialog-Rand nicht an Claude")

    print("Selbsttest Pfeil links \(geprueft)/\(geprueft) grün")
}
