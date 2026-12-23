import Foundation
import LocalAuthentication
import NotebookCore
import Security

/// Keeps the keys of locked notes in this device's keychain, so that a forgotten password can be replaced by whoever
/// can unlock the device: with Face ID, Touch ID, the passcode or the Mac's password.
///
/// It is never used to open notes; that takes the password. The items stay on this device.
public struct NoteKeychain: Sendable {
    public enum Error: LocalizedError, Equatable {
        case cancelled
        /// The device has no passcode, so it can't tell who is asking.
        case noDevicePassword
        case failed(String)

        public var errorDescription: String? {
            switch self {
            case .cancelled: nil
            #if os(macOS)
            case .noDevicePassword: String(localized: "This Mac has no password, so it can’t check that it’s you.")
            #else
            case .noDevicePassword: String(localized: "This device has no passcode, so it can’t check that it’s you. Set one in Settings, or enter the current password.")
            #endif
            case .failed(let message): message
            }
        }
    }

    let service: String

    /// - Parameter service: keeps the Dev build's keys apart from the real ones.
    public init(service: String) { self.service = service }

    private func query(_ id: String) -> [CFString: Any] {
        [kSecClass: kSecClassGenericPassword, kSecAttrService: service, kSecAttrAccount: id]
    }

    /// Keeps a key, if it isn't kept already.
    public func remember(_ key: NoteKeyMaterial) throws {
        guard !contains(key.id) else { return }
        var item = query(key.id)
        item[kSecValueData] = key.data
        item[kSecAttrLabel] = "Tod: locked notes"
        #if os(iOS)
        // The system itself asks for Face ID or the passcode before it hands the key out.
        guard let access = SecAccessControlCreateWithFlags(nil, kSecAttrAccessibleWhenUnlockedThisDeviceOnly, .userPresence, nil) else { return }
        item[kSecAttrAccessControl] = access
        #endif
        let status = SecItemAdd(item as CFDictionary, nil)
        guard status == errSecSuccess || status == errSecDuplicateItem else { throw Self.error(status) }
    }

    /// Whether a key is kept here. Asks nobody anything.
    public func contains(_ id: String) -> Bool {
        var item = query(id)
        item[kSecReturnAttributes] = true
        let context = LAContext()
        context.interactionNotAllowed = true
        item[kSecUseAuthenticationContext] = context
        let status = SecItemCopyMatching(item as CFDictionary, nil)
        return status == errSecSuccess || status == errSecInteractionNotAllowed
    }

    /// Asks who is there, then reads the keys that are kept here.
    public func keys(_ ids: Set<String>, reason: String) async throws -> [NoteKeyMaterial] {
        let context = LAContext()
        do {
            guard try await context.evaluatePolicy(.deviceOwnerAuthentication, localizedReason: reason) else { throw Error.cancelled }
        } catch let error as LAError {
            switch error.code {
            case .userCancel, .appCancel, .systemCancel: throw Error.cancelled
            case .passcodeNotSet: throw Error.noDevicePassword
            default: throw Error.failed(error.localizedDescription)
            }
        }
        return try await read(ids, context: context)
    }

    /// Off the main thread: the system may ask something itself (a Mac's keychain, after the app was updated).
    @concurrent private func read(_ ids: Set<String>, context: LAContext) async throws -> [NoteKeyMaterial] {
        var out: [NoteKeyMaterial] = []
        for id in ids.sorted() {
            var item = query(id)
            item[kSecReturnData] = true
            item[kSecUseAuthenticationContext] = context
            var result: CFTypeRef?
            let status = SecItemCopyMatching(item as CFDictionary, &result)
            if status == errSecItemNotFound { continue }
            guard status == errSecSuccess else { throw Self.error(status) }
            if let data = result as? Data, let key = NoteKeyMaterial(id: id, data: data) { out.append(key) }
        }
        return out
    }

    private static func error(_ status: OSStatus) -> Error {
        status == errSecUserCanceled || status == errSecAuthFailed ? .cancelled
            : .failed(SecCopyErrorMessageString(status, nil) as String? ?? "Keychain error \(status)")
    }
}
