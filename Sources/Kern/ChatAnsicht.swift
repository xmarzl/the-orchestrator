import SwiftUI

// Spike: Chat-Ansicht, die die Ereignisse aus ChatProtokoll nativ zeigt.

public final class ChatModell: ObservableObject {
    public enum Eintrag: Identifiable {
        case nutzer(id: Int, text: String)
        case claude(id: Int, text: String)
        case tool(id: Int, toolId: String, name: String, input: String, ergebnis: String?, fehler: Bool)
        case hinweis(id: Int, text: String)

        public var id: Int {
            switch self {
            case .nutzer(let i, _), .claude(let i, _), .hinweis(let i, _): return i
            case .tool(let i, _, _, _, _, _): return i
            }
        }
    }

    @Published public var eintraege: [Eintrag] = []
    @Published public var fragen: [ChatFrage] = []   // offene Berechtigungsfragen, je eine Karte
    @Published public var beendet = false            // Prozess weg: Eingabe und Knöpfe gesperrt
    @Published public var sessionId = ""
    @Published public var kontext = 0
    @Published public var arbeitet = false           // Turn läuft: Eingabe gesperrt, Unterbrechen frei
    @Published public var eingabe = ""

    private let protokoll: ChatProtokoll
    private var naechste = 0

    public init(ordner: String, resume: String? = nil, zusatz: [String] = []) {
        protokoll = ChatProtokoll(ordner: ordner, resume: resume, zusatz: zusatz)
        protokoll.ereignis = { [weak self] e in DispatchQueue.main.async { self?.verarbeiten(e) } }
        do { try protokoll.starten() } catch {
            beendet = true
            protokoll.ereignis = nil
            anhaengen { .hinweis(id: $0, text: "Start fehlgeschlagen: \(error.localizedDescription)") }
        }
    }

    deinit { protokoll.schliessen() }

    public func abschicken() {
        let t = eingabe.trimmingCharacters(in: .whitespacesAndNewlines)
        // Eine Nachricht je Turn: sonst setzt das erste result „arbeitet“ zurück, während der zweite läuft.
        guard !t.isEmpty, !beendet, !arbeitet else { return }
        eingabe = ""
        anhaengen { .nutzer(id: $0, text: t) }
        arbeitet = true
        protokoll.senden(t)
    }

    public func antworten(_ f: ChatFrage, erlauben: Bool) {
        guard !beendet, fragen.contains(where: { $0.id == f.id }) else { return }
        fragen.removeAll { $0.id == f.id }
        protokoll.antworten(f, erlauben: erlauben)
    }

    public func unterbrechen() { if !beendet { protokoll.unterbrechen() } }

    // frist: so lange darf Claude nach stdin-Ende noch laufen, dann terminate().
    public func schliessen(frist: TimeInterval = 3) {
        guard !beendet else { return }
        beendet = true; arbeitet = false; fragen = []
        protokoll.schliessen(frist: frist)
    }

    private func anhaengen(_ bau: (Int) -> Eintrag) {
        naechste += 1
        eintraege.append(bau(naechste))
    }

    private func verarbeiten(_ e: ChatEreignis) {
        guard !beendet else { return }   // nach schliessen() noch eingereihte Ereignisse verwerfen
        switch e {
        case .start(let sid, _): sessionId = sid
        case .text(let t): anhaengen { .claude(id: $0, text: t) }
        case .toolAufruf(let tid, let name, let input):
            anhaengen { .tool(id: $0, toolId: tid, name: name, input: input, ergebnis: nil, fehler: false) }
        case .toolErgebnis(let tid, let text, let fehler):
            if let i = eintraege.lastIndex(where: { if case .tool(_, tid, _, _, _, _) = $0 { return true }; return false }),
               case .tool(let id, _, let name, let input, _, _) = eintraege[i] {
                eintraege[i] = .tool(id: id, toolId: tid, name: name, input: input, ergebnis: text, fehler: fehler)
            }
        case .frage(let f): fragen.append(f)
        case .frageZurueck(let id): fragen.removeAll { $0.id == id }
        case .abgelehnt(let tool, let grund): anhaengen { .hinweis(id: $0, text: "\(tool) abgelehnt: \(grund)") }
        case .kontext(let p): kontext = p
        case .unterbrochen: anhaengen { .hinweis(id: $0, text: "Unterbrochen") }
        case .ergebnis(let fehler, let text):
            arbeitet = false
            fragen = []   // Turn vorbei: keine Frage kann mehr offen sein
            if fehler { anhaengen { .hinweis(id: $0, text: "Fehler: \(text)") } }
        case .stoerung: break
        case .ende(let code):
            arbeitet = false; fragen = []; beendet = true
            anhaengen { .hinweis(id: $0, text: "Claude beendet (\(code))") }
        }
    }
}

