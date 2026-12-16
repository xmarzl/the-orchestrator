import SwiftUI

// Chat-Ansicht einer Session: Liste aus ChatModell, Berechtigungskarte, eigenes Eingabefeld.
// Plan: docs/chat-ansicht/plan.md, P3. Bausteine aus Tabs.swift (FolgeListe, ChatZeile, MarkdownAnsicht,
// BefehlZeile, ArbeitetZeile), Eingabe.swift (EingabeAnsicht) und Dialog.swift (DialogKarte).
// Der Typname ChatAnsicht ist in Tabs.swift vergeben.
// Den Zustand der Liste (aufgeklappt, unten) hält die Ansicht selbst: einmal anlegen, etwa als rootView einer NSHostingView.

public struct ChatSitzungAnsicht: View {
    @ObservedObject var modell: ChatModell
    let z = AnsichtZustand()

    public init(_ modell: ChatModell) { self.modell = modell }

    public var body: some View {
        VStack(spacing: 0) {
            kopfzeile
            FolgeListe(schluessel: "chat-sitzung", anzahl: anzahl, abstand: 14, z: z) {
                ForEach(modell.eintraege) { e in ChatEintragZeile(e: e, z: z, spulen: modell.kannZurueckspulen(e) ? { modell.zurueckspulen(zu: $0) } : nil) }
                if modell.arbeitet { ArbeitetZeile(text: nil) }
            }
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
            .background(Color.white)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Color.white)
        .foregroundColor(Farbe.text)
    }

    // Name der Session (ohne Namen die ID) und Modell aus init.
    var kopfzeile: some View {
        HStack(spacing: 10) {
            let name = modell.kopf.name.isEmpty ? modell.sessionId : modell.kopf.name
            Text(name)
                .font(.system(size: 13, weight: .semibold, design: modell.kopf.name.isEmpty ? .monospaced : .default))
                .lineLimit(1).truncationMode(modell.kopf.name.isEmpty ? .middle : .tail)
                .textSelection(.enabled)
            if !modell.kopf.modell.isEmpty {
                Text(Mitschrift.modellName(modell.kopf.modell))
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundColor(Farbe.leise)
                    .padding(.horizontal, 6).padding(.vertical, 2)
                    .background(Farbe.flaeche)
                    .clipShape(RoundedRectangle(cornerRadius: 5))
            }
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 16)
        .frame(height: 36)
        .overlay(Rectangle().fill(Farbe.linie).frame(height: 1), alignment: .bottom)
    }

    // Stopp, solange Claude arbeitet: control_request interrupt.
    var stopp: some View {
        Image(systemName: "stop.fill")
            .font(.system(size: 11, weight: .heavy))
            .foregroundColor(.white)
            .frame(width: 30, height: 30)
            .background(Farbe.warn)
            .clipShape(Circle())
            .contentShape(Circle())
            .onTapGesture { modell.unterbrechen() }
            .help("Stopp")
            .padding(.trailing, 12).padding(.bottom, 18)
    }

    // Nach unerwartetem Ende: dieselbe Session fortsetzen.
    var neuStarten: some View {
        Text("Neu starten")
            .font(.system(size: 13, weight: .semibold))
            .foregroundColor(.white)
            .padding(.horizontal, 12).frame(height: 30)
            .background(Farbe.text)
            .clipShape(RoundedRectangle(cornerRadius: 8))
            .contentShape(Rectangle())
            .onTapGesture { modell.neuStarten() }
            .padding(.trailing, 12).padding(.bottom, 18)
    }

    // Ändert sich bei jedem neuen Eintrag, Ergebnis oder Text am letzten Eintrag: die Liste folgt dann nach unten.
    var anzahl: Int {
        func zaehlen(_ l: [ChatModell.Eintrag]) -> Int {
            l.reduce(0) { $0 + 1 + ($1.befehl?.ergebnis == nil ? 0 : 1) + zaehlen($1.kinder) }
        }
        return zaehlen(modell.eintraege) * 2 + (modell.arbeitet ? 1 : 0) + (modell.eintraege.last?.text.count ?? 0)
    }
}

// Ein Eintrag der Liste. Kinder eines Subagenten zeigt er rekursiv in der aufgeklappten Karte.
struct ChatEintragZeile: View {
    let e: ChatModell.Eintrag
    @ObservedObject var z: AnsichtZustand
    var spulen: ((Int) -> Void)? = nil   // nil = kein Zurückspulen für diesen Eintrag

    var schluessel: String { "chat-sitzung/\(e.id)" }
    var offen: Bool { z.offen.contains(schluessel) }
    func umschalten() { if offen { z.offen.remove(schluessel) } else { z.offen.insert(schluessel) } }

