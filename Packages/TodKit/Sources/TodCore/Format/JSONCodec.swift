import Foundation

/// JSON for the small metadata records (folders, areas, settings).
/// Written by hand so output is deterministic and keeps key order.
public enum JSONCodec {
    public enum Error: Swift.Error { case notAnObject }

    public static func parse(_ data: Data) throws -> FMMap {
        let object = try JSONSerialization.jsonObject(with: data, options: [.fragmentsAllowed])
        guard case .map(let m) = value(from: object) else { throw Error.notAnObject }
        return m
    }

    static func value(from object: Any) -> FMValue {
        switch object {
        case let d as [String: Any]:
            // JSONSerialization loses key order; sort for determinism.
            return .map(FMMap(d.keys.sorted().map { ($0, value(from: d[$0]!)) }))
        case let a as [Any]:
            return .array(a.map(value(from:)))
        case let s as String:
            return .string(s)
        case let n as NSNumber:
            if CFGetTypeID(n) == CFBooleanGetTypeID() { return .bool(n.boolValue) }
            if CFNumberIsFloatType(n) { return .double(n.doubleValue) }
            return .int(n.intValue)
        default:
            return .null
        }
    }

    public static func emit(_ map: FMMap) -> String {
        var out = ""
        emit(.map(map), indent: 0, into: &out)
        return out + "\n"
    }

    private static func emit(_ v: FMValue, indent: Int, into out: inout String) {
        let pad = String(repeating: "  ", count: indent + 1)
        let closePad = String(repeating: "  ", count: indent)
        switch v {
        case .null: out += "null"
        case .bool(let b): out += b ? "true" : "false"
        case .int(let i): out += String(i)
        case .double(let d): out += d.isFinite ? String(d) : "null"
        case .string(let s): out += string(s)
        case .array(let a):
            if a.isEmpty { out += "[]"; return }
            out += "[\n"
            for (i, item) in a.enumerated() {
                out += pad
                emit(item, indent: indent + 1, into: &out)
                out += i < a.count - 1 ? ",\n" : "\n"
            }
            out += closePad + "]"
        case .map(let m):
            if m.isEmpty { out += "{}"; return }
            out += "{\n"
            for (i, e) in m.entries.enumerated() {
                out += pad + string(e.key) + ": "
                emit(e.value, indent: indent + 1, into: &out)
                out += i < m.count - 1 ? ",\n" : "\n"
            }
            out += closePad + "}"
        }
    }

    private static func string(_ s: String) -> String {
        var out = "\""
        for u in s.unicodeScalars {
            switch u {
            case "\"": out += "\\\""
            case "\\": out += "\\\\"
            case "\n": out += "\\n"
            case "\r": out += "\\r"
            case "\t": out += "\\t"
            default:
                if u.value < 0x20 { out += String(format: "\\u%04x", u.value) } else { out.unicodeScalars.append(u) }
            }
        }
        return out + "\""
    }
}
