import AppKit
import Foundation
import Kern
import SwiftUI

// Spike-Executable.
// Ohne Argument: SwiftUI-Fenster mit ChatAnsicht im aktuellen Ordner.
// Headless: chatspike --headless <prompt> [--answer allow|deny] [--resume <id>] [--cwd <ordner>]
//           [--model <m>] [--setting-sources <s>] [--interrupt-on-question]
// --interrupt-on-question: Frage nicht beantworten, sondern unterbrechen; Ende meldet offene Fragen.
// Druckt je Ereignis eine Zeile, beantwortet Berechtigungsfragen automatisch, Exit 0 bei result ohne Fehler.

var argumente = Array(CommandLine.arguments.dropFirst())
func wert(_ name: String) -> String? {
    guard let i = argumente.firstIndex(of: name), i + 1 < argumente.count else { return nil }
    return argumente[i + 1]
}
let ordner = wert("--cwd") ?? FileManager.default.currentDirectoryPath
let resume = wert("--resume")
var zusatz: [String] = []
if let m = wert("--model") { zusatz += ["--model", m] }
if let s = wert("--setting-sources") { zusatz += ["--setting-sources", s] }

func einzeilig(_ s: String) -> String { s.replacingOccurrences(of: "\n", with: "\\n") }

if let prompt = wert("--headless") {
    let erlauben = (wert("--answer") ?? "allow") == "allow"
    let unterbrechenStattAntwort = argumente.contains("--interrupt-on-question")
    var offen: [String] = []   // request_ids unbeantworteter Fragen
    let p = ChatProtokoll(ordner: ordner, resume: resume, zusatz: zusatz)
    var ok = false
    p.ereignis = { e in
        switch e {
        case .start(let sid, let modell): print("start session_id=\(sid) modell=\(modell)")
        case .text(let t): print("text \(einzeilig(t))")
        case .toolAufruf(let id, let name, let input): print("tool \(name) id=\(id) input=\(input)")
        case .toolErgebnis(let id, let text, let fehler): print("tool_result id=\(id) fehler=\(fehler) \(einzeilig(text))")
        case .frage(let f):
            if unterbrechenStattAntwort {
                print("frage id=\(f.id) tool=\(f.tool) input=\(f.inputText) antwort=interrupt")
                offen.append(f.id)
                p.unterbrechen()
            } else {
                print("frage id=\(f.id) tool=\(f.tool) input=\(f.inputText) antwort=\(erlauben ? "allow" : "deny")")
                p.antworten(f, erlauben: erlauben)
            }
        case .frageZurueck(let id):
            print("frage_zurueck id=\(id)")
            offen.removeAll { $0 == id }
        case .abgelehnt(let tool, let grund): print("abgelehnt tool=\(tool) grund=\(einzeilig(grund))")
        case .kontext(let pr): print("kontext \(pr)%")
        case .unterbrochen: print("unterbrochen")
        case .ergebnis(let fehler, let text):
            print("result fehler=\(fehler) \(einzeilig(text))")
            print("offene_fragen=\(offen.count)")
            ok = !fehler
            p.beenden()
        case .stoerung(let s): FileHandle.standardError.write(Data(("stderr " + s + "\n").utf8))
        case .ende(let code):
            print("ende exit=\(code)")
            exit(ok ? 0 : 1)
        }
        fflush(stdout)
    }
    do { try p.starten() } catch { print("start fehlgeschlagen: \(error)"); exit(2) }
    p.senden(prompt)
    DispatchQueue.main.asyncAfter(deadline: .now() + 180) { print("timeout"); p.abbrechen(); exit(3) }
    dispatchMain()
} else {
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
    fenster.contentView = NSHostingView(rootView: ChatSpikeAnsicht(modell: modell))
    fenster.center()
    fenster.makeKeyAndOrderFront(nil)
    app.activate(ignoringOtherApps: true)
    app.run()
}
