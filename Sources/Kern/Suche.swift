import SwiftUI
import AppKit

// Schnellsuche (Cmd+K): Überlagerung im Fenster wie eine Befehlspalette, mittig oben.
// Findet Projekte, laufende und beendete Sessions, Gruppen und ausgeblendete Sessions.
// Ohne Suchtext: wartende Sessions, zuletzt geöffnete, arbeitende, dann die ausgeblendeten.
// Ausgeblendete Sessions nur mit dem Schalter „Ausgeblendete“. Tippfehler findet sie per Levenshtein-Abstand.

public struct Treffer: Identifiable {
    public enum Art {
        case session(AgentSession)
        case projekt(String)
        case gruppe(Gruppe, String)
        case ausgeblendet(AgentSession)
    }
    public let art: Art
    public let wert: Int

    public var id: String {
        switch art {
        case .session(let s): return "s:" + s.id
        case .projekt(let pfad): return "p:" + pfad
        case .gruppe(let g, _): return "g:" + g.id
        case .ausgeblendet(let s): return "a:" + s.id
        }
    }
}

public struct Abschnitt: Identifiable {
    public let titel: String
    public let treffer: [Treffer]
    public var id: String { titel }
}

@MainActor
public final class Suche: ObservableObject {
    public let p: Projekte
    @Published public private(set) var offen = false
    @Published public var text = ""
    @Published public var wahl = 0
    @Published var hover: String? = nil
    // Schalter in der Suche: ausgeblendete Sessions mitsuchen. Bleibt gespeichert.
    @Published public var mitAusgeblendeten = false {
        didSet { if p.speichern { UserDefaults.standard.set(mitAusgeblendeten, forKey: "sucheAusgeblendet") } }
    }
    // Zuletzt geöffnete Sessions, neueste zuerst. Wird beim Öffnen der Suche gelesen.
    public var zuletzt: [String] = []

    // Das Fenster hängt die Überlagerung ein und aus und öffnet Sessions und Projekte.
    public var anzeigen: ((Bool) -> Void)?
    public var sessionOeffnen: ((AgentSession) -> Void)?
    public var projektOeffnen: ((String) -> Void)?
    weak var feld: SucheText?

    public init(_ p: Projekte) {
        self.p = p
        if p.speichern { mitAusgeblendeten = UserDefaults.standard.bool(forKey: "sucheAusgeblendet") }
    }

    // MARK: Öffnen und Schließen

    public func oeffnen() {
        Auswahl.schliessen()
        text = ""
        feld?.stringValue = ""
        wahl = 0
        hover = nil
        zuletzt = UserDefaults.standard.stringArray(forKey: Suche.zuletztSchluessel) ?? []
        offen = true
        anzeigen?(true)
        DispatchQueue.main.async { [weak self] in self?.fokus() }
    }

    public func schliessen() {
        guard offen else { return }
        offen = false
        anzeigen?(false)
    }

    public func umschalten() { if offen { schliessen() } else { oeffnen() } }

    public var hatFokus: Bool {
        guard let f = feld, let ed = f.currentEditor() else { return false }
        return f.window?.firstResponder === ed
    }

    public func fokus() {
        guard let f = feld, let w = f.window, !hatFokus else { return }
        w.makeFirstResponder(f)
        // Kein „alles markiert“: der nächste Buchstabe soll anhängen, nicht ersetzen.
        f.currentEditor()?.selectedRange = NSRange(location: (f.stringValue as NSString).length, length: 0)
    }

    // Aus dem Tastenwächter des Fensters, vor Terminal und Eingabefeld. true = Taste verbraucht.
    public func taste(_ e: NSEvent) -> Bool {
        let mods = e.modifierFlags.intersection([.command, .shift, .option, .control])
        let zeichen = e.charactersIgnoringModifiers?.lowercased() ?? ""
        if mods == .command, zeichen == "k" {
            umschalten()
            return true
        }
        guard offen else { return false }
        if mods == .command, let n = Int(zeichen), (1...9).contains(n) {
            let l = flach()
            if l.indices.contains(n - 1), Suche.springbar(l[n - 1]) { nehmen(n - 1) }
            return true
        }
        // Tippen landet immer im Suchfeld, auch wenn ein Klick den Fokus woandershin gelegt hat.
        if !hatFokus { fokus() }
        return false
    }

