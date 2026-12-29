import AppKit
import SwiftUI

// Claudes Vertrauensfrage je Ordner („Trust this folder?“).
// Der Chat (claude -p) überspringt sie, claude --bg bricht ohne Vertrauen ab („Workspace not trusted“).
// Deshalb fragt die App selbst: beim Hinzufügen eines Projekts und vor jedem Start in einem Ordner ohne Vertrauen.
// Die App liest ~/.claude.json nur. Eingetragen wird das Vertrauen von Claude selbst (Leitstand/VertrauensLauf.swift).
public enum Vertrauen {
    public static var datei: String { "\(NSHomeDirectory())/.claude.json" }

    // Gilt das Vertrauen für diesen Ordner? Wie Claude: der Ordner selbst oder ein Ordner darüber, höchstens bis zur Wurzel
    // des Git-Repos. Ein eigenes Repo in einem vertrauten Ordner erbt nichts, ein Worktree gehört zu seinem Haupt-Repo.
    public static func gilt(_ ordner: String, datei: String = Vertrauen.datei) -> Bool {
        guard let d = FileManager.default.contents(atPath: datei),
              let j = (try? JSONSerialization.jsonObject(with: d)) as? [String: Any],
              let projekte = j["projects"] as? [String: Any] else { return false }
        func ja(_ p: String) -> Bool { (projekte[p] as? [String: Any])?["hasTrustDialogAccepted"] as? Bool == true }
        // Claude führt den echten Pfad (/private/tmp statt /tmp).
        let echt = realpath(ordner, nil).map { z in defer { free(z) }; return String(cString: z) } ?? ordner
        var p = echt
        while true {
            if ja(p) { return true }
            let git = (p as NSString).appendingPathComponent(".git")
            var istOrdner: ObjCBool = false
            if FileManager.default.fileExists(atPath: git, isDirectory: &istOrdner) {
                return istOrdner.boolValue ? false : hauptRepo(git).map(ja) ?? false
            }
            let oben = (p as NSString).deletingLastPathComponent
            if oben == p || oben.isEmpty { return false }
            p = oben
        }
    }

    // .git als Datei (Worktree): „gitdir: <repo>/.git/worktrees/<name>“.
    static func hauptRepo(_ git: String) -> String? {
        guard let t = try? String(contentsOfFile: git, encoding: .utf8), let a = t.range(of: "gitdir: "),
              let b = t.range(of: "/.git/worktrees/") , a.upperBound <= b.lowerBound else { return nil }
        return String(t[a.upperBound..<b.lowerBound])
    }

    public enum Schritt: Equatable { case warten, taste(String), fertig }

    // Nächster Schritt auf Claudes Bildschirm. Enter geht nur, wenn „Yes, I trust …“ schon markiert ist: nie blind bestätigen.
    public static func schritt(_ zeilen: [String], eingabeZeile: Bool) -> Schritt {
        if let d = TerminalDialog.lesen(zeilen),
           let o = d.optionen.first(where: { let t = $0.text.lowercased(); return t.hasPrefix("yes") && t.contains("trust") }) {
            if let nr = o.nr { return .taste("\(nr)") }
            if o.index == d.markiert { return .taste("\r") }
            return .taste(o.index > d.markiert ? "\u{1b}[B" : "\u{1b}[A")
        }
        // Claudes Eingabezeile ohne Frage: der Ordner gilt schon als vertraut.
        return eingabeZeile ? .fertig : .warten
    }
}

// Zustand der Karte in einem Fenster.
@MainActor
public final class VertrauensFrage: ObservableObject {
    @Published public private(set) var ordner: String?
    @Published public private(set) var laeuft = false      // Claude trägt gerade ein
    @Published public private(set) var fehler = false      // Eintragen gescheitert: Karte bleibt offen
    @Published var hover: Int?
    public var anzeigen: ((Bool) -> Void)?
    // Trägt das Vertrauen ein, meldet Erfolg im Main-Thread.
    public var eintragen: ((String, @escaping (Bool) -> Void) -> Void)?
    private var weiter: (() -> Void)?
    private var abbruch: (() -> Void)?

    public init() {}

    public var offen: Bool { ordner != nil }

    // Es steht immer nur eine Frage. false = eine andere ist noch offen.
    @discardableResult
    public func fragen(_ o: String, abbruch: (() -> Void)?, weiter: @escaping () -> Void) -> Bool {
        guard ordner == nil else { return false }
        self.weiter = weiter
        self.abbruch = abbruch
        fehler = false
        laeuft = false
        ordner = o
        anzeigen?(true)
        return true
    }

    public func ja() {
        guard let o = ordner, !laeuft else { return }
        laeuft = true
        fehler = false
        eintragen?(o) { [weak self] ok in
            guard let self, self.laeuft else { return }
            self.laeuft = false
            if ok { self.schliessen(self.weiter) } else { self.fehler = true }
        }
    }

    public func nein() {
        guard offen, !laeuft else { return }
        schliessen(abbruch)
    }

    private func schliessen(_ danach: (() -> Void)?) {
        ordner = nil
        weiter = nil
        abbruch = nil
        anzeigen?(false)
        danach?()
    }
}

// Karte mitten im Fenster. Die Fläche dahinter ist gesperrt, ein Klick daneben tut nichts.
public struct VertrauensKarte: View {
    @ObservedObject var z: VertrauensFrage
    public init(_ z: VertrauensFrage) { self.z = z }

    public var body: some View {
        ZStack {
            Color.black.opacity(0.35).contentShape(Rectangle()).onTapGesture {}
            if let o = z.ordner {
                VStack(alignment: .leading, spacing: 12) {
                    Text("Diesem Ordner vertrauen?").font(Schrift.titel)
                    Text(o)
                        .font(.system(size: 12.5, design: .monospaced))
                        .fixedSize(horizontal: false, vertical: true)
                        .padding(.horizontal, 10).padding(.vertical, 8)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .flaeche(Farbe.einlage)
                    Text("Dateien in diesem Ordner können ohne Rückfrage Code ausführen.")
                        .font(Schrift.text).foregroundColor(Farbe.leise)
                        .fixedSize(horizontal: false, vertical: true)
                    if z.fehler {
                        Text("Claude hat das Vertrauen nicht eingetragen.").font(Schrift.text).foregroundColor(Farbe.warn)
                    }
                    HStack(spacing: 8) {
                        Spacer(minLength: 0)
                        if z.laeuft { ProgressView().controlSize(.small) }
                        knopf(0, "Nein", haupt: false) { z.nein() }
                        knopf(1, "Ja, vertrauen", haupt: true) { z.ja() }
                    }
                    .opacity(z.laeuft ? 0.6 : 1)
                    .padding(.top, 2)
                }
                .padding(18)
                .frame(width: 460)
                .warteKarte()
            }
        }
        .foregroundColor(Farbe.text)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    func knopf(_ nr: Int, _ text: String, haupt: Bool, _ tun: @escaping () -> Void) -> some View {
        Text(text)
            .font(Schrift.zeile)
            .foregroundColor(haupt ? Farbe.akzentText : Farbe.text)
            .padding(.horizontal, 14).padding(.vertical, 7)
            .flaeche(haupt ? Farbe.akzent : (z.hover == nr ? Farbe.hover : Farbe.karte), rand: haupt ? .clear : Farbe.linie)
            .contentShape(Rectangle())
            .onHover { drin in z.hover = drin ? nr : (z.hover == nr ? nil : z.hover) }
            .onTapGesture(perform: tun)
            .accessibilityAddTraits(.isButton)
    }
}
