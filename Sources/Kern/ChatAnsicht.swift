import SwiftUI

// Chat-Ansicht einer Session: Liste aus ChatModell, Berechtigungskarte, eigenes Eingabefeld.
// Plan: docs/chat-ansicht/plan.md, P3. Die Liste ist dieselbe Textfläche wie im Reiter Chat (TextListe.swift, ListenInhalt.swift),
// dazu Eingabe.swift (EingabeAnsicht) und Dialog.swift (DialogKarte).
// Der Typname ChatAnsicht ist in Tabs.swift vergeben.
// Den Zustand der Liste (aufgeklappt, unten) hält die Ansicht selbst: einmal anlegen, etwa als rootView einer NSHostingView.

public struct ChatSitzungAnsicht: View {
    @ObservedObject var modell: ChatModell
    let z = AnsichtZustand()
    let mitKopf: Bool

    // mitKopf: false, wenn die Reiterleiste darüber steht (im Fenster). Name und Modell stehen dort schon in der Kopfleiste.
    public init(_ modell: ChatModell, mitKopf: Bool = true) {
        self.modell = modell
        self.mitKopf = mitKopf
    }

    public var body: some View {
        VStack(spacing: 0) {
            if mitKopf { kopfzeile }
            ChatSitzungListe(modell: modell, z: z)
            DialogKarte(modell.dialog).fixedSize(horizontal: false, vertical: true)
            HStack(alignment: .bottom, spacing: 0) {
                EingabeAnsicht(modell.eingabe)
                    .disabled(modell.beendet)
                    .opacity(modell.beendet ? 0.5 : 1)
                if modell.abgestuerzt {
                    neuStarten
                } else if modell.arbeitet {
                    stopp
                }
            }
            .fixedSize(horizontal: false, vertical: true)
            .background(Farbe.inhalt)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Farbe.inhalt)
        .foregroundColor(Farbe.text)
    }

    // Name der Session (ohne Namen die ID) und Modell aus init. Nur ohne Reiterleiste (chatspike, Bilder).
    var kopfzeile: some View {
        HStack(spacing: 10) {
            let name = modell.kopf.name.isEmpty ? modell.sessionId : modell.kopf.name
            Text(name)
                .font(.system(size: 13, weight: .semibold, design: modell.kopf.name.isEmpty ? .monospaced : .default))
                .lineLimit(1).truncationMode(modell.kopf.name.isEmpty ? .middle : .tail)
                .textSelection(.enabled)
            if !modell.kopf.modell.isEmpty {
                Text(Mitschrift.modellName(modell.kopf.modell))
                    .font(.system(size: 11, weight: .medium))
                    .foregroundColor(Farbe.leise)
                    .padding(.horizontal, 7).padding(.vertical, 2)
                    .background(Farbe.flaecheTief)
                    .clipShape(Capsule())
            }
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 16)
        .frame(height: 36)
        .background(Farbe.kopf)
        .overlay(Rectangle().fill(Farbe.linie).frame(height: 1), alignment: .bottom)
    }

    // Stopp, solange Claude arbeitet: control_request interrupt.
    var stopp: some View {
        Image(systemName: "stop.fill")
            .font(.system(size: 10, weight: .medium))
            .foregroundColor(Farbe.warn)
            .frame(width: 30, height: 30)
            .background(Farbe.toenung(Farbe.warn, 1.4))
            .overlay(Circle().strokeBorder(Farbe.warn.opacity(0.5)))
            .clipShape(Circle())
            .contentShape(Circle())
            .onTapGesture { modell.unterbrechen() }
            .help("Stopp")
            .padding(.trailing, 12).padding(.bottom, 18)
    }

    // Nach unerwartetem Ende: dieselbe Session fortsetzen.
    var neuStarten: some View {
        Text("Neu starten")
            .font(Schrift.zeile)
            .foregroundColor(Farbe.akzentText)
            .padding(.horizontal, 12).frame(height: 30)
            .background(Farbe.akzent)
            .clipShape(RoundedRectangle(cornerRadius: Radius.mittel))
            .contentShape(Rectangle())
            .onTapGesture { modell.neuStarten() }
            .padding(.trailing, 12).padding(.bottom, 18)
    }
}

// Liste der Chat-Ansicht als Textfläche: Markieren über Einträge hinweg, Klick klappt auf, spult zurück, kopiert.
struct ChatSitzungListe: View {
    @ObservedObject var modell: ChatModell
    @ObservedObject var z: AnsichtZustand