    // MARK: Zuletzt geöffnet

    static let zuletztSchluessel = "sucheZuletzt"

    public static func merken(_ id: String) {
        var l = UserDefaults.standard.stringArray(forKey: zuletztSchluessel) ?? []
        l.removeAll { $0 == id }
        l.insert(id, at: 0)
        UserDefaults.standard.set(Array(l.prefix(30)), forKey: zuletztSchluessel)
    }

    // MARK: Auswahl und Aktionen

    public func flach() -> [Treffer] { abschnitte().flatMap(\.treffer) }

    // Cmd+1 … 9 springt nur zu Zielen, nicht zu „Wieder einblenden“.
    static func springbar(_ t: Treffer) -> Bool {
        if case .ausgeblendet = t.art { return false }
        return true
    }

    func schritt(_ d: Int) {
        let n = flach().count
        guard n > 0 else { return }
        wahl = max(0, min(n - 1, wahl + d))
    }

    public func nehmen(_ i: Int) {
        let l = flach()
        guard l.indices.contains(i) else { return }
        wahl = i
        switch l[i].art {
        case .session(let s):
            schliessen()
            sessionOeffnen?(s)
        case .projekt(let pfad):
            schliessen()
            projektOeffnen?(pfad)
        case .gruppe(let g, let pfad):
            p.gruppeAendern(g.id, pfad: pfad) { $0.zu = false }
            schliessen()
            projektOeffnen?(pfad)
        case .ausgeblendet(let s):
            einblenden(s)
        }
    }

    func einblenden(_ s: AgentSession) {
        p.einblenden(s.id)
        wahl = max(0, min(wahl, flach().count - 1))
    }

    // MARK: Trefferliste

    public func abschnitte() -> [Abschnitt] {
        let woerter = Suche.falten(text).split(whereSeparator: { $0 == " " || $0 == "\t" }).map(String.init)
        // Eine Session kann doppelt in der Liste stehen (zwei Projektpfade mit demselben Verlaufsordner). Laufend geht vor beendet.
        var einmal: [AgentSession] = []
        var stelle: [String: Int] = [:]
        for s in p.sessions {
            if let i = stelle[s.id] {
                if einmal[i].beendet && !s.beendet { einmal[i] = s }
            } else {
                stelle[s.id] = einmal.count
                einmal.append(s)
            }
        }
        let versteckt = mitAusgeblendeten ? einmal.filter { p.ausgeblendet.contains($0.id) }.sorted { $0.startedAt > $1.startedAt } : []
        let sichtbar = einmal.filter { !p.ausgeblendet.contains($0.id) }
        if woerter.isEmpty { return leerListe(sichtbar, versteckt) }

        func sessions(_ l: [AgentSession]) -> [Treffer] {
            l.compactMap { s in
                gesamt(woerter, [(p.umbenennStart(s), 1), (Projekte.name(s.projekt), 0.6)], session: s).map { Treffer(art: .session(s), wert: $0) }
            }
            .sorted { a, b in
                guard case .session(let x) = a.art, case .session(let y) = b.art else { return false }
                return (-a.wert, x.rang, -x.startedAt) < (-b.wert, y.rang, -y.startedAt)
            }
        }
        let laufend = sessions(sichtbar.filter { !$0.beendet })
        let beendet = sessions(sichtbar.filter(\.beendet))
        let projekte = p.reihenfolge.enumerated().compactMap { i, pfad in
            gesamt(woerter, [(Projekte.name(pfad), 1), (Projekte.kurzPfad(pfad), 0.5)]).map { (i, Treffer(art: .projekt(pfad), wert: $0)) }
        }
        .sorted { (-$0.1.wert, $0.0) < (-$1.1.wert, $1.0) }.map(\.1)
        let gruppen = p.gruppen.flatMap { pfad, liste in liste.map { (pfad, $0) } }.compactMap { pfad, g in
            gesamt(woerter, [(g.name.isEmpty ? "Gruppe" : g.name, 1), (Projekte.name(pfad), 0.6)]).map { Treffer(art: .gruppe(g, pfad), wert: $0) }
        }
        .sorted { a, b in
            guard case .gruppe(let x, _) = a.art, case .gruppe(let y, _) = b.art else { return false }
            return (-a.wert, x.name, x.id) < (-b.wert, y.name, y.id)
        }
        let weg = versteckt.compactMap { s in
            gesamt(woerter, [(p.umbenennStart(s), 1), (Projekte.name(s.projekt), 0.6)], session: s).map { Treffer(art: .ausgeblendet(s), wert: $0) }
        }
        .sorted { $0.wert > $1.wert }

        // Der Abschnitt mit dem besten Treffer steht oben: Enter nimmt immer den besten Treffer.
        let teile = [
            Abschnitt(titel: "Sessions", treffer: Array(laufend.prefix(10))),
            Abschnitt(titel: "Projekte", treffer: Array(projekte.prefix(5))),
            Abschnitt(titel: "Gruppen", treffer: Array(gruppen.prefix(5))),
            Abschnitt(titel: "Beendet", treffer: Array(beendet.prefix(8))),
        ]
        .enumerated().filter { !$0.element.treffer.isEmpty }
        .sorted { (-($0.element.treffer.first?.wert ?? 0), $0.offset) < (-($1.element.treffer.first?.wert ?? 0), $1.offset) }
        .map(\.element)
        return teile + (weg.isEmpty ? [] : [Abschnitt(titel: "Ausgeblendet", treffer: Array(weg.prefix(6)))])
    }

