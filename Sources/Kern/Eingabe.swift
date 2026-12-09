import SwiftUI
import AppKit

// Eigenes Eingabefeld von The Orchestrator (statt Claudes eigener Eingabezeile).
// Es liegt über Claudes Eingabezeile. Enter schickt den Text per Bracketed Paste + Enter an die Session.
// Claude Code verarbeitet ihn wie getippt: Slash-Befehle, @-Dateien, der JSON-Anhang des Mods.

public final class EingabeZustand: ObservableObject {
    @Published public var text = ""
    @Published public var bilder = 0
    @Published public var vorschlaege: [String] = []
    @Published public var wahl = 0

    public var befehle: [String] = []
    public var senden: ((String) -> Void)?
    public var taste: ((String) -> Void)?      // rohe Tastenfolge an das Terminal
    weak var feld: EingabeText?

    var verlauf: [String] = []
    var verlaufPos: Int? = nil
    var entwurf = ""

    static var verlaufPfad: String { "\(Sitzung.basis)/verlauf.json" }

    public init() {
        if let d = FileManager.default.contents(atPath: EingabeZustand.verlaufPfad),
           let v = try? JSONDecoder().decode([String].self, from: d) { verlauf = v }
    }

    public func fokus() {
        guard let f = feld, let w = f.window else { return }
        w.makeFirstResponder(f)
    }

    public var hatFokus: Bool { feld.map { $0.window?.firstResponder === $0 } ?? false }

    // Taste aus dem Terminal weiterreichen, sobald dort getippt wird.
    public func tasteWeiter(_ e: NSEvent) {
        fokus()
        feld?.keyDown(with: e)
    }

    public func einfuegen() {
        fokus()
        feld?.paste(nil)
    }

    public func abschicken() {
        let t = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !t.isEmpty || bilder > 0 else { return }
        if !t.isEmpty {
            verlauf.removeAll { $0 == t }
            verlauf.append(t)
            if verlauf.count > 300 { verlauf.removeFirst(verlauf.count - 300) }
            if let d = try? JSONEncoder().encode(verlauf) { try? d.write(to: URL(fileURLWithPath: EingabeZustand.verlaufPfad), options: .atomic) }
        }
        senden?(t)
        setzen("")
        bilder = 0
        verlaufPos = nil
    }

    public func setzen(_ neu: String) {
        text = neu
        if let f = feld, f.string != neu {
            f.string = neu
            f.setSelectedRange(NSRange(location: (neu as NSString).length, length: 0))
            f.invalidateIntrinsicContentSize()
        }
        vorschlaegeAktualisieren()
    }

    // Slash-Befehle vorschlagen, solange das erste Wort mit / beginnt und noch kein Leerzeichen folgt.
    func vorschlaegeAktualisieren() {
        let t = text
        guard t.hasPrefix("/"), !t.contains(" "), !t.contains("\n") else {
            if !vorschlaege.isEmpty { vorschlaege = [] }
            return
        }
        let such = t.dropFirst().lowercased()
        let treffer = befehle.filter { $0.lowercased().hasPrefix(such) } + befehle.filter { !$0.lowercased().hasPrefix(such) && $0.lowercased().contains(such) }
        if treffer != vorschlaege {
            vorschlaege = treffer
            wahl = 0
        }
    }

    func vorschlagNehmen(_ i: Int? = nil) {
        let n = i ?? wahl
        guard vorschlaege.indices.contains(n) else { return }
        setzen("/" + vorschlaege[n] + " ")
        vorschlaege = []
    }

    func verlaufZurueck() -> Bool {
        guard !verlauf.isEmpty else { return false }
        if verlaufPos == nil { entwurf = text }
        let pos = max(0, (verlaufPos ?? verlauf.count) - 1)
        verlaufPos = pos
        setzen(verlauf[pos])
        return true
    }

    func verlaufVor() -> Bool {
        guard let pos = verlaufPos else { return false }
        if pos + 1 >= verlauf.count {
            verlaufPos = nil
            setzen(entwurf)
        } else {
            verlaufPos = pos + 1
            setzen(verlauf[pos + 1])
        }
        return true
    }
}

public final class EingabeText: NSTextView {
    weak var z: EingabeZustand?
    static let maxHoehe: CGFloat = 230

    override public var intrinsicContentSize: NSSize { NSSize(width: NSView.noIntrinsicMetric, height: hoehe(fuer: bounds.width)) }

    func hoehe(fuer breite: CGFloat) -> CGFloat {
        let innen = breite - 2 * textContainerInset.width - 2 * (textContainer?.lineFragmentPadding ?? 0)
        guard innen > 20 else { return 34 }
        let f = font ?? .systemFont(ofSize: 14)
        let probe = string.isEmpty || string.hasSuffix("\n") ? string + " " : string
        let r = (probe as NSString).boundingRect(
            with: NSSize(width: innen, height: .greatestFiniteMagnitude),
            options: [.usesLineFragmentOrigin, .usesFontLeading], attributes: [.font: f])
        return max(34, ceil(r.height) + 2 * textContainerInset.height + 2)
    }

