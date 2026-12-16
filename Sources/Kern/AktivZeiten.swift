import Foundation

// Aktivzeit je Session für die Übersicht. Die App zählt sie selbst (Sitzung.aktivTick) und legt sie je Session-ID in einer Datei ab.
extension Projekte {
    // Liest die Dateien aller bekannten Sessions im Hintergrund und setzt aktivSekunden nur bei Änderung.
    public func aktivZeitenLesen() {
        var ids = Set(sessions.map(\.id))
        for liste in verlaufAlle.values { for s in liste { ids.insert(s.id) } }
        DispatchQueue.global(qos: .utility).async { [weak self] in
            var neu: [String: Int] = [:]
            for id in ids {
                guard let d = FileManager.default.contents(atPath: Sitzung.aktivDatei(id: id)),
                      let j = (try? JSONSerialization.jsonObject(with: d)) as? [String: Any],
                      let ms = (j["ms"] as? NSNumber)?.doubleValue else { continue }
                neu[id] = Int(ms / 1000)
            }
            DispatchQueue.main.async {
                guard let s = self else { return }
                // Die Aktivzeit wächst nur. Ein schon gespiegelter, neuerer Wert der offenen Session bleibt stehen.
                var fertig = s.aktivSekunden
                for (id, w) in neu where w > (fertig[id] ?? -1) { fertig[id] = w }
                if fertig != s.aktivSekunden { s.aktivSekunden = fertig }
            }
        }
    }

    public func aktivZeit(_ id: String) -> Int { aktivSekunden[id] ?? 0 }

    // Summe über die Sessions einer Gruppe, nur solche aus `sessions`.
    public func aktivZeit(gruppe g: Gruppe) -> Int {
        let da = Set(sessions.map(\.id))
        return g.sessions.reduce(0) { $0 + (da.contains($1) ? aktivZeit($1) : 0) }
    }

    // Summe über die Sessions eines Projekts (Projektpfad), nur solche aus `sessions`.
    public func aktivZeit(projekt pfad: String) -> Int {
        sessions.reduce(0) { $0 + ($1.projekt == pfad ? aktivZeit($1.id) : 0) }
    }
}
