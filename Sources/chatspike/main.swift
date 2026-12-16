import AppKit
import Foundation
import Kern
import SwiftUI

// Test-Werkzeug für das Chat-Protokoll.
// Ohne Argument: SwiftUI-Fenster mit ChatSitzungAnsicht im aktuellen Ordner.
// Wiedergabe: chatspike --replay <mitschnitt.ndjson>   (ohne Claude, druckt die Ereignisse)
//             chatspike --replay-modell <mitschnitt.ndjson>   (ohne Claude, spielt ins ChatModell, druckt Fragen und den Baum)
// Verlauf:    chatspike --verlauf <session-id> [--cwd <ordner>]   (liest die Session-jsonl wie beim Resume, druckt den Baum)
// Headless:   chatspike --headless <prompt> [--headless <prompt> …] [--answer allow|deny|always]
//             [--image <pfad>] [--interrupt-after <sek>] [--interrupt-on-question] [--mitschnitt <pfad>]
//             [--session-id <uuid>] [--resume <id>] [--cwd <ordner>] [--model <m>] [--setting-sources <s>]
//             [--mcp-config <json|pfad>] [--strict-mcp-config]
// Mehrere --headless gehen nacheinander im selben Prozess raus, je nach dem vorigen result.
// --image hängt das Bild an den ersten Prompt. --interrupt-after unterbricht einmal, <sek> nach dem Start.
// --interrupt-on-question: Frage nicht beantworten, sondern unterbrechen; Ende meldet offene Fragen.
// Druckt je Ereignis eine Zeile, beantwortet Berechtigungsfragen automatisch, Exit 0 bei result ohne Fehler.

var argumente = Array(CommandLine.arguments.dropFirst())
func wert(_ name: String) -> String? {
    guard let i = argumente.firstIndex(of: name), i + 1 < argumente.count else { return nil }
    return argumente[i + 1]
}
func werte(_ name: String) -> [String] {
    argumente.indices.filter { argumente[$0] == name && $0 + 1 < argumente.count }.map { argumente[$0 + 1] }
}
let ordner = wert("--cwd") ?? FileManager.default.currentDirectoryPath
let resume = wert("--resume")
var zusatz: [String] = []
for n in ["--model", "--setting-sources", "--session-id", "--mcp-config"] {
    if let w = wert(n) { zusatz += [n, w] }
}
if argumente.contains("--strict-mcp-config") { zusatz.append("--strict-mcp-config") }

func einzeilig(_ s: String) -> String { s.replacingOccurrences(of: "\n", with: "\\n") }
func mitParent(_ p: String?) -> String { p.map { " parent=\($0)" } ?? "" }

// Eine Zeile je Ereignis. Fragen ohne Antwort-Teil, den hängt der Headless-Modus an.
func zeile(_ e: ChatEreignis) -> String? {
    switch e {
    case .start(let sid, let modell, let modus, let befehle):
        return "start session_id=\(sid) modell=\(modell) modus=\(modus) befehle=\(befehle.count)"
    case .text(let t, let p): return "text\(mitParent(p)) \(einzeilig(t))"
    case .toolAufruf(let id, let name, let input, let p): return "tool \(name) id=\(id)\(mitParent(p)) input=\(input)"
    case .toolErgebnis(let id, let text, let fehler, let p):
        return "tool_result id=\(id)\(mitParent(p)) fehler=\(fehler) \(einzeilig(text))"
    case .frage(let f):
        return "frage id=\(f.id) tool=\(f.tool) name=\(f.anzeigeName)" + (f.server.map { " server=\($0)" } ?? "")
            + " tool_use_id=\(f.toolUseId) vorschlaege=\(f.vorschlaege.count) input=\(f.inputText)"
    case .frageZurueck(let id): return "frage_zurueck id=\(id)"
    case .abgelehnt(let tool, let grund): return "abgelehnt tool=\(tool) grund=\(einzeilig(grund))"
    case .kontext(let pr): return "kontext \(pr)%"
    case .rateLimit(let f, let s):
        return "ratelimit 5h=\(f.map(String.init) ?? "?")% 7d=\(s.map(String.init) ?? "?")%"
    case .hook(let name, let event, let ausgabe, let code):
        return "hook \(event) name=\(name) exit=\(code.map(String.init) ?? "?") \(einzeilig(ausgabe))"
    case .aufgabe(let toolId, let typ, let status): return "aufgabe tool=\(toolId) typ=\(typ) status=\(status)"
    case .unterbrochen: return "unterbrochen"
    case .rewind(let id, let ok, let grund, _): return "rewind id=\(id) ok=\(ok) grund=\(grund)"
    case .ergebnis(let fehler, let text): return "result fehler=\(fehler) \(einzeilig(text))"
    case .stoerung: return nil
    case .ende(let code): return "ende exit=\(code)"
    }
}

