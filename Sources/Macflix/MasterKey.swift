import Foundation
import Security

/// WebKit normally keeps its WebCrypto master key in the login keychain, which makes macOS
/// ask for the keychain password. Supplying the key ourselves (from a private file in
/// Application Support) avoids the keychain entirely.
enum MasterKey {
    static let data: Data = {
        let dir = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("Macflix", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let file = dir.appendingPathComponent("webcrypto.key")
        if let d = try? Data(contentsOf: file), d.count == 16 { return d }
        var bytes = [UInt8](repeating: 0, count: 16)
        _ = SecRandomCopyBytes(kSecRandomDefault, bytes.count, &bytes)
        let d = Data(bytes)
        try? d.write(to: file, options: .atomic)
        try? FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: file.path)
        return d
    }()
}