    func leerListe(_ sichtbar: [AgentSession], _ versteckt: [AgentSession]) -> [Abschnitt] {
        let warten = sichtbar.filter(\.wartet).sorted { $0.startedAt > $1.startedAt }
        var gezeigt = Set(warten.map(\.id))
        var zuletztListe: [AgentSession] = []
        for id in zuletzt where !gezeigt.contains(id) && zuletztListe.count < 6 {
            guard let s = sichtbar.first(where: { $0.id == id }) else { continue }
            zuletztListe.append(s)
            gezeigt.insert(id)
        }
        let arbeiten = sichtbar.filter { $0.arbeitet && !gezeigt.contains($0.id) }.sorted { $0.startedAt > $1.startedAt }
        func als(_ l: [AgentSession]) -> [Treffer] { l.map { Treffer(art: .session($0), wert: 0) } }
        return [
            Abschnitt(titel: "Wartet", treffer: als(warten)),
            Abschnitt(titel: "Zuletzt", treffer: als(zuletztListe)),
            Abschnitt(titel: "Arbeitet", treffer: als(arbeiten)),
            Abschnitt(titel: "Ausgeblendet", treffer: versteckt.prefix(5).map { Treffer(art: .ausgeblendet($0), wert: 0) }),
        ].filter { !$0.treffer.isEmpty }
    }

    // MARK: Unscharfe Suche

    // Jedes Suchwort muss in einem Feld vorkommen. Der Wert ist die Summe der besten Treffer je Wort, gewichtet je Feld.
    // Nebenfelder (Projektname einer Session, Pfad) zählen nur ab Wortanfang: „log“ soll nicht jede Session in „blog“ finden.
    func gesamt(_ woerter: [String], _ felder: [(String, Double)], session: AgentSession? = nil) -> Int? {
        var summe = 0.0
        for w in woerter {
            var best = felder.map { feld, gewicht -> Double in
                let t = Suche.wert(w, in: feld)
                return gewicht < 1 && t < 75 ? 0 : Double(t) * gewicht
            }.max() ?? 0
            // Kurze ID: nur als Anfang und ab 3 Zeichen, sonst trifft fast jede ID.
            if let s = session, w.count >= 3, s.kurz.lowercased().hasPrefix(w) || s.id.lowercased().hasPrefix(w) { best = max(best, 90) }
            if best == 0 { return nil }
            summe += best
        }
        return Int(summe)
    }

