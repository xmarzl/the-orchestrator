import Foundation

// Skills einer Session für das Rechtsklick-Menü: eigene Skills, Projekt-Skills und Plugin-Skills, ohne eingebaute Befehle.
// Quellen:
// - Befehlsliste des Mods: ~/.claude/leitstand/<id>.befehle.json, alle Slash-Befehle der Session in Claudes Reihenfolge
// - Skill-Liste im Verlauf: Anhang „skill_listing“ (nur Skills, die Claude selbst aufrufen darf)
// - Skill-Ordner auf der Platte: ~/.claude und .claude der Ordner von cwd aufwärts (auch Skills nur für den Nutzer, etwa finish)
public enum SkillListe {
    public static func lesen(id: String, cwd: String) -> [String] {
        let verlauf = ausVerlauf(id: id, cwd: cwd)
        let platte = aufPlatte(cwd)
        return auswaehlen(befehle: befehle(id), verlauf: verlauf, platte: platte)
    }

    // Ein Befehl ist ein Skill: Plugin-Name mit Doppelpunkt, in der Skill-Liste des Verlaufs oder als Datei auf der Platte.
    public static func auswaehlen(befehle: [String]?, verlauf: [String], platte: [String]) -> [String] {
        let bekannt = Set(verlauf).union(platte)
        let kurz = Set(verlauf.compactMap { $0.split(separator: ":").last.map(String.init) })
        var gesehen = Set<String>()
        guard let befehle else {
            return (platte + verlauf).filter { gesehen.insert($0).inserted }
        }
        return befehle.filter { n in
            (n.contains(":") || bekannt.contains(n) || kurz.contains(n)) && gesehen.insert(n).inserted
        }
    }

    static func befehle(_ id: String) -> [String]? {
        guard let d = FileManager.default.contents(atPath: "\(Sitzung.basis)/\(id).befehle.json"),
              let l = (try? JSONSerialization.jsonObject(with: d)) as? [[String: Any]] else { return nil }
        return l.compactMap { $0["name"] as? String }
    }

    static func ausVerlauf(id: String, cwd: String) -> [String] {
        guard let o = Mitschrift.projektOrdner(sessionID: id, cwd: cwd, alle: false),
              let d = try? Data(contentsOf: URL(fileURLWithPath: "\(o)/\(id).jsonl"), options: .mappedIfSafe) else { return [] }
        return ausVerlauf(d)
    }

    // Alle Anhänge „skill_listing“ lesen. Nur die Zeilen mit dem Stichwort werden geparst.
    public static func ausVerlauf(_ d: Data) -> [String] {
        let marke = Data("\"skill_listing\"".utf8)
        var namen: [String] = []
        var ab = d.startIndex
        while let r = d.range(of: marke, in: ab..<d.endIndex) {
            let anfang = d[..<r.lowerBound].lastIndex(of: 0x0A).map { $0 + 1 } ?? d.startIndex
            let ende = d[r.upperBound...].firstIndex(of: 0x0A) ?? d.endIndex
            if let j = (try? JSONSerialization.jsonObject(with: d[anfang..<ende])) as? [String: Any],
               let a = j["attachment"] as? [String: Any], let n = a["names"] as? [String] {
                namen += n.filter { !namen.contains($0) }
            }
            ab = ende
        }
        return namen
    }

    // Skill-Ordner (<x>/skills/<name>/SKILL.md) und Befehle (<x>/commands/<name>.md) unter ~/.claude und den .claude-Ordnern von cwd aufwärts.
    static func aufPlatte(_ cwd: String) -> [String] {
        let fm = FileManager.default
        let heim = NSHomeDirectory()
        var ordner = ["\(heim)/.claude"]
        var d = cwd
        while d.count > 1 {
            if d != heim { ordner.append("\(d)/.claude") }
            d = (d as NSString).deletingLastPathComponent
        }
        var namen: [String] = []
        for o in ordner {
            for s in ((try? fm.contentsOfDirectory(atPath: "\(o)/skills")) ?? []).sorted() where fm.fileExists(atPath: "\(o)/skills/\(s)/SKILL.md") {
                if !namen.contains(s) { namen.append(s) }
            }
            for c in ((try? fm.contentsOfDirectory(atPath: "\(o)/commands")) ?? []).sorted() where c.hasSuffix(".md") {
                let n = String(c.dropLast(3))
                if !namen.contains(n) { namen.append(n) }
            }
        }
        return namen
    }
}