    var body: some View {
        switch e.art {
        case .nutzer:
            VStack(alignment: .trailing, spacing: 2) {
                ChatZeile(e: ChatEintrag(id: e.id, vonNutzer: true, text: e.text, zeit: nil), z: z)
                if e.wartet {
                    Text("wartet").font(.system(size: 10, weight: .semibold)).foregroundColor(Farbe.leise)
                }
                if let spulen {
                    HStack(spacing: 4) {
                        Image(systemName: "arrow.uturn.backward").font(.system(size: 9, weight: .bold))
                        Text("Zurückspulen").font(.system(size: 10, weight: .semibold))
                    }
                    .foregroundColor(Farbe.leise)
                    .contentShape(Rectangle())
                    .onTapGesture { spulen(e.id) }
                    .help("Gespräch auf den Stand vor dieser Nachricht setzen, der Text steht wieder im Eingabefeld")
                }
            }
            .frame(maxWidth: .infinity, alignment: .trailing)
        case .claude:
            ChatZeile(e: ChatEintrag(id: e.id, vonNutzer: false, text: e.text, zeit: nil, zwischen: e.zwischen), z: z)
        case .tool:
            if let b = e.befehl {
                if b.werkzeug == "Agent" || b.werkzeug == "Task" || !e.kinder.isEmpty {
                    agentKarte(b)
                } else {
                    BefehlZeile(e: b, offen: offen, umschalten: umschalten)
                }
            }
        case .hinweis:
            Text(e.text)
                .font(.system(size: 12, weight: .medium))
                .foregroundColor(Farbe.leise)
                .textSelection(.enabled)
                .fixedSize(horizontal: false, vertical: true)
        case .hook:
            HStack(alignment: .firstTextBaseline, spacing: 6) {
                Image(systemName: "bolt").font(.system(size: 9, weight: .bold))
                Text(e.detail.isEmpty ? e.text : "\(e.text): \(e.detail)")
                    .font(.system(size: 11, design: .monospaced))
                    .lineLimit(offen ? nil : 1).truncationMode(.tail)
                    .fixedSize(horizontal: false, vertical: true)
                    .textSelection(.enabled)
            }
            .foregroundColor(Farbe.leise)
            .contentShape(Rectangle())
            .onTapGesture(perform: umschalten)
        }
    }

    // Subagent: zugeklappte Karte wie AgentKarte. Aufgeklappt folgen seine Zeilen und das Ergebnis.
    func agentKarte(_ b: BefehlEintrag) -> some View {
        let laeuft = b.ergebnis == nil
        let befehle = e.kinder.filter { $0.art == .tool }.count
        return VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 11) {
                Circle().fill(laeuft ? Status.arbeitet : (b.fehler ? Farbe.warn : Status.ruhig)).frame(width: 10, height: 10)
                VStack(alignment: .leading, spacing: 4) {
                    Text(b.titel).font(.system(size: 13, weight: .semibold)).lineLimit(1).truncationMode(.tail)
                    HStack(spacing: 7) {
                        if let s = e.agentStatus, !s.isEmpty {
                            Text(s).font(.system(size: 11, weight: .semibold)).foregroundColor(laeuft ? Status.arbeitet : Farbe.leise)
                        }
                        let typ = e.agentTyp ?? b.beschreibung
                        if !typ.isEmpty {
                            Text(typ).font(.system(size: 11, weight: .medium))
                                .padding(.horizontal, 6).padding(.vertical, 1)
                                .background(Farbe.flaeche)
                                .clipShape(RoundedRectangle(cornerRadius: 5))
                        }
                    }
                }
                Spacer(minLength: 8)
                Text(befehle == 1 ? "1 Befehl" : "\(befehle) Befehle").font(.system(size: 11, weight: .semibold))
                Image(systemName: offen ? "chevron.up" : "chevron.down").font(.system(size: 11, weight: .bold)).foregroundColor(Farbe.leise)
            }
            .contentShape(Rectangle())
            .onTapGesture(perform: umschalten)
            if offen {
                VStack(alignment: .leading, spacing: 10) {
                    ForEach(e.kinder) { ChatEintragZeile(e: $0, z: z) }
                    if let r = b.ergebnis, !r.isEmpty {
                        MarkdownAnsicht(r, groesse: 12)
                            .padding(.leading, 8)
                            .overlay(Rectangle().fill(b.fehler ? Farbe.warn : Farbe.linie).frame(width: 2), alignment: .leading)
                    }
                }
                .padding(.leading, 21)
            }
        }
        .padding(.horizontal, 12).padding(.vertical, 10)
        .background(Farbe.karte)
        .overlay(RoundedRectangle(cornerRadius: 10).stroke(b.fehler ? Farbe.warn.opacity(0.55) : Farbe.linie))
        .clipShape(RoundedRectangle(cornerRadius: 10))
    }
}
