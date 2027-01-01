import CryptoKit
import Foundation

enum Digest {
    /// A file name that is safe for any title.
    static func name(for text: String) -> String {
        SHA256.hash(data: Data(text.utf8)).map { String(format: "%02x", $0) }.joined()
    }
}