    var body: some View {
        var texte: [String: String] = [:]
        var stuecke = modell.eintraege.map { e in ChatSitzungListe.stueck(e, modell: modell, z: z, texte: &texte) }
        if modell.arbeitet { stuecke.append(ListenStueck(id: "arbeitet", stand: 0) { ListenBau.arbeitet(text: nil, status: nil, nach: 14) }) }
        return TextListe(stuecke: stuecke, aktion: { [modell, z, texte] a in
            ListenAktion.ausfuehren(a, z: z, texte: texte) { w in
                if w.hasPrefix("spulen:"), let id = Int(w.dropFirst(7)) { modell.zurueckspulen(zu: id) }
            }
        })
    }

    static func stueck(_ e: ChatModell.Eintrag, modell: ChatModell, z: AnsichtZustand, texte: inout [String: String]) -> ListenStueck {
        let spulen = modell.kannZurueckspulen(e)
        var h = Hasher()
        stand(e, z, &h)
        h.combine(spulen)
        sammeln(e, &texte)
        return ListenStueck(id: "m\(e.id)", stand: h.finalize()) { bauen(e, z: z, spulen: spulen, aussen: [], nach: 14) }
    }

    static func schluessel(_ e: ChatModell.Eintrag) -> String { "chat-sitzung/\(e.id)" }

    // Alles, was die Darstellung des Eintrags (mit Kindern) ändert.
    static func stand(_ e: ChatModell.Eintrag, _ z: AnsichtZustand, _ h: inout Hasher) {
        h.combine(e.text)
        h.combine(e.detail)
        h.combine(e.wartet)
        h.combine(e.zwischen)
        h.combine(e.befehl?.ergebnis)
        h.combine(e.befehl?.fehler)
        h.combine(e.befehl?.titel)
        h.combine(e.agentTyp)
        h.combine(e.agentStatus)
        h.combine(z.offen.contains(schluessel(e)))
        h.combine(z.offen.contains("zwm\(e.id)"))
        h.combine(z.offen.contains("pjm\(e.id)"))
        h.combine(z.kopiertID == "m\(e.id)")
        h.combine(e.kinder.count)
        for k in e.kinder { stand(k, z, &h) }
    }

    static func sammeln(_ e: ChatModell.Eintrag, _ texte: inout [String: String]) {
        if e.art == .claude { texte["m\(e.id)"] = e.text }
        for k in e.kinder { sammeln(k, &texte) }
    }

    static func bauen(_ e: ChatModell.Eintrag, z: AnsichtZustand, spulen: Bool, aussen: [NSTextBlock], nach: CGFloat) -> NSAttributedString {
        let id = "m\(e.id)"
        let offen = z.offen.contains(schluessel(e))
        switch e.art {
        case .nutzer:
            var zusatz: [NSMutableAttributedString] = []
            if e.wartet { zusatz.append(Bau.t("wartet", LF.sys(10, .medium), LF.leise)) }
            if spulen {
                let f = LF.sys(10, .medium)
                let r = Bau.anhang(Bau.symbol("arrow.uturn.backward", 9, .medium, LF.leise), mitte: f)
                r.append(Bau.luecke(4, f, kopie: ""))
                let t = Bau.t("Zurückspulen", f, LF.leise)
                t.addAttribute(.listenErsatz, value: Ersatz(""), range: NSRange(location: 0, length: t.length))
                r.append(t)
                r.addAttribute(.toolTip, value: "Gespräch auf den Stand vor dieser Nachricht setzen, der Text steht wieder im Eingabefeld", range: NSRange(location: 0, length: r.length))
                zusatz.append(Bau.aktion(r, "spulen:\(e.id)"))
            }
            return ListenBau.nutzer(text: e.text, zeit: nil, pj: "pj" + id, pjOffen: z.offen.contains("pj" + id), zusatz: zusatz, aussen: aussen, nach: nach)
        case .claude:
            return ListenBau.claude(text: e.text, zeit: nil, zwischen: e.zwischen, schluessel: "zw" + id, offen: z.offen.contains("zw" + id),
                                    kopieren: id, kopiert: z.kopiertID == id, aussen: aussen, nach: nach)
        case .tool:
            guard let b = e.befehl else { return NSAttributedString() }
            if b.werkzeug == "Agent" || b.werkzeug == "Task" || !e.kinder.isEmpty { return agentKarte(e, b, z: z, offen: offen, aussen: aussen, nach: nach) }
            return ListenBau.befehl(b, schluessel: schluessel(e), offen: offen, aussen: aussen, nach: nach)
        case .hinweis:
            return Bau.absaetze(Bau.t(e.text, LF.sys(12, .medium), LF.leise), Bau.stil(aussen), nach: nach)
        case .hook:
            let f = LF.mono(11)
            let z = Bau.anhang(Bau.symbol("bolt", 9, .medium, LF.leise), mitte: f)
            z.append(Bau.luecke(6, f, kopie: ""))
            z.append(Bau.t(e.detail.isEmpty ? e.text : "\(e.text): \(e.detail)", f, LF.leise))
            return Bau.absaetze(Bau.aktion(z, "umschalten:" + schluessel(e)), Bau.stil(aussen, folge: 15, umbruch: offen ? .byWordWrapping : .byTruncatingTail), nach: nach)
        }
    }

