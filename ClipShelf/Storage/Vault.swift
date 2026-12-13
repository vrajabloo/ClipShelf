import CryptoKit
import Foundation
import Security

struct Vault: Sendable {
    let key: SymmetricKey
    static let marker = Data("ClipShelf-v1\0".utf8)
    var fingerprint: String { key.withUnsafeBytes { SHA256.hash(data: Data($0)).map { String(format: "%02x", $0) }.joined() } }

    func seal(_ bytes: Data) throws -> Data {
        guard let combined = try AES.GCM.seal(bytes, using: key).combined else { throw CocoaError(.fileWriteUnknown) }
        return Self.marker + combined
    }

    func open(_ bytes: Data) throws -> Data {
        guard bytes.starts(with: Self.marker) else { throw CocoaError(.fileReadCorruptFile) }
        return try AES.GCM.open(AES.GCM.SealedBox(combined: bytes.dropFirst(Self.marker.count)), using: key)
    }

    func encode(_ value: String) throws -> String { try seal(Data(value.utf8)).base64EncodedString() }
    func decode(_ value: String) throws -> String {
        guard let bytes = Data(base64Encoded: value) else { throw CocoaError(.fileReadCorruptFile) }
        return String(decoding: try open(bytes), as: UTF8.self)
    }

    func secretID(_ hash: String) -> String {
        HMAC<SHA256>.authenticationCode(for: Data(hash.utf8), using: key).map { String(format: "%02x", $0) }.joined()
    }

    static func load(_ account: String, replacing replacement: Data? = nil) throws -> Vault {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: AppInfo.bundleIdentifier + ".vault",
            kSecAttrAccount as String: account
        ]
        var result: CFTypeRef?
        let status = SecItemCopyMatching(query.merging([kSecReturnData as String: true]) { $1 } as CFDictionary, &result)
        if status == errSecSuccess, replacement == nil, let bytes = result as? Data, bytes.count == 32 {
            return Vault(key: SymmetricKey(data: bytes))
        }
        guard status == errSecItemNotFound || (status == errSecSuccess && replacement != nil) else {
            throw NSError(domain: NSOSStatusErrorDomain, code: Int(status))
        }
        let bytes = replacement ?? SymmetricKey(size: .bits256).withUnsafeBytes { Data($0) }
        guard bytes.count == 32 else { throw CocoaError(.fileReadCorruptFile) }
        let changes: [String: Any] = [kSecValueData as String: bytes]
        let saved = status == errSecItemNotFound
            ? SecItemAdd(query.merging(changes) { $1 } as CFDictionary, nil)
            : SecItemUpdate(query as CFDictionary, changes as CFDictionary)
        guard saved == errSecSuccess else { throw NSError(domain: NSOSStatusErrorDomain, code: Int(saved)) }
        return Vault(key: SymmetricKey(data: bytes))
    }
}

extension ClipItem {
    mutating func transform(using vault: Vault, encrypt: Bool) throws {
        let string = encrypt ? vault.encode : vault.decode
        text = try string(text)
        preview = try string(preview)
        searchText = try string(searchText)
        previewRTF = try previewRTF.map(encrypt ? vault.seal : vault.open)
    }
}
