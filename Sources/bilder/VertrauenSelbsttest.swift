import AppKit
import SwiftUI
import Kern

// Selbsttest Vertrauensfrage (Kern/Vertrauen.swift), nur erfundene Ordner und eine eigene Konfigurationsdatei, kein claude:
// wo das Vertrauen gilt (Ordner, Unterordner, eigenes Repo, Worktree), welche Taste folgt, Ablauf der Karte. Dazu ein Bild.
@MainActor
func vertrauenSelbsttest(_ ziel: String) {
    var geprueft = 0
    var fehler = 0
    func ok(_ b: Bool, _ was: String) {
        geprueft += 1
        if !b { fehler += 1; print("FEHLER Vertrauen: \(was)") }
    }
    let fm = FileManager.default
    let roh = NSTemporaryDirectory() + "vertrauen-\(UUID().uuidString)"
    try? fm.createDirectory(atPath: roh, withIntermediateDirectories: true)
    defer { try? fm.removeItem(atPath: roh) }
    let b = realpath(roh, nil).map { z in defer { free(z) }; return String(cString: z) } ?? roh
    for o in ["ja/kind", "ja/repo/.git", "ja/repo/tief", "nein", "haupt/.git/worktrees/w", "haupt/tief", "wt"] {
        try? fm.createDirectory(atPath: "\(b)/\(o)", withIntermediateDirectories: true)
    }
    try? "gitdir: \(b)/haupt/.git/worktrees/w\n".write(toFile: "\(b)/wt/.git", atomically: true, encoding: .utf8)
    let datei = "\(b)/claude.json"
    let projekte: [String: Any] = ["\(b)/ja": ["hasTrustDialogAccepted": true], "\(b)/ja/kind": ["hasTrustDialogAccepted": false],
                                   "\(b)/nein": ["hasTrustDialogAccepted": false], "\(b)/haupt": ["hasTrustDialogAccepted": true]]
    try? JSONSerialization.data(withJSONObject: ["projects": projekte]).write(to: URL(fileURLWithPath: datei))
    func gilt(_ o: String) -> Bool { Vertrauen.gilt("\(b)/\(o)", datei: datei) }
    ok(gilt("ja"), "eingetragener Ordner")
    ok(gilt("ja/kind"), "Unterordner erbt, auch mit eigenem Eintrag false")
    ok(!gilt("ja/repo"), "eigenes Repo erbt nichts")
    ok(!gilt("ja/repo/tief"), "Ordner im eigenen Repo erbt nichts von außerhalb")
    ok(!gilt("nein"), "abgelehnt")
    ok(gilt("haupt/tief"), "Ordner im vertrauten Repo")
    ok(gilt("wt"), "Worktree gehört zum Haupt-Repo")
    ok(!Vertrauen.gilt("\(b)/ja", datei: "\(b)/fehlt.json"), "ohne Datei kein Vertrauen")

    // Bildschirm von Claude Code 2.1.358
    let rand = String(repeating: "─", count: 80)
    func schirm(_ ja: Bool) -> [String] {
        ["", rand, " Trust this folder?", "", " /Users/demo/projekt", "", " Files here can run code without asking. Learn more: https://code.claude.com/docs/en/permissions", "",
         ja ? "   No, exit" : " ❯ No, exit", ja ? " ❯ Yes, I trust this folder" : "   Yes, I trust this folder", "", " enter to confirm · esc to cancel"]
    }
    ok(Vertrauen.schritt(schirm(false), eingabeZeile: false) == .taste("\u{1b}[B"), "Nein markiert: erst Pfeil runter, kein Enter")
    ok(Vertrauen.schritt(schirm(true), eingabeZeile: false) == .taste("\r"), "Ja markiert: Enter")
    ok(Vertrauen.schritt(["", ""], eingabeZeile: false) == .warten, "leerer Schirm: warten")
    ok(Vertrauen.schritt(["", ""], eingabeZeile: true) == .fertig, "Eingabezeile ohne Frage: fertig")
    ok(Vertrauen.schritt([rand, " Do you want to proceed?", " ❯ 1. Yes", "   2. No"], eingabeZeile: false) == .warten, "anderer Dialog: keine Taste")

    // Karte
    let z = VertrauensFrage()
    var ruf: [String] = []
    var melden: ((Bool) -> Void)?
    z.anzeigen = { ruf.append($0 ? "auf" : "zu") }
    z.eintragen = { _, f in melden = f }
    ok(z.fragen("/a", abbruch: { ruf.append("abbruch") }, weiter: { ruf.append("weiter") }) && z.offen, "Frage steht")
    ok(!z.fragen("/b", abbruch: nil, weiter: {}) && z.ordner == "/a", "zweite Frage abgewiesen")
    z.ja(); z.nein()
    ok(z.offen && z.laeuft, "während des Eintragens kein Nein")
    melden?(false)
    ok(z.offen && z.fehler && !z.laeuft && ruf == ["auf"], "gescheitert: Karte bleibt")
    z.ja(); melden?(true)
    ok(!z.offen && ruf == ["auf", "zu", "weiter"], "eingetragen: weiter")
    z.fragen("/c", abbruch: { ruf.append("abbruch") }, weiter: { ruf.append("weiter") })
    z.nein()
    ok(!z.offen && Array(ruf.suffix(3)) == ["auf", "zu", "abbruch"], "Nein: abbruch, kein Start")

    z.fragen("/Users/demo/Projekte/website-relaunch", abbruch: nil, weiter: {})
    let v = NSHostingView(rootView: VertrauensKarte(z).background(Farbe.inhalt))
    v.frame = NSRect(x: 0, y: 0, width: 640, height: 320)
    v.layoutSubtreeIfNeeded()
    if let rep = v.bitmapImageRepForCachingDisplay(in: v.bounds) {
        v.cacheDisplay(in: v.bounds, to: rep)
        try? rep.representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: "\(ziel)/vertrauen.png"))
    }
    print(fehler == 0 ? "Selbsttest Vertrauen \(geprueft)/\(geprueft) grün" : "Selbsttest Vertrauen: \(fehler) von \(geprueft) FEHLER")
}
