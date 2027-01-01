import CryptoKit
import Foundation

/// One published version.
public struct Release: Codable, Equatable, Sendable {
    public let version: String
    /// Decides which of two versions is newer.
    public let build: Int
    /// Name of the disk image, next to the feed.
    public let file: String
    public let size: Int
    /// Hexadecimal.
    public let sha256: String
    /// The oldest macOS it runs on, such as "27.0".
    public let minimumSystem: String
    /// What is new, one point per line.
    public let notes: String

    public init(version: String, build: Int, file: String, size: Int, sha256: String, minimumSystem: String, notes: String) {
        (self.version, self.build, self.file, self.size, self.sha256, self.minimumSystem, self.notes) = (version, build, file, size, sha256, minimumSystem, notes)
    }

    func runs(on system: OperatingSystemVersion) -> Bool {
        let wanted = minimumSystem.split(separator: ".").map { Int($0) ?? .max } + [0, 0]
        return (wanted[0], wanted[1]) <= (system.majorVersion, system.minorVersion)
    }
}

/// What the feed holds: a release and its signature. The release stays in the exact bytes that were signed.
public struct SignedRelease: Codable, Sendable {
    let release: Data
    let signature: Data

    public init(_ release: Release, key: Curve25519.Signing.PrivateKey) throws {
        self.release = try JSONEncoder().encode(release)
        signature = try key.signature(for: self.release)
    }

    /// Throws unless the release was signed with our key and names a plain file.
    public func opened(with key: Curve25519.Signing.PublicKey) throws -> Release {
        guard key.isValidSignature(signature, for: release) else { throw UpdateError.notGenuine }
        let release = try JSONDecoder().decode(Release.self, from: release)
        guard !release.file.isEmpty, !release.file.contains("/"), !release.file.hasPrefix(".") else { throw UpdateError.notGenuine }
        return release
    }
}

public enum UpdateError: Error, Equatable {
    case nothingPublished
    case unreachable
    /// Not signed with our key, or not our app.
    case notGenuine
    /// The download is not the file that was published.
    case damaged
    case needsNewerSystem(String)
    /// The app cannot be replaced where it is.
    case notReplaceable
    case failed(String)
}