    static func falten(_ s: String) -> String { s.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: nil) }

    // Wörter eines Namens: getrennt an Leer- und Satzzeichen und an Großbuchstaben mitten im Wort.
    static func woerter(_ s: String) -> [String] {
        var l: [String] = []
        var akt = ""
        var vorher: Character? = nil
        for c in s {
            if !(c.isLetter || c.isNumber) {
                if !akt.isEmpty { l.append(akt); akt = "" }
            } else {
                if c.isUppercase, let v = vorher, v.isLowercase, !akt.isEmpty { l.append(akt); akt = "" }
                akt.append(c)
            }
            vorher = c
        }
        if !akt.isEmpty { l.append(akt) }
        return l.map(falten)
    }

    // 100 gleich, 90 Anfang, 75 Wortanfang, 55 Teilstring, 40 Wortanfänge nacheinander („lsü“ findet „Login-Seite überarbeiten“).
    static func wert(_ wort: String, in feld: String) -> Int {
        let f = falten(feld)
        if f == wort { return 100 }
        if f.hasPrefix(wort) { return 90 }
        let w = woerter(feld)
        if w.contains(where: { $0.hasPrefix(wort) }) { return 75 }
        if f.contains(wort) { return 55 }
        if wort.count >= 2, wort.count <= 16, anfaenge(Array(wort), w.map(Array.init), ab: 0) { return 40 }
        if tippfehler(wort, w + [f]) { return 30 }
        return 0
    }

    // Tippfehler: Levenshtein-Abstand (mit Vertauschung) zu einem Wort des Felds oder zu seinem Anfang gleicher Länge.
    // Ab 4 Zeichen 1 Fehler, ab 7 Zeichen 2 Fehler.
    public static func tippfehler(_ wort: String, _ feldWoerter: [String]) -> Bool {
        let a = Array(wort)
        guard a.count >= 4 else { return false }
        let grenze = a.count >= 7 ? 2 : 1
        for fw in feldWoerter {
            let b = Array(fw)
            guard abs(b.count - a.count) <= grenze || b.count > a.count else { continue }
            if abstand(a, b, grenze) <= grenze { return true }
            if b.count > a.count {
                for n in max(1, a.count - grenze)...min(b.count, a.count + grenze) where abstand(a, Array(b[0..<n]), grenze) <= grenze { return true }
            }
        }
        return false
    }

    static func abstand(_ a: [Character], _ b: [Character], _ grenze: Int) -> Int {
        if abs(a.count - b.count) > grenze { return grenze + 1 }
        if a.isEmpty || b.isEmpty { return max(a.count, b.count) }
        var vorvor = [Int](repeating: 0, count: b.count + 1)
        var vor = Array(0...b.count)
        var jetzt = [Int](repeating: 0, count: b.count + 1)
        for i in 1...a.count {
            jetzt[0] = i
            var kleinste = i
            for j in 1...b.count {
                let kosten = a[i - 1] == b[j - 1] ? 0 : 1
                jetzt[j] = min(vor[j] + 1, jetzt[j - 1] + 1, vor[j - 1] + kosten)
                if i > 1, j > 1, a[i - 1] == b[j - 2], a[i - 2] == b[j - 1] { jetzt[j] = min(jetzt[j], vorvor[j - 2] + 1) }
                kleinste = min(kleinste, jetzt[j])
            }
            if kleinste > grenze { return grenze + 1 }
            (vorvor, vor, jetzt) = (vor, jetzt, vorvor)
        }
        return vor[b.count]
    }

    static func anfaenge(_ t: [Character], _ w: [[Character]], ab: Int) -> Bool {
        if t.isEmpty { return true }
        guard ab < w.count else { return false }
        for i in ab..<w.count {
            var k = 0
            while k < min(w[i].count, t.count), w[i][k] == t[k] { k += 1 }
            var n = k
            while n >= 1 {
                if anfaenge(Array(t[n...]), w, ab: i + 1) { return true }
                n -= 1
            }
        }
        return false
    }
}

// MARK: - Ansicht

public struct SucheAnsicht: View {
    @ObservedObject var z: Suche
    @ObservedObject var p: Projekte
    static let zeile: CGFloat = 34
    static let kopf: CGFloat = 24

    public init(_ z: Suche) {
        self.z = z
        p = z.p
    }