    var aufErsterZeile: Bool {
        let s = string as NSString
        return s.range(of: "\n", options: [], range: NSRange(location: 0, length: min(selectedRange().location, s.length))).location == NSNotFound
    }

    var aufLetzterZeile: Bool {
        let s = string as NSString
        let ab = min(selectedRange().location + selectedRange().length, s.length)
        return s.range(of: "\n", options: [], range: NSRange(location: ab, length: s.length - ab)).location == NSNotFound
    }

    override public func keyDown(with e: NSEvent) {
        // Ctrl+C an Claude (abbrechen), wie im Terminal gewohnt.
        if e.modifierFlags.contains(.control), e.charactersIgnoringModifiers == "c" {
            z?.taste?("\u{03}")
            return
        }
        super.keyDown(with: e)
    }

    override public func doCommand(by sel: Selector) {
        guard let z else { return super.doCommand(by: sel) }
        let shift = NSApp.currentEvent?.modifierFlags.contains(.shift) == true
        switch sel {
        case #selector(insertNewline(_:)):
            if shift { insertNewlineIgnoringFieldEditor(nil) } else if !z.vorschlaege.isEmpty { z.vorschlagNehmen() } else { z.abschicken() }
        case #selector(insertTab(_:)):
            if !z.vorschlaege.isEmpty { z.vorschlagNehmen() }
        case #selector(insertBacktab(_:)):
            z.taste?("\u{1b}[Z")   // Shift+Tab: Berechtigungsmodus weiterschalten
        case #selector(cancelOperation(_:)):
            if !z.vorschlaege.isEmpty { z.vorschlaege = [] } else { z.taste?("\u{1b}") }   // Esc: Claude unterbrechen
        case #selector(moveUp(_:)):
            if !z.vorschlaege.isEmpty { z.wahl = max(0, z.wahl - 1) } else if !(aufErsterZeile && z.verlaufZurueck()) { super.doCommand(by: sel) }
        case #selector(moveDown(_:)):
            if !z.vorschlaege.isEmpty { z.wahl = min(z.vorschlaege.count - 1, z.wahl + 1) } else if !(aufLetzterZeile && z.verlaufVor()) { super.doCommand(by: sel) }
        default:
            super.doCommand(by: sel)
        }
    }

    // Bild in der Zwischenablage: Claude holt es selbst per Ctrl+V. Text wird normal eingefügt.
    override public func paste(_ sender: Any?) {
        let pb = NSPasteboard.general
        let istBild = pb.canReadItem(withDataConformingToTypes: ["public.png", "public.tiff", "public.jpeg"])
        if istBild, pb.string(forType: .string) == nil {
            z?.taste?("\u{16}")
            z?.bilder += 1
            return
        }
        if let urls = pb.readObjects(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true]) as? [URL], !urls.isEmpty, pb.string(forType: .string) == nil {
            insertText(urls.map { $0.path.contains(" ") ? "\"\($0.path)\"" : $0.path }.joined(separator: " "), replacementRange: selectedRange())
            return
        }
        pasteAsPlainText(sender)
    }
}

struct EingabeFeld: NSViewRepresentable {
    @ObservedObject var z: EingabeZustand

    func makeCoordinator() -> Koordinator { Koordinator(z) }

    func makeNSView(context: Context) -> NSScrollView {
        let scroll = NSScrollView()
        scroll.drawsBackground = false
        scroll.hasVerticalScroller = true
        scroll.autohidesScrollers = true
        scroll.borderType = .noBorder
        let t = EingabeText(frame: NSRect(x: 0, y: 0, width: 400, height: 34))
        t.z = z
        z.feld = t
        t.string = z.text
        t.isRichText = false
        t.allowsUndo = true
        t.font = .systemFont(ofSize: 14)
        t.textColor = NSColor(calibratedWhite: 0.09, alpha: 1)
        t.insertionPointColor = NSColor(calibratedWhite: 0.09, alpha: 1)
        t.drawsBackground = false
        t.textContainerInset = NSSize(width: 4, height: 8)
        t.textContainer?.widthTracksTextView = true
        t.isVerticallyResizable = true
        t.isHorizontallyResizable = false
        t.autoresizingMask = [.width]
        t.isAutomaticQuoteSubstitutionEnabled = false
        t.isAutomaticDashSubstitutionEnabled = false
        t.isAutomaticTextReplacementEnabled = false
        t.delegate = context.coordinator
        scroll.documentView = t
        return scroll
    }

    func updateNSView(_ scroll: NSScrollView, context: Context) {
        guard let t = scroll.documentView as? EingabeText else { return }
        if t.string != z.text, t.window?.firstResponder !== t { t.string = z.text }
    }

    func sizeThatFits(_ vorschlag: ProposedViewSize, nsView scroll: NSScrollView, context: Context) -> CGSize? {
        let b = vorschlag.width ?? 400
        let h = (scroll.documentView as? EingabeText)?.hoehe(fuer: b) ?? 34
        return CGSize(width: b, height: min(EingabeText.maxHoehe, h))
    }