func bild(_ pfad: String) -> ChatBild? {
    let typen = ["png": "image/png", "jpg": "image/jpeg", "jpeg": "image/jpeg", "gif": "image/gif", "webp": "image/webp"]
    guard let typ = typen[(pfad as NSString).pathExtension.lowercased()],
          let d = FileManager.default.contents(atPath: pfad) else { return nil }
    return ChatBild(medienTyp: typ, daten: d)
}

// Eintragsbaum des Modells, Kinder eingerückt.
@MainActor func baum(_ liste: [ChatModell.Eintrag], _ tiefe: Int = 0) {
    for e in liste {
        let ein = String(repeating: "  ", count: tiefe)
        switch e.art {
        case .nutzer: print(ein + "nutzer" + (e.wartet ? " wartet" : "") + " " + einzeilig(e.text))
        case .claude: print(ein + "claude " + einzeilig(e.text))
        case .tool:
            let b = e.befehl
            print(ein + "tool \(b?.werkzeug ?? "") kinder=\(e.kinder.count)" + (e.agentTyp.map { " typ=\($0)" } ?? "")
                  + (e.agentStatus.map { " status=\($0)" } ?? "") + " titel=\(einzeilig(b?.titel ?? ""))"
                  + " fehler=\(b?.fehler ?? false) ergebnis=\(b?.ergebnis.map(einzeilig) ?? "-")")
        case .hinweis: print(ein + "hinweis " + einzeilig(e.text))
        case .hook: print(ein + "hook \(e.text) " + einzeilig(e.detail))
        }
        baum(e.kinder, tiefe + 1)
    }
}

@MainActor func kopfZeile(_ m: ChatModell) -> String {
    let k = m.kopf
    return "kopf kontext=\(k.kontext) 5h=\(k.fuenfStunden.map(String.init) ?? "?") 7d=\(k.sieben.map(String.init) ?? "?")"
        + " modell=\(k.modell) modus=\(k.modus) session_id=\(m.sessionId) eintraege=\(m.eintraege.count)"
}

