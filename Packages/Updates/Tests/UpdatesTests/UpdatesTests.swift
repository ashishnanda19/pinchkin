import CryptoKit
import Foundation
import Testing
@testable import Updates

/// A small signed app in one folder and a feed in another, both real files.
private struct Place {
    let folder = FileManager.default.temporaryDirectory.appending(path: "updates-test-\(UUID().uuidString)")
    let key = Curve25519.Signing.PrivateKey()
    let identifier = "local.updates.test"
    var app: URL { folder.appending(path: "Installed/Sample.app") }
    var feedFolder: URL { folder.appending(path: "Feed") }
    var feed: UpdateFeed { UpdateFeed(url: feedFolder.appending(path: "update.json"), key: key.publicKey) }

    init() throws {
        try FileManager.default.createDirectory(at: feedFolder, withIntermediateDirectories: true)
        try makeApp(at: app, version: "1.0", build: 1)
    }

    func run(_ tool: String, _ arguments: String...) throws {
        let process = Process()
        (process.executableURL, process.arguments) = (URL(filePath: tool), arguments)
        (process.standardOutput, process.standardError) = (FileHandle.nullDevice, FileHandle.nullDevice)
        try process.run()
        process.waitUntilExit()
        try #require(process.terminationStatus == 0, "\(tool) \(arguments)")
    }

    func makeApp(at url: URL, version: String, build: Int, identifier: String? = nil) throws {
        try FileManager.default.createDirectory(at: url.appending(path: "Contents/MacOS"), withIntermediateDirectories: true)
        let info: [String: Any] = ["CFBundleIdentifier": identifier ?? self.identifier, "CFBundleExecutable": "Sample", "CFBundlePackageType": "APPL",
                                   "CFBundleShortVersionString": version, "CFBundleVersion": String(build)]
        try PropertyListSerialization.data(fromPropertyList: info, format: .xml, options: 0).write(to: url.appending(path: "Contents/Info.plist"))
        try FileManager.default.copyItem(at: URL(filePath: "/usr/bin/true"), to: url.appending(path: "Contents/MacOS/Sample"))
        try run("/usr/bin/codesign", "--force", "--sign", "-", url.path)
    }

    /// Packs an app and publishes it. `change` can spoil the app after it was signed.
    /// Not on the main thread, so the tests do not wait for each other.
    @concurrent func publish(version: String = "2.0", build: Int = 2, identifier: String? = nil, claims: Int? = nil, signedWith other: Curve25519.Signing.PrivateKey? = nil,
                 system: String = "27.0", change: @Sendable (URL) throws -> Void = { _ in }) async throws {
        let source = folder.appending(path: "source-\(UUID().uuidString)"), image = feedFolder.appending(path: "Sample.dmg")
        let new = source.appending(path: "Sample.app")
        try makeApp(at: new, version: version, build: build, identifier: identifier)
        try change(new)
        try run("/usr/sbin/diskutil", "image", "create", "from", source.path, image.path)
        let bytes = try Data(contentsOf: image)
        let release = Release(version: version, build: claims ?? build, file: "Sample.dmg", size: bytes.count,
                              sha256: SHA256.hash(data: bytes).map { String(format: "%02x", $0) }.joined(), minimumSystem: system, notes: "One\nTwo")
        try JSONEncoder().encode(SignedRelease(release, key: other ?? key)).write(to: feed.url)
    }

    var installedVersion: String? {
        get throws {
            let data = try Data(contentsOf: app.appending(path: "Contents/Info.plist"))
            return (try PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any])?["CFBundleShortVersionString"] as? String
        }
    }

    func remove() { try? FileManager.default.removeItem(at: folder) }
}

@MainActor
@Suite struct UpdatesTests {
    private func store(_ place: Place, build: Int = 1, quit: @escaping () -> Void = {}) -> UpdateStore {
        UpdateStore(feed: place.feed, build: build, version: "1.0", app: place.app, identifier: place.identifier, quit: quit)
    }

    @Test func saysWhenNothingIsPublished() async throws {
        let place = try Place(); defer { place.remove() }
        let updates = store(place)
        updates.check()
        #expect(updates.isBusy)
        await updates.finish()
        #expect(updates.state == .failed(.nothingPublished))
    }

