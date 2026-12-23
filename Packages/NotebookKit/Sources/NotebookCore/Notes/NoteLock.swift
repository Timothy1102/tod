import CommonCrypto
import CryptoKit
import Foundation

// Locked notes: their text and attachments are encrypted wherever they are stored, so the sync folder, its
// backup, the index and the version history hold nothing readable.
//
// Notes are encrypted with a random key, and the password only encrypts that key (`NoteKey`). A new password
// therefore rewrites one small file and no note. The title, tags, folder and dates of a locked note stay readable:
// they are what lists show.

/// Why something could not be done with a locked note.
public enum NoteLockError: LocalizedError, Equatable {
    /// The password was not entered yet, or some time ago.
    case locked
    case wrongPassword
    /// The password is right, but this note was locked with an earlier or another one.
    case otherPassword
    case noPassword
    case damaged
    case isTemplate

    public var errorDescription: String? {
        switch self {
        case .locked: String(localized: "The note is locked. Enter the password for locked notes first.")
        case .wrongPassword: String(localized: "The password is not correct.")
        case .otherPassword: String(localized: "This note was locked with a different password.")
        case .noPassword: String(localized: "The password for locked notes is not on this device yet. It arrives with the next sync.")
        case .damaged: String(localized: "The locked note can’t be read: its file is damaged.")
        case .isTemplate: String(localized: "A template can’t be locked, as new notes are made from its text.")
        }
    }
}

/// The key locked notes are encrypted with. It is only ever in memory, in the device's keychain, or encrypted.
public struct NoteKeyMaterial: Sendable, Equatable {
    public let id: String
    let key: SymmetricKey

    public init?(id: String, data: Data) {
        guard data.count == 32 else { return nil }
        self.id = id
        key = SymmetricKey(data: data)
    }

    public static func random(id: String = newRecordID()) -> NoteKeyMaterial {
        NoteKeyMaterial(id: id, data: SymmetricKey(size: .bits256).withUnsafeBytes { Data($0) })!
    }

    public var data: Data { key.withUnsafeBytes { Data($0) } }
}

/// Encrypted bytes that say which key opens them: `TODLOCK1`, the length of the key's ID, the ID, then
/// AES-256-GCM (nonce, text, tag). The part before the ciphertext is authenticated along with it.
public enum SealedData {
    static let magic = Data("TODLOCK1".utf8)

    public static func seal(_ data: Data, with key: NoteKeyMaterial) throws -> Data {
        let id = Data(key.id.utf8)
        guard !id.isEmpty, id.count <= 255 else { throw NoteLockError.damaged }
        let header = magic + [UInt8(id.count)] + id
        guard let sealed = try AES.GCM.seal(data, using: key.key, authenticating: header).combined else { throw NoteLockError.damaged }
        return header + sealed
    }

    /// The key that opens the bytes, or nil if they are not sealed.
    public static func keyID(of data: Data) -> String? { parts(of: data)?.keyID }

    public static func open(_ data: Data, with key: NoteKeyMaterial) throws -> Data {
        guard let parts = parts(of: data) else { throw NoteLockError.damaged }
        guard parts.keyID == key.id else { throw NoteLockError.otherPassword }
        do {
            return try AES.GCM.open(AES.GCM.SealedBox(combined: parts.sealed), using: key.key, authenticating: parts.header)
        } catch {
            throw NoteLockError.damaged
        }
    }

    private static func parts(of data: Data) -> (keyID: String, header: Data, sealed: Data)? {
        guard data.starts(with: magic), data.count > magic.count else { return nil }
        let length = Int(data[data.startIndex + magic.count]), start = data.startIndex + magic.count + 1
        guard length > 0, data.endIndex - start > length,
              let id = String(data: data[start..<(start + length)], encoding: .utf8) else { return nil }
        return (id, Data(data[data.startIndex..<(start + length)]), Data(data[(start + length)...]))
    }
}

/// The body of a locked note: a line for people who open the file in another app, then the sealed text as a code block.
///
/// Whether a note is locked is read from its body and nowhere else, so merging can never pair the mark of
/// one version with the text of another.
public enum LockedText {
    static let prefix = "This note is locked. Open it in Tod to read it.\n\n```tod-locked\n"
    static let suffix = "\n```\n"

    public static func isLocked(_ body: String) -> Bool { body.hasPrefix(prefix) }

    public static func seal(_ text: String, with key: NoteKeyMaterial) throws -> String {
        prefix + (try SealedData.seal(Data(text.utf8), with: key)).base64EncodedString(options: [.lineLength76Characters, .endLineWithLineFeed]) + suffix
    }

    /// The key that opens a locked body.
    public static func keyID(of body: String) -> String? { data(of: body).flatMap(SealedData.keyID) }

    public static func open(_ body: String, with key: NoteKeyMaterial) throws -> String {
        guard let data = data(of: body), let text = String(data: try SealedData.open(data, with: key), encoding: .utf8) else { throw NoteLockError.damaged }
        return text
    }

