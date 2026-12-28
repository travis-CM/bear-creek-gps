import Foundation
import Security

// A random key made on this device the first time the app runs, kept in its Keychain (never synced to his other devices).
// The site paired with the first key it saw while pairing was open: his iPhone. Every later device, such as the iPad,
// is let in when he types the 6-digit code that a paired device shows under Devices.
enum DeviceKey {
    private static let account = "gymlog.devicekey"
    static var value: String {
        if let k = read() { return k }
        var bytes = [UInt8](repeating: 0, count: 32)
        _ = SecRandomCopyBytes(kSecRandomDefault, bytes.count, &bytes)
        let k = Data(bytes).base64EncodedString().replacingOccurrences(of: "+", with: "-").replacingOccurrences(of: "/", with: "_").replacingOccurrences(of: "=", with: "")
        save(k)
        return k
    }
    private static func read() -> String? {
        let q: [String: Any] = [kSecClass as String: kSecClassGenericPassword, kSecAttrAccount as String: account, kSecReturnData as String: true]
        var out: AnyObject?
        guard SecItemCopyMatching(q as CFDictionary, &out) == errSecSuccess, let d = out as? Data else { return nil }
        return String(data: d, encoding: .utf8)
    }
    private static func save(_ k: String) {
        let q: [String: Any] = [kSecClass as String: kSecClassGenericPassword, kSecAttrAccount as String: account,
                                kSecValueData as String: Data(k.utf8), kSecAttrAccessible as String: kSecAttrAccessibleAfterFirstUnlock]
        SecItemDelete(q as CFDictionary); SecItemAdd(q as CFDictionary, nil)
    }
}