    final class Koordinator: NSObject, NSTextViewDelegate {
        let z: EingabeZustand
        init(_ z: EingabeZustand) { self.z = z }
        func textDidChange(_ n: Notification) {
            guard let t = n.object as? EingabeText else { return }
            z.text = t.string
            z.verlaufPos = nil
            z.vorschlaegeAktualisieren()
            t.invalidateIntrinsicContentSize()
        }
    }
}

public struct EingabeAnsicht: View {
    @ObservedObject var z: EingabeZustand
    public init(_ z: EingabeZustand) { self.z = z }

    public var body: some View {
        VStack(spacing: 6) {
            Spacer(minLength: 0)
            if !z.vorschlaege.isEmpty {
                ScrollViewReader { leser in
                    ScrollView(.vertical) {
                        VStack(spacing: 2) {
                            ForEach(Array(z.vorschlaege.enumerated()), id: \.offset) { i, b in
                                HStack {
                                    Text("/" + b).font(.system(size: 13, weight: .semibold, design: .monospaced))
                                    Spacer()
                                }
                                .padding(.horizontal, 10).frame(height: 28)
                                .background(i == z.wahl ? Farbe.hex(0xDCE6FB) : Color.clear)
                                .clipShape(RoundedRectangle(cornerRadius: 6))
                                .contentShape(Rectangle())
                                .onTapGesture { z.vorschlagNehmen(i) }
                                .id(i)
                            }
                        }
                        .padding(5)
                    }
                    .frame(height: min(6, CGFloat(z.vorschlaege.count)) * 30 + 10)
                    .onChange(of: z.wahl) { w in leser.scrollTo(w) }
                }
                .background(Farbe.karte)
                .overlay(RoundedRectangle(cornerRadius: 10).stroke(Farbe.linie))
                .clipShape(RoundedRectangle(cornerRadius: 10))
            }
            HStack(alignment: .bottom, spacing: 8) {
                Image(systemName: "chevron.right")
                    .font(.system(size: 13, weight: .heavy))
                    .foregroundColor(Farbe.leise)
                    .frame(height: 34)
                ZStack(alignment: .topLeading) {
                    if z.text.isEmpty {
                        Text("Nachricht an Claude").font(.system(size: 14)).foregroundColor(Farbe.leise.opacity(0.8))
                            .padding(.leading, 9).padding(.top, 8)
                            .allowsHitTesting(false)
                    }
                    EingabeFeld(z: z)
                }
                if z.bilder > 0 {
                    HStack(spacing: 4) {
                        Image(systemName: "photo").font(.system(size: 11, weight: .bold))
                        Text("\(z.bilder)").font(.system(size: 12, weight: .heavy, design: .monospaced))
                    }
                    .foregroundColor(.white)
                    .padding(.horizontal, 8).frame(height: 24)
                    .background(Farbe.hex(0x5B8DEF))
                    .clipShape(Capsule())
                    .padding(.bottom, 5)
                }
                Image(systemName: "arrow.up")
                    .font(.system(size: 13, weight: .heavy))
                    .foregroundColor(.white)
                    .frame(width: 30, height: 30)
                    .background(z.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && z.bilder == 0 ? Farbe.leise.opacity(0.4) : Farbe.text)
                    .clipShape(Circle())
                    .padding(.bottom, 2)
                    .contentShape(Circle())
                    .onTapGesture { z.abschicken() }
            }
            .padding(.horizontal, 10).padding(.vertical, 4)
            .background(Farbe.karte)
            .overlay(RoundedRectangle(cornerRadius: 12).stroke(z.hatFokus ? Farbe.hex(0x5B8DEF) : Farbe.linie, lineWidth: 1.5))
            .clipShape(RoundedRectangle(cornerRadius: 12))
            .contentShape(Rectangle())
            .onTapGesture { z.fokus() }
        }
        .padding(.horizontal, 10).padding(.top, 6).padding(.bottom, 10)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottom)
        .background(Color.white)
    }
}

public enum Befehle {
    // Eingebaute Slash-Befehle von Claude Code, dazu Skills und Commands aus ~/.claude und dem Projektordner.
    static let eingebaut = [
        "add-dir", "agents", "clear", "compact", "config", "context", "cost", "doctor", "effort", "exit", "export",
        "help", "hooks", "ide", "init", "login", "logout", "mcp", "memory", "model", "permissions", "plugin",
        "release-notes", "rename", "resume", "review", "rewind", "status", "statusline", "terminal-setup", "todos", "usage", "vim",
    ]

    public static func fuer(_ ordner: String) -> [String] {
        var namen = Set(eingebaut)
        let fm = FileManager.default
        for basis in [NSHomeDirectory() + "/.claude", ordner + "/.claude"] {
            for d in (try? fm.contentsOfDirectory(atPath: basis + "/skills")) ?? [] where !d.hasPrefix(".") { namen.insert(d) }
            for d in (try? fm.contentsOfDirectory(atPath: basis + "/commands")) ?? [] where d.hasSuffix(".md") { namen.insert(String(d.dropLast(3))) }
        }
        return namen.sorted()
    }
}
