import Foundation

// JSON mit fester Reihenfolge der Schlüssel. Die settings.json behält beim Schreiben ihre Reihenfolge,
// nur der geänderte Schlüssel ändert sich. Ausgabe wie JSON.stringify(wert, null, 2).
public struct JPaar: Equatable {
    public var k: String
    public var v: JWert
    public init(_ k: String, _ v: JWert) { self.k = k; self.v = v }
}

public indirect enum JWert: Equatable {
    case null
    case bool(Bool)
    case zahl(String)          // Zahl im Wortlaut der Datei
    case text(String)
    case liste([JWert])
    case objekt([JPaar])

    // MARK: Lesen

    public static func lesen(_ s: String) -> JWert? {
        var l = Leser(Array(s.utf8))
        l.leer()
        guard let w = l.wert() else { return nil }
        l.leer()
        return l.i == l.b.count ? w : nil
    }

    struct Leser {
        let b: [UInt8]
        var i = 0
        init(_ b: [UInt8]) { self.b = b }

        mutating func leer() {
            while i < b.count, b[i] == 0x20 || b[i] == 0x0A || b[i] == 0x0D || b[i] == 0x09 { i += 1 }
        }

        mutating func wort(_ w: String) -> Bool {
            let u = Array(w.utf8)
            guard i + u.count <= b.count, Array(b[i..<i + u.count]) == u else { return false }
            i += u.count
            return true
        }

        mutating func wert() -> JWert? {
            guard i < b.count else { return nil }
            switch b[i] {
            case UInt8(ascii: "{"):
                i += 1
                var paare: [JPaar] = []
                leer()
                if i < b.count, b[i] == UInt8(ascii: "}") { i += 1; return .objekt([]) }
                while true {
                    leer()
                    guard let k = text() else { return nil }
                    leer()
                    guard i < b.count, b[i] == UInt8(ascii: ":") else { return nil }
                    i += 1
                    leer()
                    guard let v = wert() else { return nil }
                    paare.append(JPaar(k, v))
                    leer()
                    guard i < b.count else { return nil }
                    if b[i] == UInt8(ascii: ",") { i += 1; continue }
                    if b[i] == UInt8(ascii: "}") { i += 1; return .objekt(paare) }
                    return nil
                }
            case UInt8(ascii: "["):
                i += 1
                var liste: [JWert] = []
                leer()
                if i < b.count, b[i] == UInt8(ascii: "]") { i += 1; return .liste([]) }
                while true {
                    leer()
                    guard let v = wert() else { return nil }
                    liste.append(v)
                    leer()
                    guard i < b.count else { return nil }
                    if b[i] == UInt8(ascii: ",") { i += 1; continue }
                    if b[i] == UInt8(ascii: "]") { i += 1; return .liste(liste) }
                    return nil
                }
            case UInt8(ascii: "\""):
                return text().map { .text($0) }
            case UInt8(ascii: "t"): return wort("true") ? .bool(true) : nil
            case UInt8(ascii: "f"): return wort("false") ? .bool(false) : nil
            case UInt8(ascii: "n"): return wort("null") ? .null : nil
            default:
                let a = i
                while i < b.count, "+-0123456789.eE".utf8.contains(b[i]) { i += 1 }
                guard i > a, let s = String(bytes: b[a..<i], encoding: .utf8), Double(s) != nil else { return nil }
                return .zahl(s)
            }
        }

        mutating func hex4() -> UInt32? {
            guard i + 4 <= b.count, let s = String(bytes: b[i..<i + 4], encoding: .ascii), let n = UInt32(s, radix: 16) else { return nil }
            i += 4
            return n
        }

        mutating func text() -> String? {
            guard i < b.count, b[i] == UInt8(ascii: "\"") else { return nil }
            i += 1
            var out: [UInt8] = []
            while i < b.count {
                let c = b[i]
                i += 1
                if c == UInt8(ascii: "\"") { return String(decoding: out, as: UTF8.self) }
                if c != UInt8(ascii: "\\") { out.append(c); continue }
                guard i < b.count else { return nil }
                let e = b[i]
                i += 1
                switch e {
                case UInt8(ascii: "\""): out.append(0x22)
                case UInt8(ascii: "\\"): out.append(0x5C)
                case UInt8(ascii: "/"): out.append(0x2F)
                case UInt8(ascii: "b"): out.append(0x08)
                case UInt8(ascii: "f"): out.append(0x0C)
                case UInt8(ascii: "n"): out.append(0x0A)
                case UInt8(ascii: "r"): out.append(0x0D)
                case UInt8(ascii: "t"): out.append(0x09)
                case UInt8(ascii: "u"):
                    guard var n = hex4() else { return nil }
                    // Ersatzpaar für Zeichen außerhalb der Grundebene (Emoji).
                    if n >= 0xD800, n < 0xDC00, i + 6 <= b.count, b[i] == 0x5C, b[i + 1] == UInt8(ascii: "u") {
                        i += 2
                        guard let m = hex4() else { return nil }
                        n = 0x10000 + ((n - 0xD800) << 10) + (m - 0xDC00)
                    }
                    out.append(contentsOf: Array(String(Character(Unicode.Scalar(n) ?? "\u{FFFD}")).utf8))
                default: return nil
                }
            }
            return nil
        }
    }

    // MARK: Schreiben

    public func schreiben(_ einzug: Int = 0) -> String {
        let innen = String(repeating: " ", count: einzug + 2)
        let aussen = String(repeating: " ", count: einzug)
        switch self {
        case .null: return "null"
        case .bool(let b): return b ? "true" : "false"
        case .zahl(let z): return z
        case .text(let t): return JWert.zitat(t)
        case .liste(let l):
            if l.isEmpty { return "[]" }
            return "[\n" + l.map { innen + $0.schreiben(einzug + 2) }.joined(separator: ",\n") + "\n" + aussen + "]"
        case .objekt(let o):
            if o.isEmpty { return "{}" }
            return "{\n" + o.map { innen + JWert.zitat($0.k) + ": " + $0.v.schreiben(einzug + 2) }.joined(separator: ",\n") + "\n" + aussen + "}"
        }
    }

    static func zitat(_ s: String) -> String {
        var r = "\""
        for u in s.unicodeScalars {
            switch u {
            case "\"": r += "\\\""
            case "\\": r += "\\\\"
            case "\n": r += "\\n"
            case "\r": r += "\\r"
            case "\t": r += "\\t"
            case "\u{08}": r += "\\b"
            case "\u{0C}": r += "\\f"
            default:
                if u.value < 0x20 { r += String(format: "\\u%04x", u.value) } else { r.unicodeScalars.append(u) }
            }
        }
        return r + "\""
    }

    // MARK: Pfade wie permissions.allow

    public func holen(_ pfad: [String]) -> JWert? {
        guard let k = pfad.first else { return self }
        guard case .objekt(let o) = self, let p = o.first(where: { $0.k == k }) else { return nil }
        return p.v.holen(Array(pfad.dropFirst()))
    }

    // nil entfernt den Schlüssel. Dadurch leer gewordene Eltern verschwinden mit. Neue Schlüssel kommen ans Ende.
    public mutating func setzen(_ pfad: [String], _ w: JWert?) {
        guard let k = pfad.first else { if let w { self = w }; return }
        var o: [JPaar] = []
        if case .objekt(let alt) = self { o = alt } else if w == nil { return }
        let rest = Array(pfad.dropFirst())
        if let i = o.firstIndex(where: { $0.k == k }) {
            var kind = o[i].v
            if rest.isEmpty { if let w { kind = w } else { o.remove(at: i); self = .objekt(o); return } } else { kind.setzen(rest, w) }
            if w == nil, !rest.isEmpty, case .objekt(let leer) = kind, leer.isEmpty { o.remove(at: i) } else { o[i].v = kind }
        } else if let w {
            var kind = JWert.objekt([])
            kind.setzen(rest, w)
            o.append(JPaar(k, rest.isEmpty ? w : kind))
        }
        self = .objekt(o)
    }

    // Gleichheit für den Vergleich mit dem Standard: Zahlen nach Wert, nicht nach Wortlaut.
    public static func gleich(_ a: JWert, _ b: JWert) -> Bool {
        switch (a, b) {
        case (.zahl(let x), .zahl(let y)): return Double(x) == Double(y)
        case (.liste(let x), .liste(let y)): return x.count == y.count && zip(x, y).allSatisfy { gleich($0, $1) }
        case (.objekt(let x), .objekt(let y)):
            return x.count == y.count && x.allSatisfy { p in y.contains { $0.k == p.k && gleich($0.v, p.v) } }
        default: return a == b
        }
    }

    // Aus JSONSerialization (Katalog) übernehmen.
    public static func aus(_ a: Any?) -> JWert? {
        switch a {
        case nil, is NSNull: return nil
        case let n as NSNumber:
            if CFGetTypeID(n) == CFBooleanGetTypeID() { return .bool(n.boolValue) }
            let d = n.doubleValue
            return .zahl(d == d.rounded() && abs(d) < 1e15 ? String(Int64(d)) : String(d))
        case let s as String: return .text(s)
        case let l as [Any]: return .liste(l.compactMap { aus($0) })
        case let o as [String: Any]: return .objekt(o.keys.sorted().compactMap { k in aus(o[k]).map { JPaar(k, $0) } })
        default: return nil
        }
    }

    // MARK: Datei ersetzen

    // Als Datei schreiben, nur wenn sie noch genau `erwartet` enthält (nil: Datei fehlt). false: Datei hat sich geändert, nichts geschrieben.
    // Atomar: Temp-Datei im selben Ordner, dann ersetzen. Dateirechte bleiben.
    public func ersetzen(in u: URL, erwartet: Data?) throws -> Bool {
        let fm = FileManager.default
        let ordner = u.deletingLastPathComponent()
        try fm.createDirectory(at: ordner, withIntermediateDirectories: true)
        guard (try? Data(contentsOf: u)) == erwartet else { return false }
        let alt = try? fm.attributesOfItem(atPath: u.path)
        let tmp = ordner.appendingPathComponent(".\(u.lastPathComponent).\(UUID().uuidString).tmp")
        do {
            try Data((schreiben() + "\n").utf8).write(to: tmp)
            if let rechte = alt?[.posixPermissions] { try? fm.setAttributes([.posixPermissions: rechte], ofItemAtPath: tmp.path) }
            if alt != nil { _ = try fm.replaceItemAt(u, withItemAt: tmp) } else { try fm.moveItem(at: tmp, to: u) }
        } catch {
            try? fm.removeItem(at: tmp)
            throw error
        }
        return true
    }

    // Kurzform für die Anzeige: Text ohne Anführungszeichen, an und aus für Wahrheitswerte.
    public var anzeige: String {
        switch self {
        case .bool(let b): return b ? "an" : "aus"
        case .text(let t): return t
        default: return schreiben()
        }
    }
}