    // Subagent: Karte wie AgentKarte. Aufgeklappt folgen seine Zeilen und das Ergebnis in der Karte.
    static func agentKarte(_ e: ChatModell.Eintrag, _ b: BefehlEintrag, z: AnsichtZustand, offen: Bool, aussen: [NSTextBlock], nach: CGFloat) -> NSAttributedString {
        let laeuft = b.ergebnis == nil
        let befehle = e.kinder.filter { $0.art == .tool }.count
        let anzahl = Bau.t(befehle == 1 ? "1 Befehl" : "\(befehle) Befehle", LF.sys(11, .medium))
        let ab = Bau.breite(anzahl)
        let karte = Kasten(innen: (33, 12, 10, 10), aussen: (0, 0, 0, nach))
        let kopfRechts = 14 + 11 + ab + 8   // Platz für Anzahl und Pfeil: nur die Kopfzeilen, die Zeilen darunter gehen bis zum Rand
        karte.fuellung = LF.karte
        karte.rand = b.fehler ? LF.warn.withAlphaComponent(0.55) : LF.linie
        karte.radius = 10
        let punkt = Bau.kreis(10, laeuft ? LF.arbeitet : (b.fehler ? LF.warn : LF.ruhig))
        karte.dekos = [
            Deko(seite: .links, x: 12, y: 22, groesse: NSSize(width: 10, height: 10), bild: punkt),
            Deko(seite: .rechts, x: 12, y: 18, groesse: NSSize(width: 14, height: 18), bild: Bau.symbol(offen ? "chevron.up" : "chevron.down", 11, .medium, LF.leise, kasten: NSSize(width: 14, height: 18)),
                 aktion: "umschalten:" + schluessel(e)),
            Deko(seite: .rechts, x: 12 + 14 + 11, y: 20, groesse: NSSize(width: ab + 1, height: 16), text: anzahl),
        ]
        let bl = aussen + [karte]
        let aus = NSMutableAttributedString()
        let titel = Bau.aktion(Bau.t(b.titel, LF.sys(13, .semibold)), "umschalten:" + schluessel(e))
        let typ = e.agentTyp ?? b.beschreibung
        let status = e.agentStatus ?? ""
        let zweite = !typ.isEmpty || !status.isEmpty
        if !zweite { karte.dekos = karte.dekos.map { var d = $0; d.y -= 10; return d } }
        aus.append(Bau.absaetze(titel, Bau.stil(bl, rechts: kopfRechts, umbruch: .byTruncatingTail), nach: zweite ? 4 : 0))
        if zweite {
            let f = LF.sys(11, .medium)
            let z = Bau.t(status, f, laeuft ? LF.arbeitet : LF.leise)
            if !typ.isEmpty {
                if !status.isEmpty { z.append(Bau.luecke(13, f)) }
                let p = Bau.t(typ, LF.sys(11, .medium))
                p.addAttribute(.listenPille, value: Pille(LF.flaeche, dx: 6, dy: 1, radius: 5), range: NSRange(location: 0, length: p.length))
                z.append(p)
            }
            aus.append(Bau.absaetze(z, Bau.stil(bl, links: status.isEmpty ? 6 : 0, rechts: kopfRechts)))
        }
        if offen {
            ListenMarkdown.abstandNach(aus, 10)
            let kinder = Kasten(innen: (21, 0, 0, 0))
            let innen = bl + [kinder]
            let ergebnis = b.ergebnis.flatMap { $0.isEmpty ? nil : $0 }
            for (i, k) in e.kinder.enumerated() {
                aus.append(bauen(k, z: z, spulen: false, aussen: innen, nach: i == e.kinder.count - 1 && ergebnis == nil ? 0 : 10))
            }
            if let r = ergebnis {
                let strich = Kasten(innen: (8, 0, 0, 0))
                strich.streifen = b.fehler ? LF.warn : LF.linie
                strich.streifenBreite = 2
                aus.append(ListenMarkdown.bauen(r, g: 12, aussen: innen + [strich], nach: 0))
            }
        }
        return aus
    }
}
