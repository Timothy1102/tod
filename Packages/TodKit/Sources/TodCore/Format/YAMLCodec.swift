import Foundation
import Yams

/// Reads YAML front matter (tolerantly, via Yams) and writes it (deterministically, by hand).
///
/// The writer is hand-rolled so the same record always produces the same bytes:
/// file hashes drive change detection in sync, and spurious diffs would look like edits.
public enum YAMLCodec {
    public enum Error: Swift.Error, Equatable {
        case notAMapping
        case invalid(String)
    }

    // MARK: Reading

    public static func parse(_ yaml: String) throws -> FMMap {
        let node: Node?
        do {
            node = try Yams.compose(yaml: yaml)
        } catch {
            throw Error.invalid(String(describing: error))
        }
        guard let node else { return FMMap() }
        guard case .map(let m) = value(from: node) else { throw Error.notAMapping }
        return m
    }

    static func value(from node: Node) -> FMValue {
        if let mapping = node.mapping {
            var m = FMMap()
            for (k, v) in mapping {
                guard let key = k.scalar?.string else { continue }
                m[key] = value(from: v)
            }
            return .map(m)
        }
        if let sequence = node.sequence {
            return .array(sequence.map { value(from: $0) })
        }
        guard let scalar = node.scalar else { return .null }
        let text = scalar.string
        switch Tag.Name(rawValue: node.tag.rawValue) {
        case .null: return .null
        case .bool: return node.bool.map(FMValue.bool) ?? .string(text)
        case .int: return node.int.map(FMValue.int) ?? .string(text)
        case .float: return node.float.map(FMValue.double) ?? .string(text)
        default:
            // Strings and timestamps: keep the exact text; typed layers parse dates themselves.
            return .string(text)
        }
    }

    // MARK: Writing

    public static func emit(_ map: FMMap) -> String {
        var out = ""
        emitMap(map, indent: 0, into: &out)
        return out
    }

    private static func emitMap(_ map: FMMap, indent: Int, into out: inout String) {
        let pad = String(repeating: " ", count: indent)
        for entry in map {
            out += pad + key(entry.key) + ":"
            emitValue(entry.value, indent: indent, into: &out)
        }
    }

    /// Emits the value part after `key:` (starting with a space or newline).
    private static func emitValue(_ value: FMValue, indent: Int, into out: inout String) {
        switch value {
        case .array(let items) where items.allSatisfy(isScalar):
            out += " " + flowArray(items) + "\n"
        case .array(let items):
            out += "\n"
            let pad = String(repeating: " ", count: indent + 2)
            for item in items {
                switch item {
                case .map(let m) where !m.isEmpty:
                    // "- key: value" with the remaining keys aligned under the first.
                    var nested = ""
                    emitMap(m, indent: indent + 4, into: &nested)
                    let firstLineStart = nested.index(nested.startIndex, offsetBy: indent + 4)
                    out += pad + "- " + nested[firstLineStart...]
                default:
                    out += pad + "-"
                    emitValue(item, indent: indent + 2, into: &out)
                }
            }
        case .map(let m) where m.isEmpty:
            out += " {}\n"
        case .map(let m) where m.allSatisfy({ isScalar($0.value) }):
            out += " { " + m.map { key($0.key) + ": " + scalar($0.value) }.joined(separator: ", ") + " }\n"
        case .map(let m):
            out += "\n"
            emitMap(m, indent: indent + 2, into: &out)
        default:
            out += " " + scalar(value) + "\n"
        }
    }

    private static func isScalar(_ v: FMValue) -> Bool {
        switch v {
        case .array, .map: return false
        default: return true
        }
    }

    private static func flowArray(_ items: [FMValue]) -> String {
        "[" + items.map(scalar).joined(separator: ", ") + "]"
    }

    static func scalar(_ v: FMValue) -> String {
        switch v {
        case .null: return "null"
        case .bool(let b): return b ? "true" : "false"
        case .int(let i): return String(i)
        case .double(let d):
            if d.isNaN { return ".nan" }
            if d.isInfinite { return d < 0 ? "-.inf" : ".inf" }
            let s = String(d)
            return s.contains(".") || s.contains("e") ? s : s + ".0"
        case .string(let s): return string(s)
        case .array(let a): return flowArray(a)
        case .map(let m): return "{ " + m.map { key($0.key) + ": " + scalar($0.value) }.joined(separator: ", ") + " }"
        }
    }

    private static func key(_ k: String) -> String {
        isPlainSafe(k) ? k : quoted(k)
    }

    static func string(_ s: String) -> String {
        isPlainSafe(s) ? s : quoted(s)
    }

    private static let reserved: Set<String> = [
        "null", "~", "true", "false", "yes", "no", "on", "off", "y", "n",
    ]

    private static let plainChars = CharacterSet.alphanumerics
        .union(CharacterSet(charactersIn: " _-./:+()'"))

    private static var datePattern: Regex<(Substring, Substring?, Substring?, Substring?, Substring?)> { /^\d{4}-\d{2}-\d{2}(T\d{2}:\d{2}(:\d{2})?(\.\d+)?(Z|[+-]\d{2}:?\d{2})?)?$/ }
    private static var uuidPattern: Regex<Substring> { /^[0-9A-Fa-f]{8}-[0-9A-Fa-f]{4}-[0-9A-Fa-f]{4}-[0-9A-Fa-f]{4}-[0-9A-Fa-f]{12}$/ }

    /// Conservative: only strings that YAML would certainly read back as the same string.
    static func isPlainSafe(_ s: String) -> Bool {
        guard let first = s.unicodeScalars.first, let last = s.unicodeScalars.last else { return false }
        if reserved.contains(s.lowercased()) { return false }
        if first == " " || last == " " || last == ":" { return false }
        if !s.unicodeScalars.allSatisfy({ plainChars.contains($0) && $0.isASCII || ($0.properties.isAlphabetic && !$0.isASCII) }) {
            return false
        }
        if s.contains(": ") || s.contains(" #") || s.hasPrefix("-") || s.hasPrefix("'") || s.hasPrefix(".") || s.hasPrefix(":") {
            return false
        }
        if CharacterSet.decimalDigits.contains(first) || first == "+" {
            // Dates/times and UUIDs are fine as plain text (we read them back as their exact text).
            return s.wholeMatch(of: datePattern) != nil || s.wholeMatch(of: uuidPattern) != nil
        }
        if Double(s) != nil { return false } // e.g. "inf", "nan"
        return true
    }

    static func quoted(_ s: String) -> String {
        var out = "\""
        for u in s.unicodeScalars {
            switch u {
            case "\"": out += "\\\""
            case "\\": out += "\\\\"
            case "\n": out += "\\n"
            case "\r": out += "\\r"
            case "\t": out += "\\t"
            default:
                if u.value < 0x20 || (0x7F...0x9F).contains(u.value) {
                    out += String(format: "\\x%02X", u.value)
                } else if [0x2028, 0x2029, 0xFEFF, 0xFFFE, 0xFFFF].contains(u.value) {
                    // YAML reads the first two as line breaks and may refuse the others.
                    out += String(format: "\\u%04X", u.value)
                } else {
                    out.unicodeScalars.append(u)
                }
            }
        }
        return out + "\""
    }
}
