// Signs updates. Used by scripts/release.sh, compiled together with Release.swift of the app.
//   key FILE                                      makes the private key if there is none, and prints the public one
//   sign FILE IMAGE VERSION BUILD SYSTEM NOTES    prints the feed
import CryptoKit
import Foundation

func stop(_ text: String) -> Never { FileHandle.standardError.write(Data((text + "\n").utf8)); exit(1) }

let arguments = Array(CommandLine.arguments.dropFirst())
guard arguments.count >= 2 else { stop("usage: key FILE | sign FILE IMAGE VERSION BUILD SYSTEM NOTES") }
let file = URL(filePath: arguments[1])

switch arguments[0] {
case "key":
    if !FileManager.default.fileExists(atPath: file.path) {
        try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        guard FileManager.default.createFile(atPath: file.path, contents: Curve25519.Signing.PrivateKey().rawRepresentation, attributes: [.posixPermissions: 0o600]) else { stop("could not write the key") }
    }
    print(try Curve25519.Signing.PrivateKey(rawRepresentation: Data(contentsOf: file)).publicKey.rawRepresentation.base64EncodedString())
case "sign":
    guard arguments.count == 7, let build = Int(arguments[4]) else { stop("sign needs a key, an image, a version, a build number, a system and notes") }
    let image = URL(filePath: arguments[2]), bytes = try Data(contentsOf: image)
    let release = Release(version: arguments[3], build: build, file: image.lastPathComponent, size: bytes.count,
                          sha256: SHA256.hash(data: bytes).map { String(format: "%02x", $0) }.joined(), minimumSystem: arguments[5], notes: arguments[6])
    let key = try Curve25519.Signing.PrivateKey(rawRepresentation: Data(contentsOf: file))
    print(String(decoding: try JSONEncoder().encode(SignedRelease(release, key: key)), as: UTF8.self))
default: stop("unknown command")
}