public struct ChatSpikeAnsicht: View {
    @ObservedObject var modell: ChatModell

    public init(modell: ChatModell) { self.modell = modell }

    public var body: some View {
        VStack(spacing: 0) {
            kopf
            Divider()
            ScrollViewReader { leser in
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 10) {
                        ForEach(modell.eintraege) { zeile($0) }
                        ForEach(modell.fragen) { karte($0).id($0.id) }
                    }
                    .padding(12)
                }
                .onChange(of: modell.eintraege.count) { _ in
                    if let l = modell.eintraege.last { withAnimation { leser.scrollTo(l.id, anchor: .bottom) } }
                }
                .onChange(of: modell.fragen.last?.id) { id in
                    if let id { withAnimation { leser.scrollTo(id, anchor: .bottom) } }
                }
            }
            Divider()
            fuss
        }
        .frame(minWidth: 520, minHeight: 420)
        .onDisappear { modell.schliessen() }
    }

    private var kopf: some View {
        HStack {
            Text(modell.sessionId.isEmpty ? "Session startet …" : modell.sessionId)
                .font(.system(.caption, design: .monospaced)).textSelection(.enabled)
            Spacer()
            if modell.arbeitet { ProgressView().controlSize(.small) }
            Text("Kontext \(modell.kontext) %").font(.caption).foregroundStyle(.secondary)
        }
        .padding(.horizontal, 12).padding(.vertical, 8)
    }

    @ViewBuilder private func zeile(_ e: ChatModell.Eintrag) -> some View {
        switch e {
        case .nutzer(_, let t):
            HStack { Spacer(minLength: 60); blase(t, farbe: Color.accentColor.opacity(0.18)) }
        case .claude(_, let t):
            HStack { blase(t, farbe: Color.secondary.opacity(0.12)); Spacer(minLength: 60) }
        case .tool(_, _, let name, let input, let ergebnis, let fehler):
            DisclosureGroup {
                VStack(alignment: .leading, spacing: 6) {
                    code(input)
                    if let ergebnis { code(ergebnis).foregroundStyle(fehler ? .red : .primary) }
                }
            } label: {
                Label(name + (ergebnis == nil ? " …" : (fehler ? " (Fehler)" : "")), systemImage: "wrench.and.screwdriver")
                    .font(.callout)
            }
        case .hinweis(_, let t):
            Text(t).font(.caption).foregroundStyle(.secondary)
        }
    }

    private func blase(_ t: String, farbe: Color) -> some View {
        Text(t).textSelection(.enabled).padding(8)
            .background(farbe, in: RoundedRectangle(cornerRadius: 8))
    }

    private func code(_ t: String) -> some View {
        Text(t).font(.system(.caption, design: .monospaced)).textSelection(.enabled)
            .frame(maxWidth: .infinity, alignment: .leading).padding(6)
            .background(Color.secondary.opacity(0.08), in: RoundedRectangle(cornerRadius: 6))
    }

    // Berechtigungsfrage inline als Karte, kein Systemdialog.
    private func karte(_ f: ChatFrage) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Claude möchte \(f.tool) ausführen").font(.headline)
            if !f.beschreibung.isEmpty { Text(f.beschreibung).font(.callout) }
            code(f.inputText)
            HStack {
                // Kein Tastenkürzel: Return im Eingabefeld darf kein Tool freigeben.
                Button("Ja") { modell.antworten(f, erlauben: true) }
                Button("Nein") { modell.antworten(f, erlauben: false) }
            }
        }
        .padding(12)
        .background(Color.orange.opacity(0.12), in: RoundedRectangle(cornerRadius: 10))
        .overlay(RoundedRectangle(cornerRadius: 10).stroke(Color.orange.opacity(0.5)))
    }

    private var fuss: some View {
        HStack {
            TextField(modell.arbeitet ? "Claude arbeitet …" : "Nachricht an Claude", text: $modell.eingabe, axis: .vertical)
                .textFieldStyle(.roundedBorder).lineLimit(1...6)
                .onSubmit { modell.abschicken() }
                .disabled(modell.arbeitet)
            Button("Senden") { modell.abschicken() }.disabled(modell.eingabe.isEmpty || modell.arbeitet)
            Button("Unterbrechen") { modell.unterbrechen() }.disabled(!modell.arbeitet)
        }
        .disabled(modell.beendet)
        .padding(10)
    }
}
