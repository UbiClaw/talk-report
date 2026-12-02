import CryptoKit
import Foundation
import Security

func fail(_ message: String) -> Never {
    fputs(message + "\n", stderr)
    exit(1)
}

let arguments = CommandLine.arguments
let initializing = arguments.count == 3 && arguments[1] == "initialize"
guard initializing || (arguments.count == 4 && arguments[1] == "export") else {
    fail("Usage: swift scripts/update-key.swift initialize PUBLIC_KEY | export PUBLIC_KEY TEMP_KEY")
}
let publicURL = URL(fileURLWithPath: arguments[2])
let environment = ProcessInfo.processInfo.environment
let service = "io.github.hoonably.talk-report.sparkle-update-key"
let query: [String: Any] = [
    kSecClass as String: kSecClassGenericPassword,
    kSecAttrService as String: service,
    kSecAttrAccount as String: "release"
]

let key: Curve25519.Signing.PrivateKey
if !initializing, let path = environment["TALK_REPORT_SPARKLE_KEY_FILE"], !path.isEmpty {
    let encoded = try String(contentsOfFile: path, encoding: .utf8).trimmingCharacters(in: .whitespacesAndNewlines)
    guard let bytes = Data(base64Encoded: encoded), bytes.count == 32 else { fail("Invalid update key encoding") }
    key = try Curve25519.Signing.PrivateKey(rawRepresentation: bytes)
} else {
    var login: SecKeychain?
    let path = FileManager.default.homeDirectoryForCurrentUser
        .appendingPathComponent("Library/Keychains/login.keychain-db").path
    guard SecKeychainOpen(path, &login) == errSecSuccess, let login else { fail("Open the login Keychain first") }
    var search = query
    search[kSecMatchSearchList as String] = [login]
    search[kSecReturnData as String] = true
    var match: CFTypeRef?
    let result = SecItemCopyMatching(search as CFDictionary, &match)
    if result == errSecSuccess, let bytes = match as? Data {
        key = try Curve25519.Signing.PrivateKey(rawRepresentation: bytes)
    } else if result == errSecItemNotFound, initializing, !FileManager.default.fileExists(atPath: publicURL.path) {
        key = Curve25519.Signing.PrivateKey()
        var item = query
        item[kSecUseKeychain as String] = login
        item[kSecValueData as String] = key.rawRepresentation
        let saved = SecItemAdd(item as CFDictionary, nil)
        guard saved == errSecSuccess else { fail("Could not store the update key (Keychain status \(saved))") }
    } else {
        fail("Restore the existing Talk Report update key (Keychain status \(result))")
    }
}

let publicKey = key.publicKey.rawRepresentation.base64EncodedString()
if initializing && !FileManager.default.fileExists(atPath: publicURL.path) {
    try (publicKey + "\n").write(to: publicURL, atomically: true, encoding: .utf8)
}
guard try String(contentsOf: publicURL, encoding: .utf8).trimmingCharacters(in: .whitespacesAndNewlines) == publicKey else {
    fail("The update key does not match the pinned public key")
}
if !initializing {
    let destination = arguments[3]
    let descriptor = open(destination, O_WRONLY | O_CREAT | O_EXCL, S_IRUSR | S_IWUSR)
    guard descriptor >= 0 else { fail("Could not create the temporary key file") }
    let file = FileHandle(fileDescriptor: descriptor, closeOnDealloc: true)
    try file.write(contentsOf: Data(key.rawRepresentation.base64EncodedString().utf8))
    try file.close()
}