if let pfad = wert("--replay-modell") { MainActor.assumeIsolated {
    let m = ChatModell(ordner: ordner, starten: false)
    m.ende = { code, erwartet in print("ende exit=\(code) erwartet=\(erwartet)") }
    do {
        for e in try ChatProtokoll.wiedergabe(pfad) {
            m.einspielen(e)
            if case .frage = e {
                if let d = m.dialog.dialog { print("frage optionen=\(d.optionen.count) titel=\(d.titel) " + d.optionen.map(\.text).joined(separator: "|")) }
                else { print("frage wartet") }
            }
        }
    } catch { print("wiedergabe fehlgeschlagen: \(error)"); exit(2) }
    baum(m.eintraege)
    print(kopfZeile(m))
    exit(0)
} } else if let id = wert("--verlauf") { MainActor.assumeIsolated {
    let m = ChatModell(ordner: ordner, resume: id, starten: false)
    baum(m.eintraege)
    print(kopfZeile(m))
    exit(m.eintraege.isEmpty ? 1 : 0)
} } else if let pfad = wert("--replay") {
    do {
        for e in try ChatProtokoll.wiedergabe(pfad) {
            if case .stoerung(let s) = e { FileHandle.standardError.write(Data(("stderr " + s + "\n").utf8)) }
            else if let z = zeile(e) { print(z) }
        }
    } catch { print("wiedergabe fehlgeschlagen: \(error)"); exit(2) }
    exit(0)
} else if !werte("--headless").isEmpty {
    var prompts = werte("--headless")
    let antwort = wert("--answer") ?? "allow"
    let unterbrechenStattAntwort = argumente.contains("--interrupt-on-question")
    var bilder: [ChatBild] = []
    if let b = wert("--image") {
        guard let x = bild(b) else { print("bild nicht lesbar: \(b)"); exit(2) }
        bilder = [x]
    }
    var offen: [String] = []   // request_ids unbeantworteter Fragen
    let p = ChatProtokoll(ordner: ordner, resume: resume, zusatz: zusatz, mitschnitt: wert("--mitschnitt"))
    var ok = false
    p.ereignis = { e in
        switch e {
        case .frage(let f):
            if unterbrechenStattAntwort {
                print(zeile(e)! + " antwort=interrupt")
                offen.append(f.id)
                p.unterbrechen()
            } else {
                print(zeile(e)! + " antwort=\(antwort)")
                switch antwort {
                case "deny": p.antworten(f, entscheidung: .nein("Nutzer lehnt ab"))
                case "always": p.antworten(f, entscheidung: .jaImmer)
                default: p.antworten(f, entscheidung: .ja)
                }
            }
        case .frageZurueck(let id):
            print(zeile(e)!)
            offen.removeAll { $0 == id }
        case .ergebnis(let fehler, _):
            print(zeile(e)!)
            print("offene_fragen=\(offen.count)")
            ok = !fehler
            if prompts.isEmpty { p.beenden() } else { p.senden(prompts.removeFirst()) }
        case .stoerung(let s): FileHandle.standardError.write(Data(("stderr " + s + "\n").utf8))
        case .ende:
            print(zeile(e)!)
            exit(ok ? 0 : 1)
        default:
            if let z = zeile(e) { print(z) }
        }
        fflush(stdout)
    }
    do { try p.starten() } catch { print("start fehlgeschlagen: \(error)"); exit(2) }
    p.senden(prompts.removeFirst(), bilder: bilder)
    if let s = wert("--interrupt-after").flatMap(Double.init) {
        DispatchQueue.main.asyncAfter(deadline: .now() + s) { print("interrupt gesendet"); fflush(stdout); p.unterbrechen() }
    }
    DispatchQueue.main.asyncAfter(deadline: .now() + 180) { print("timeout"); p.abbrechen(); exit(3) }
    dispatchMain()
} else { MainActor.assumeIsolated {
    // Fenster zu: Claude-Prozess beenden, dann App beenden.
    final class FensterDelegate: NSObject, NSWindowDelegate {
        let modell: ChatModell
        init(_ modell: ChatModell) { self.modell = modell }
        func windowWillClose(_ notification: Notification) {
            modell.schliessen(frist: 0.5)
            DispatchQueue.main.asyncAfter(deadline: .now() + 1) { NSApp.terminate(nil) }
        }
    }
    let app = NSApplication.shared
    app.setActivationPolicy(.regular)
    let modell = ChatModell(ordner: ordner, resume: resume, zusatz: zusatz)
    let fenster = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 720, height: 640),
                           styleMask: [.titled, .closable, .resizable, .miniaturizable], backing: .buffered, defer: false)
    fenster.title = "chatspike"
    fenster.isReleasedWhenClosed = false
    let delegate = FensterDelegate(modell)
    fenster.delegate = delegate
    fenster.contentView = NSHostingView(rootView: ChatSitzungAnsicht(modell))
    fenster.center()
    fenster.makeKeyAndOrderFront(nil)
    app.activate(ignoringOtherApps: true)
    app.run()
} }