    public var body: some View {
        let teile = z.abschnitte()
        GeometryReader { g in
            ZStack(alignment: .top) {
                Color.black.opacity(0.14)
                    .contentShape(Rectangle())
                    .onTapGesture { z.schliessen() }
                // Die Liste endet mit Abstand über dem Fensterrand.
                palette(teile, maxHoehe: max(150, min(520, g.size.height - 64 - 57 - 48)))
                    .frame(width: min(640, g.size.width - 48))
                    .padding(.top, 64)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .foregroundColor(Farbe.text)
    }

    func palette(_ teile: [Abschnitt], maxHoehe: CGFloat) -> some View {
        VStack(spacing: 0) {
            HStack(spacing: 10) {
                Image(systemName: "magnifyingglass").font(.system(size: 16, weight: .bold)).foregroundColor(Farbe.leise)
                SucheFeld(z: z).frame(height: 26)
                AusgeblendetSchalter(z: z)
            }
            .padding(.horizontal, 16).frame(height: 56)
            Rectangle().fill(Farbe.linie).frame(height: 1)
            if teile.isEmpty {
                Text(z.text.trimmingCharacters(in: .whitespaces).isEmpty ? "Alles ruhig" : "Keine Treffer")
                    .font(.system(size: 13, weight: .semibold)).foregroundColor(Farbe.leise)
                    .frame(maxWidth: .infinity).frame(height: 60)
            } else {
                liste(teile, maxHoehe: maxHoehe)
            }
        }
        .background(Farbe.karte)
        .clipShape(RoundedRectangle(cornerRadius: 14))
        .overlay(RoundedRectangle(cornerRadius: 14).stroke(Farbe.linie))
        .shadow(color: .black.opacity(0.18), radius: 24, y: 10)
        .contentShape(Rectangle())
        .onTapGesture { z.fokus() }
    }

    func liste(_ teile: [Abschnitt], maxHoehe: CGFloat) -> some View {
        // Laufende Nummer je Treffer über alle Abschnitte: Pfeiltasten, Enter und Cmd+1 … 9 zählen so.
        var start: [String: Int] = [:]
        var n = 0
        for a in teile {
            start[a.id] = n
            n += a.treffer.count
        }
        let wahl = min(z.wahl, n - 1)
        let leer = z.text.trimmingCharacters(in: .whitespaces).isEmpty
        let hoehe = CGFloat(teile.count) * SucheAnsicht.kopf + CGFloat(n) * (SucheAnsicht.zeile + 2) + 16
        return ScrollViewReader { leser in
            ScrollView(.vertical) {
                VStack(alignment: .leading, spacing: 2) {
                    ForEach(teile) { a in
                        Text(a.titel)
                            .font(.system(size: 11, weight: .bold)).foregroundColor(Farbe.leise)
                            .padding(.horizontal, 10).padding(.bottom, 3)
                            .frame(height: SucheAnsicht.kopf, alignment: .bottom)
                        ForEach(Array(a.treffer.enumerated()), id: \.element.id) { j, t in
                            let i = (start[a.id] ?? 0) + j
                            zeile(t, i, gewaehlt: i == wahl, nummer: leer && i < 9 && Suche.springbar(t) ? i + 1 : nil)
                        }
                    }
                }
                .padding(8)
            }
            .frame(height: min(maxHoehe, hoehe))
            .onChange(of: z.wahl) { w in leser.scrollTo(w) }
        }
    }

    func zeile(_ t: Treffer, _ i: Int, gewaehlt: Bool, nummer: Int?) -> some View {
        HStack(spacing: 10) {
            switch t.art {
            case .session(let s): sessionInhalt(s, gewaehlt: gewaehlt)
            case .projekt(let pfad): projektInhalt(pfad)
            case .gruppe(let g, let pfad): gruppeInhalt(g, pfad)
            case .ausgeblendet(let s): ausgeblendetInhalt(s)
            }
            if let nummer {
                Text("⌘\(nummer)").font(.system(size: 11, weight: .semibold, design: .monospaced)).foregroundColor(Farbe.leise.opacity(0.75))
                    .frame(width: 26, alignment: .trailing)
            }
        }
        .padding(.horizontal, 10).frame(height: SucheAnsicht.zeile)
        .background(gewaehlt ? Farbe.hex(0xDCE6FB) : (z.hover == t.id ? Farbe.flaeche : Color.clear))
        .clipShape(RoundedRectangle(cornerRadius: 8))
        .contentShape(Rectangle())
        .onTapGesture { z.nehmen(i) }
        .onHover { drin in z.hover = drin ? t.id : (z.hover == t.id ? nil : z.hover) }
        .id(i)
    }

    @ViewBuilder
    func sessionInhalt(_ s: AgentSession, gewaehlt: Bool) -> some View {
        RoundedRectangle(cornerRadius: 3).fill(Status.farbe(s)).frame(width: 6, height: 20).frame(width: 18)
        Text(p.titel(s)).font(.system(size: 13, weight: .semibold)).lineLimit(1).layoutPriority(1)
            .opacity(s.beendet ? 0.7 : 1)
        Text(Projekte.name(s.projekt)).font(.system(size: 12)).foregroundColor(Farbe.leise).lineLimit(1)
        Spacer(minLength: 8)
        if gewaehlt { Text(s.kurz).font(.system(size: 11, design: .monospaced)).foregroundColor(Farbe.leise).lineLimit(1) }
        Text(Status.text(s)).font(.system(size: 11, weight: .bold)).lineLimit(1)
            .foregroundColor(s.wartet ? Status.wartet : s.arbeitet ? Status.arbeitet : Farbe.leise)
    }

    @ViewBuilder
    func projektInhalt(_ pfad: String) -> some View {
        let liste = p.alle(in: pfad)
        let warten = liste.filter(\.wartet).count
        let arbeiten = liste.filter(\.arbeitet).count
        Image(systemName: "folder.fill").font(.system(size: 14))
            .foregroundColor(warten > 0 ? Status.wartet : Farbe.hex(0x5B8DEF)).frame(width: 18)
        Text(Projekte.name(pfad)).font(.system(size: 13, weight: .semibold)).lineLimit(1).layoutPriority(1)
        Text(Projekte.kurzPfad(pfad)).font(.system(size: 11, design: .monospaced)).foregroundColor(Farbe.leise)
            .lineLimit(1).truncationMode(.head)
        Spacer(minLength: 8)
        if warten > 0 { Zahl(n: warten, farbe: Status.wartet) }
        if arbeiten > 0 { Zahl(n: arbeiten, farbe: Status.arbeitet) }
    }

    @ViewBuilder
    func gruppeInhalt(_ g: Gruppe, _ pfad: String) -> some View {
        let liste = p.inGruppe(g, pfad: pfad)
        let warten = liste.filter(\.wartet).count
        let arbeiten = liste.filter(\.arbeitet).count
        Image(systemName: "folder").font(.system(size: 13, weight: .semibold))
            .foregroundColor(warten > 0 ? Status.wartet : Farbe.hex(0x5B8DEF)).frame(width: 18)
        Text(g.name.isEmpty ? "Gruppe" : g.name).font(.system(size: 13, weight: .semibold)).lineLimit(1).layoutPriority(1)
        Text(Projekte.name(pfad)).font(.system(size: 12)).foregroundColor(Farbe.leise).lineLimit(1)
        Spacer(minLength: 8)
        if warten > 0 { Zahl(n: warten, farbe: Status.wartet) }
        if arbeiten > 0 { Zahl(n: arbeiten, farbe: Status.arbeitet) }
    }

    @ViewBuilder
    func ausgeblendetInhalt(_ s: AgentSession) -> some View {
        Image(systemName: "eye.slash").font(.system(size: 12, weight: .semibold)).foregroundColor(Farbe.leise).frame(width: 18)
        Text(p.titel(s)).font(.system(size: 13, weight: .semibold)).foregroundColor(Farbe.leise).lineLimit(1).layoutPriority(1)
        Text(Projekte.name(s.projekt)).font(.system(size: 12)).foregroundColor(Farbe.leise).lineLimit(1)
        Spacer(minLength: 8)
        HStack(spacing: 5) {
            Image(systemName: "eye").font(.system(size: 10, weight: .bold))
            Text("Wieder einblenden").font(.system(size: 12, weight: .bold))
        }
        .foregroundColor(Farbe.hex(0x2F5FCB))
        .padding(.horizontal, 10).frame(height: 24)
        .background(Farbe.karte)
        .overlay(Capsule().stroke(Farbe.hex(0x5B8DEF), lineWidth: 1.5))
        .clipShape(Capsule())
        .contentShape(Capsule())
        .onTapGesture { z.einblenden(s) }
    }
}

// Schalter rechts im Suchfeld: ausgeblendete Sessions mitsuchen.
struct AusgeblendetSchalter: View {
    @ObservedObject var z: Suche

    var body: some View {
        let an = z.mitAusgeblendeten
        HStack(spacing: 6) {
            Image(systemName: an ? "eye" : "eye.slash").font(.system(size: 11, weight: .bold))
            Text("Ausgeblendete").font(.system(size: 12, weight: .bold))
        }
        .foregroundColor(an ? .white : Farbe.leise)
        .padding(.horizontal, 10).frame(height: 26)
        .background(an ? Farbe.hex(0x2F6FED) : Farbe.linie.opacity(0.6))
        .clipShape(Capsule())
        .contentShape(Capsule())
        .onTapGesture {
            z.mitAusgeblendeten.toggle()
            z.wahl = 0
            z.fokus()
        }
    }
}

// Suchleiste oben in der Kopfleiste. Klick oder Cmd+K öffnet die Suche darunter.
public struct SuchLeiste: View {
    let oeffnen: () -> Void

    public init(_ oeffnen: @escaping () -> Void) { self.oeffnen = oeffnen }

    public var body: some View {
        HStack(spacing: 8) {
            Image(systemName: "magnifyingglass").font(.system(size: 13, weight: .bold))
            Text("Suchen").font(.system(size: 13, weight: .semibold))
            Spacer(minLength: 8)
            Text("⌘K").font(.system(size: 11, weight: .bold, design: .monospaced))
        }
        .foregroundColor(Farbe.leise)
        .padding(.horizontal, 12).frame(width: 280, height: 32)
        .background(Farbe.karte)
        .clipShape(RoundedRectangle(cornerRadius: 9))
        .overlay(RoundedRectangle(cornerRadius: 9).stroke(Farbe.linie))
        .contentShape(Rectangle())
        .onTapGesture(perform: oeffnen)
    }
}

// MARK: - Suchfeld

// Eigenes Textfeld: Pfeiltasten, Enter, Tab und Esc gehen an die Suche, nicht an das Feld.
final class SucheText: NSTextField {}

struct SucheFeld: NSViewRepresentable {
    @ObservedObject var z: Suche

    func makeCoordinator() -> Koordinator { Koordinator(z) }

    func makeNSView(context: Context) -> SucheText {
        let t = SucheText(frame: .zero)
        t.isBordered = false
        t.isBezeled = false
        t.drawsBackground = false
        t.focusRingType = .none
        t.font = .systemFont(ofSize: 17)
        t.textColor = NSColor(calibratedWhite: 0.09, alpha: 1)
        t.lineBreakMode = .byTruncatingTail
        t.cell?.usesSingleLineMode = true
        t.cell?.isScrollable = true
        t.cell?.wraps = false
        t.placeholderAttributedString = NSAttributedString(string: "Suchen", attributes: [
            .font: NSFont.systemFont(ofSize: 17),
            .foregroundColor: NSColor(calibratedRed: 0.36, green: 0.39, blue: 0.44, alpha: 0.75),
        ])
        t.stringValue = z.text
        t.delegate = context.coordinator
        z.feld = t
        if z.offen { DispatchQueue.main.async { z.fokus() } }
        return t
    }

    func updateNSView(_ t: SucheText, context: Context) {
        if t.stringValue != z.text { t.stringValue = z.text }
    }

    @MainActor
    final class Koordinator: NSObject, NSTextFieldDelegate {
        let z: Suche
        init(_ z: Suche) { self.z = z }

        func controlTextDidChange(_ n: Notification) {
            guard let t = n.object as? NSTextField else { return }
            z.text = t.stringValue
            z.wahl = 0
        }

        func control(_ c: NSControl, textView: NSTextView, doCommandBy sel: Selector) -> Bool {
            switch sel {
            case #selector(NSResponder.moveUp(_:)), #selector(NSResponder.insertBacktab(_:)): z.schritt(-1)
            case #selector(NSResponder.moveDown(_:)), #selector(NSResponder.insertTab(_:)): z.schritt(1)
            case #selector(NSResponder.insertNewline(_:)): z.nehmen(z.wahl)
            case #selector(NSResponder.cancelOperation(_:)): z.schliessen()
            default: return false
            }
            return true
        }
    }
}
