import CryptoKit
import Foundation

/// The kinds of record stored in the sync folder, and where each lives.
public enum RecordKind: String, Sendable, Hashable, CaseIterable, Codable {
    case note, todo, project, folder, area, filter
    /// A horizontal band of the todo boards.
    case section
    /// One record, `meta/settings.json`.
    case settings
    /// What the password for locked notes opens (`NoteKey`).
    case key

    /// Directory relative to the sync folder root.
    public var directory: String {
        switch self {
        case .note: "notes"
        case .todo: "todos"
        case .project: "projects"
        case .folder: "meta/folders"
        case .area: "meta/areas"
        case .filter: "meta/filters"
        case .section: "meta/sections"
        case .settings: "meta"
        case .key: "meta/keys"
        }
    }

    public var fileExtension: String {
        switch self {
        case .note, .todo, .project: "md"
        case .folder, .area, .filter, .section, .settings, .key: "json"
        }
    }

    public var usesFrontMatter: Bool { fileExtension == "md" }
}

/// Identifies one record file: `todos/<id>.md`.
public struct RecordPath: Sendable, Hashable, Comparable, Codable, CustomStringConvertible {
    public var kind: RecordKind
    public var id: String

    public init(_ kind: RecordKind, _ id: String) {
        self.kind = kind
        self.id = id
    }

    public var fileName: String { "\(id).\(kind.fileExtension)" }
    public var relativePath: String { "\(kind.directory)/\(fileName)" }
    public var description: String { relativePath }

    public static func < (a: RecordPath, b: RecordPath) -> Bool { a.relativePath < b.relativePath }
}

/// A record as it exists on disk: front matter plus (for Markdown records) a body.
public struct RecordFile: Sendable, Hashable {
    public var frontMatter: FMMap
    public var body: String

    public init(frontMatter: FMMap = FMMap(), body: String = "") {
        self.frontMatter = frontMatter
        self.body = body
    }

    public subscript(key: String) -> FMValue? {
        get { frontMatter[key] }
        set { frontMatter[key] = newValue }
    }

    public var updated: Date? { frontMatter["updated"]?.stringValue.flatMap(Timestamp.parse) }
    public var deleted: Date? { frontMatter["deleted"]?.stringValue.flatMap(Timestamp.parse) }
}

/// Converts `RecordFile` ↔ bytes for a given kind.
public enum RecordCodec {
    public enum Error: Swift.Error, Equatable {
        case notUTF8
        case unterminatedFrontMatter
        case frontMatter(String)
    }

    public static func encode(_ file: RecordFile, kind: RecordKind) -> Data {
        Data(encodeString(file, kind: kind).utf8)
    }

    public static func encodeString(_ file: RecordFile, kind: RecordKind) -> String {
        if kind.usesFrontMatter {
            return "---\n" + YAMLCodec.emit(file.frontMatter) + "---\n" + file.body
        }
        return JSONCodec.emit(file.frontMatter)
    }

    public static func decode(_ data: Data, kind: RecordKind) throws -> RecordFile {
        if !kind.usesFrontMatter {
            do {
                return RecordFile(frontMatter: try JSONCodec.parse(data))
            } catch {
                throw Error.frontMatter(String(describing: error))
            }
        }
        guard var text = String(data: data, encoding: .utf8) else { throw Error.notUTF8 }
        if text.hasPrefix("\u{FEFF}") { text.removeFirst() }
        return try decodeMarkdown(text)
    }

    /// Splits `---\n<yaml>\n---\n<body>`. A file without front matter is all body.
    public static func decodeMarkdown(_ text: String) throws -> RecordFile {
        let normalized = text.contains("\r\n") ? text.replacingOccurrences(of: "\r\n", with: "\n") : text
        guard normalized.hasPrefix("---\n") || normalized == "---" else {
            return RecordFile(body: normalized)
        }
        let afterOpen = normalized.index(normalized.startIndex, offsetBy: 4, limitedBy: normalized.endIndex) ?? normalized.endIndex
        var lineStart = afterOpen
        while lineStart < normalized.endIndex {
            let lineEnd = normalized[lineStart...].firstIndex(of: "\n") ?? normalized.endIndex
            let line = normalized[lineStart..<lineEnd]
            if line == "---" || line == "..." {
                let yaml = String(normalized[afterOpen..<lineStart])
                let bodyStart = lineEnd < normalized.endIndex ? normalized.index(after: lineEnd) : lineEnd
                let fm: FMMap
                do { fm = try YAMLCodec.parse(yaml) } catch { throw Error.frontMatter(String(describing: error)) }
                return RecordFile(frontMatter: fm, body: String(normalized[bodyStart...]))
            }
            lineStart = lineEnd < normalized.endIndex ? normalized.index(after: lineEnd) : lineEnd
        }
        throw Error.unterminatedFrontMatter
    }
}

public enum ContentHash {
    /// Hex SHA-256 of the bytes.
    public static func of(_ data: Data) -> String {
        SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
    }
}