    private static func data(of body: String) -> Data? {
        guard isLocked(body) else { return nil }
        let rest = body.dropFirst(prefix.count)
        let end = rest.range(of: "\n```")?.lowerBound ?? rest.endIndex
        return Data(base64Encoded: String(rest[..<end]), options: .ignoreUnknownCharacters)
    }
}

extension Note {
    public var isLocked: Bool { LockedText.isLocked(body) }
}

/// A key for locked notes, encrypted with the password (`meta/keys/<id>.json`).
///
/// There is one, unless two devices each set a first password before they had synced. Then both are kept, as
/// notes may be locked with either, and setting a new password brings them together.
public struct NoteKey: NotebookRecord {
    public static let kind = RecordKind.key
    public static let knownKeys = ["id", "lock", "created", "updated", "deleted"]

    public var id: String
    /// How the password opens the key. One value, so that a merge takes all of it from the same side.
    public var lock: FMMap
    public var created: Date
    public var updated: Date
    public var deleted: Date?
    public var extra: FMMap

    /// Rounds of PBKDF2 for a new password: a guess costs that much time too. About a third of a second.
    public static let defaultIterations = 600_000
    /// More would be a damaged file, and minutes of waiting.
    private static let maximumIterations = 20_000_000

    /// Encrypts `material` with the password. Slow on purpose: call it off the main thread.
    public init(_ material: NoteKeyMaterial, password: String, iterations: Int = NoteKey.defaultIterations, now: Date = .now) throws {
        id = material.id
        lock = FMMap()
        created = Timestamp.truncated(now)
        updated = created
        deleted = nil
        extra = FMMap()
        try setPassword(password, for: material, iterations: iterations)
    }

    /// Encrypts the same key with another password. Slow on purpose: call it off the main thread.
    public mutating func setPassword(_ password: String, for material: NoteKeyMaterial, iterations: Int = NoteKey.defaultIterations) throws {
        guard material.id == id else { throw NoteLockError.otherPassword }
        let salt = Data((0..<16).map { _ in UInt8.random(in: .min ... .max) })
        let wrapping = NoteKeyMaterial(id: id, data: try Self.derive(password, salt: salt, iterations: iterations))!
        lock = [
            "kdf": "pbkdf2-sha256", "iterations": .int(iterations), "salt": .string(salt.base64EncodedString()),
            "key": .string(try SealedData.seal(material.data, with: wrapping).base64EncodedString()),
        ]
    }

    /// The key, if the password is right. Slow on purpose: call it off the main thread.
    public func open(password: String) throws -> NoteKeyMaterial {
        let r = FieldReader(fm: lock)
        guard r.string("kdf") == "pbkdf2-sha256", let iterations = lock["iterations"]?.intValue, (1...Self.maximumIterations).contains(iterations),
              let salt = r.string("salt").flatMap({ Data(base64Encoded: $0) }), !salt.isEmpty,
              let sealed = r.string("key").flatMap({ Data(base64Encoded: $0) }), SealedData.keyID(of: sealed) == id else { throw NoteLockError.damaged }
        let wrapping = NoteKeyMaterial(id: id, data: try Self.derive(password, salt: salt, iterations: iterations))!
        guard let data = try? SealedData.open(sealed, with: wrapping) else { throw NoteLockError.wrongPassword }
        guard let material = NoteKeyMaterial(id: id, data: data) else { throw NoteLockError.damaged }
        return material
    }

    private static func derive(_ password: String, salt: Data, iterations: Int) throws -> Data {
        // The same letters whether é was typed as one character or as two.
        let password = Array(password.precomposedStringWithCanonicalMapping.utf8).map { CChar(bitPattern: $0) }
        var out = [UInt8](repeating: 0, count: 32)
        let status = CCKeyDerivationPBKDF(CCPBKDFAlgorithm(kCCPBKDF2), password, password.count, [UInt8](salt), salt.count,
                                          CCPseudoRandomAlgorithm(kCCPRFHmacAlgSHA256), UInt32(iterations), &out, out.count)
        guard status == kCCSuccess else { throw NoteLockError.damaged }
        return Data(out)
    }

    public init(file: RecordFile, fallbackID: String) {
        let r = FieldReader(fm: file.frontMatter)
        id = r.nonEmptyString("id") ?? fallbackID
        lock = file.frontMatter["lock"]?.mapValue ?? FMMap()
        let created = r.timestamp("created") ?? Date(timeIntervalSince1970: 0)
        self.created = created
        updated = r.timestamp("updated") ?? created
        deleted = r.timestamp("deleted")
        extra = Self.unknownKeys(of: file.frontMatter)
    }

    public var file: RecordFile {
        var w = FieldWriter()
        w.set("id", id)
        w.set("lock", .map(lock))
        w.set("created", timestamp: created)
        w.set("updated", timestamp: updated)
        if let deleted { w.set("deleted", timestamp: deleted) }
        return RecordFile(frontMatter: w.finish(extra: extra))
    }
}
