import Core
import Foundation
import Security

/// Puts the app from a disk image in the place of an installed one.
struct Installer: Sendable {
    /// The app to replace.
    let app: URL
    let identifier: String

    /// The old app stays untouched until the new one lies next to it, complete and checked.
    @concurrent
    func install(_ image: URL, of release: Release) async throws {
        let files = FileManager.default
        guard app.pathExtension == "app", files.isWritableFile(atPath: app.deletingLastPathComponent().path(percentEncoded: false)),
              files.isWritableFile(atPath: app.path(percentEncoded: false)) else { throw UpdateError.notReplaceable }
        let mount = image.deletingLastPathComponent().appending(path: "image")
        try run("/usr/sbin/diskutil", ["image", "attach", "--readOnly", "--nobrowse", "--mountPoint", mount.path(percentEncoded: false), image.path(percentEncoded: false)])
        defer { try? run("/usr/sbin/diskutil", ["eject", mount.path(percentEncoded: false)]) }
        // On the same disk as the app, so that the exchange itself is one step.
        let nearby: URL
        do { nearby = try files.url(for: .itemReplacementDirectory, in: .userDomainMask, appropriateFor: app, create: true) } catch { throw UpdateError.notReplaceable }
        defer { try? files.removeItem(at: nearby) }
        guard let source = try files.contentsOfDirectory(at: mount, includingPropertiesForKeys: nil).first(where: { $0.pathExtension == "app" }) else { throw UpdateError.damaged }
        let new = nearby.appending(path: app.lastPathComponent)
        try files.copyItem(at: source, to: new)
        // The copy is checked and not the image, because the copy is what will run.
        try check(new, is: release)
        do { _ = try files.replaceItemAt(app, withItemAt: new, options: .usingNewMetadataOnly) } catch {
            Log.updates.error("replacing the app failed: \((error as NSError).domain, privacy: .public) \((error as NSError).code)")
            throw UpdateError.notReplaceable
        }
    }

    private func check(_ new: URL, is release: Release) throws {
        let data = try Data(contentsOf: new.appending(path: "Contents/Info.plist"))
        guard let info = try PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any],
              info["CFBundleIdentifier"] as? String == identifier, info["CFBundleVersion"] as? String == String(release.build),
              info["CFBundleShortVersionString"] as? String == release.version else { throw UpdateError.notGenuine }
        guard let code = Self.code(new) else { throw UpdateError.damaged }
        let flags = SecCSFlags(rawValue: kSecCSCheckAllArchitectures | kSecCSCheckNestedCode | kSecCSStrictValidate)
        guard SecStaticCodeCheckValidity(code, flags, nil) == errSecSuccess else { throw UpdateError.damaged }
        // Once the app is signed by a developer team, only that team can replace it.
        if let team = Self.team(app), Self.team(new) != team { throw UpdateError.notGenuine }
    }

    private static func code(_ url: URL) -> SecStaticCode? {
        var code: SecStaticCode?
        return SecStaticCodeCreateWithPath(url as CFURL, [], &code) == errSecSuccess ? code : nil
    }

    private static func signing(_ url: URL) -> [String: Any]? {
        var info: CFDictionary?
        guard let code = code(url), SecCodeCopySigningInformation(code, SecCSFlags(rawValue: kSecCSSigningInformation), &info) == errSecSuccess else { return nil }
        return info as? [String: Any]
    }

    /// The developer team that signed the app, or nil for a local signature.
    static func team(_ url: URL) -> String? { signing(url)?[kSecCodeInfoTeamIdentifier as String] as? String }

    /// True if a certificate signed the app, Apple's or our own. Xcode's local signature has none.
    static func hasCertificate(_ url: URL) -> Bool { (signing(url)?[kSecCodeInfoCertificates as String] as? [Any])?.isEmpty == false }

    private func run(_ tool: String, _ arguments: [String]) throws {
        let process = Process()
        (process.executableURL, process.arguments) = (URL(filePath: tool), arguments)
        (process.standardInput, process.standardOutput, process.standardError) = (FileHandle.nullDevice, FileHandle.nullDevice, FileHandle.nullDevice)
        try process.run()
        process.waitUntilExit()
        guard process.terminationStatus == 0 else {
            Log.updates.error("\(tool, privacy: .public) \(arguments[0], privacy: .public) ended with \(process.terminationStatus)")
            throw UpdateError.damaged
        }
    }

    /// Opens the app again as soon as this process has ended. The new one learns from which version it comes.
    func reopen(updatedFrom version: String) throws {
        let process = Process()
        process.executableURL = URL(filePath: "/bin/sh")
        // Gives up after 30 s, in case quitting is held up.
        process.arguments = ["-c", """
            n=0; while kill -0 "$1" 2>/dev/null; do n=$((n+1)); [ $n -gt 300 ] && exit 1; sleep 0.1; done
            exec /usr/bin/open "$2" --args -\(UpdateStore.updatedFromKey) "$3"
            """, "notchstage-update", String(getpid()), app.path(percentEncoded: false), version]
        (process.standardInput, process.standardOutput, process.standardError) = (FileHandle.nullDevice, FileHandle.nullDevice, FileHandle.nullDevice)
        try process.run()
    }
}
