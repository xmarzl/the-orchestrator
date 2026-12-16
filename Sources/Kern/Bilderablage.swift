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

    // lstat-Prüfung: echter Ordner (kein Link), Besitzer = aktueller Nutzer.
    static func eigenerOrdner(_ pfad: String) -> Bool {
        guard let a = try? FileManager.default.attributesOfItem(atPath: pfad),
              (a[.type] as? FileAttributeType) == .typeDirectory,
              (a[.ownerAccountID] as? NSNumber)?.uint32Value == getuid() else { return false }
        return true
    }

    // Der Ablageordner und sein Elternordner (/tmp/theorchestrator) müssen echte Ordner des Nutzers sein, keine Symlinks.
    static func sicher(_ pfad: String) -> Bool {
        let u = URL(fileURLWithPath: pfad).standardizedFileURL.path
        return eigenerOrdner((u as NSString).deletingLastPathComponent) && eigenerOrdner(u)
    }

    // Legt „/tmp/theorchestrator/bilder“ mit Rechten 0700 an. false, wenn ein Teil ein Symlink, kein Ordner oder fremd ist.
    @discardableResult
    public static func ordnerAnlegen(_ pfad: String = ordner) -> Bool {
        guard erlaubt(pfad) else { return false }
        let u = URL(fileURLWithPath: pfad).standardizedFileURL.path
        let eltern = (u as NSString).deletingLastPathComponent
        let fm = FileManager.default
        let rechte: [FileAttributeKey: Any] = [.posixPermissions: 0o700]
        // Darüber liegende Ordner (bei /tmp/theorchestrator ist das /tmp) dürfen fehlen und entstehen normal.
        let grosseltern = (eltern as NSString).deletingLastPathComponent
        if (try? fm.attributesOfItem(atPath: grosseltern)) == nil { try? fm.createDirectory(atPath: grosseltern, withIntermediateDirectories: true) }
        for d in [eltern, u] where (try? fm.attributesOfItem(atPath: d)) == nil {
            try? fm.createDirectory(atPath: d, withIntermediateDirectories: false, attributes: rechte)
        }
        guard sicher(u) else { return false }
        try? fm.setAttributes(rechte, ofItemAtPath: eltern)
        try? fm.setAttributes(rechte, ofItemAtPath: u)
        return true
    }

    // Löscht Dateien, die älter als `tage` sind. Nur reguläre Dateien direkt im Ordner, keine Links, keine versteckten Dateien.
    // Rückgabe: Anzahl gelöschter Dateien. Ein anderer Ordner als „…/theorchestrator/bilder“ wird nie angefasst.
    @discardableResult
    public static func aufraeumen(in pfad: String = ordner, tage: Int = Bilderablage.tage, jetzt: Date = Date()) -> Int {
        guard erlaubt(pfad), sicher(pfad) else { return 0 }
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
        guard ordnerAnlegen(neu) else { return 0 }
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
