import Foundation

// Bilder aus der Zwischenablage sind Wegwerfdaten: eigener Ordner in /tmp, nicht im Claude-Ordner.
// Dateien über 7 Tage werden beim Start und danach täglich gelöscht. Gelöscht wird nur direkt in einem Ordner „theorchestrator/bilder“.
public enum Bilderablage {
    public static let ordner = "/tmp/theorchestrator/bilder"
    public static let tage = 7
    // Bis 0.18.12 lagen die Bilder im Claude-Ordner.
    public static var alterOrdner: String { "\(NSHomeDirectory())/.claude/leitstand/bilder" }

    static func erlaubt(_ pfad: String) -> Bool {
        URL(fileURLWithPath: pfad).standardizedFileURL.path.hasSuffix("/theorchestrator/bilder")
    }

    // Löscht Dateien, die älter als `tage` sind. Nur reguläre Dateien direkt im Ordner, keine Links, keine versteckten Dateien.
    // Rückgabe: Anzahl gelöschter Dateien. Ein anderer Ordner als „…/theorchestrator/bilder“ wird nie angefasst.
    @discardableResult
    public static func aufraeumen(in pfad: String = ordner, tage: Int = Bilderablage.tage, jetzt: Date = Date()) -> Int {
        guard erlaubt(pfad) else { return 0 }
        let grenze = jetzt.addingTimeInterval(-Double(tage) * 86_400)
        let fm = FileManager.default
        let basis = URL(fileURLWithPath: pfad)
        let dateien = (try? fm.contentsOfDirectory(at: basis, includingPropertiesForKeys: [.isRegularFileKey, .isSymbolicLinkKey, .contentModificationDateKey],
                                                   options: [.skipsHiddenFiles])) ?? []
        var geloescht = 0
        for u in dateien {
            let w = try? u.resourceValues(forKeys: [.isRegularFileKey, .isSymbolicLinkKey, .contentModificationDateKey])
            guard w?.isRegularFile == true, w?.isSymbolicLink != true, let m = w?.contentModificationDate, m < grenze else { continue }
            if (try? fm.removeItem(at: u)) != nil { geloescht += 1 }
        }
        return geloescht
    }

    // Einmalig: Bilder aus dem alten Ordner in den neuen verschieben (Änderungsdatum bleibt), danach den leeren alten Ordner entfernen.
    @discardableResult
    public static func migrieren(von alt: String = alterOrdner, nach neu: String = ordner) -> Int {
        guard erlaubt(neu) else { return 0 }
        let fm = FileManager.default
        guard let namen = try? fm.contentsOfDirectory(atPath: alt) else { return 0 }
        try? fm.createDirectory(atPath: neu, withIntermediateDirectories: true)
        var verschoben = 0
        for n in namen where n.hasSuffix(".png") && !n.hasPrefix(".") {
            let ziel = "\(neu)/\(n)"
            if fm.fileExists(atPath: ziel) { continue }
            if (try? fm.moveItem(atPath: "\(alt)/\(n)", toPath: ziel)) != nil { verschoben += 1 }
        }
        // rmdir löscht nur einen leeren Ordner.
        if (try? fm.contentsOfDirectory(atPath: alt))?.isEmpty == true { rmdir(alt) }
        return verschoben
    }

    // Beim Start: übernehmen, aufräumen, danach täglich aufräumen.
    @MainActor
    public static func starten() {
        migrieren()
        aufraeumen()
        Timer.scheduledTimer(withTimeInterval: 86_400, repeats: true) { _ in aufraeumen() }
    }
}