    @Test func offersOnlyANewerVersion() async throws {
        let place = try Place(); defer { place.remove() }
        try await place.publish()
        for (build, isNew) in [(1, true), (2, false), (3, false)] {
            let updates = store(place, build: build)
            updates.check()
            await updates.finish()
            if case .available(let release) = updates.state { #expect(isNew && release.version == "2.0") } else { #expect(!isNew && updates.state == .upToDate) }
        }
    }

    @Test func refusesAFeedThatIsNotOurs() async throws {
        let place = try Place(); defer { place.remove() }
        try await place.publish(signedWith: .init())
        let updates = store(place)
        updates.check()
        await updates.finish()
        #expect(updates.state == .failed(.notGenuine))
        try Data("<html>".utf8).write(to: place.feed.url)
        updates.check()
        await updates.finish()
        #expect(updates.state == .failed(.notGenuine))
    }

    @Test func refusesNamesThatLeaveTheFolder() throws {
        let key = Curve25519.Signing.PrivateKey()
        for name in ["../x.dmg", "a/b.dmg", ".hidden", ""] {
            let signed = try SignedRelease(Release(version: "2", build: 2, file: name, size: 1, sha256: "", minimumSystem: "27.0", notes: ""), key: key)
            #expect(throws: UpdateError.notGenuine) { try signed.opened(with: key.publicKey) }
        }
    }

    @Test func comparesTheSystem() {
        func runs(_ minimum: String) -> Bool {
            Release(version: "2", build: 2, file: "a", size: 1, sha256: "", minimumSystem: minimum, notes: "").runs(on: .init(majorVersion: 27, minorVersion: 2, patchVersion: 1))
        }
        #expect(runs("27.0") && runs("27.2") && runs("27") && runs("26.9"))
        #expect(!runs("27.3") && !runs("28.0") && !runs("new"))
    }

    @Test func replacesTheAppAndQuits() async throws {
        let place = try Place(); defer { place.remove() }
        try await place.publish()
        // The real step after this opens the app, which this test cannot do with its own process.
        let updates = store(place)
        updates.check()
        await updates.finish()
        guard case .available(let release) = updates.state else { Issue.record("\(updates.state)"); return }
        let work = place.folder.appending(path: "work")
        try FileManager.default.createDirectory(at: work, withIntermediateDirectories: true)
        let image = try await place.feed.download(release, into: work) { _ in }
        try await Installer(app: place.app, identifier: place.identifier).install(image, of: release)
        #expect(try place.installedVersion == "2.0")
        try place.run("/usr/bin/codesign", "--verify", "--strict", place.app.path)
        #expect(try FileManager.default.contentsOfDirectory(atPath: place.app.deletingLastPathComponent().path) == ["Sample.app"])
        #expect(!FileManager.default.fileExists(atPath: work.appending(path: "image/Sample.app").path), "the image is still open")
    }

    /// Only an app signed with a certificate keeps its permissions after an update.
    @Test func tellsALocalSignatureFromACertificate() async throws {
        let place = try Place(); defer { place.remove() }
        #expect(!Installer.hasCertificate(place.app) && Installer.team(place.app) == nil)
        #expect(Installer.hasCertificate(URL(filePath: "/System/Applications/Calculator.app")))
    }

    enum Fault: CaseIterable { case changedImage, otherApp, wrongBuild, changedProgram, lockedFolder }

    /// Whatever is wrong, the installed app stays as it was and the app does not quit.
    @Test(arguments: Fault.allCases) func keepsTheOldAppWhen(_ fault: Fault) async throws {
        let place = try Place(); defer { place.remove() }
        let expected: UpdateError
        switch fault {
        case .changedImage:
            try await place.publish()
            let image = place.feedFolder.appending(path: "Sample.dmg")
            var bytes = try Data(contentsOf: image)
            bytes[bytes.count / 2] ^= 1
            try bytes.write(to: image)
            expected = .damaged
        case .otherApp:
            try await place.publish(identifier: "local.other")
            expected = .notGenuine
        case .wrongBuild:
            try await place.publish(claims: 9)
            expected = .notGenuine
        case .changedProgram:
            try await place.publish { try Data("changed".utf8).write(to: $0.appending(path: "Contents/MacOS/Sample")) }
            expected = .damaged
        case .lockedFolder:
            try await place.publish()
            try FileManager.default.setAttributes([.posixPermissions: 0o500], ofItemAtPath: place.app.deletingLastPathComponent().path)
            expected = .notReplaceable
        }
        defer { try? FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: place.app.deletingLastPathComponent().path) }
        var hasQuit = false
        let updates = store(place) { hasQuit = true }
        updates.check()
        await updates.finish()
        updates.install()
        await updates.finish()
        #expect(updates.state == .failed(expected))
        #expect(try place.installedVersion == "1.0")
        #expect(!hasQuit)
    }

    @Test func aNewerSystemIsNamed() async throws {
        let place = try Place(); defer { place.remove() }
        try await place.publish(system: "99.0")
        let updates = store(place)
        updates.check()
        await updates.finish()
        #expect(updates.state == .failed(.needsNewerSystem("99.0")))
    }
}
