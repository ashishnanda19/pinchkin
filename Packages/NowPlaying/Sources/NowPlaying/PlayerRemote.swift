import AppKit
import Core
import CoreServices

/// Controls one particular player, whichever app macOS treats as the active one.
public protocol PlayerRemote: Sendable {
    /// Whether the user lets this app control the player. With `asking`, macOS may show its question, and this returns after the answer.
    func access(to player: Player, asking: Bool) async -> PlayerAccess
    func send(_ command: PlaybackCommand, to player: Player) async throws
    func seek(to seconds: TimeInterval, in player: Player) async throws
}

public enum PlayerAccess: Sendable { case allowed, undecided, refused, notRunning }

/// Uses the scripting commands that Music and Spotify offer to other apps. The codes are from their own scripting
/// definitions, printed with `sdef`. macOS asks the user once for each player.
public struct AppleEventRemote: PlayerRemote {
    /// Sending waits for the player and the question waits for the user, so both stay off Swift's threads.
    private static let queue = DispatchQueue(label: "player-remote", qos: .userInitiated)
    private static let questions = DispatchQueue(label: "player-remote-questions", qos: .userInitiated)

    public init() {}

    public func access(to player: Player, asking: Bool) async -> PlayerAccess {
        await withCheckedContinuation { continuation in
            Self.questions.async {
                guard let target = Self.address(of: player) else { return continuation.resume(returning: .notRunning) }
                let answer = AEDeterminePermissionToAutomateTarget(target.aeDesc, typeWildCard, typeWildCard, asking)
                let access: PlayerAccess = switch Int(answer) {
                case Int(noErr): .allowed
                case Int(errAEEventNotPermitted): .refused
                case Int(procNotFound): .notRunning
                default: .undecided
                }
                continuation.resume(returning: access)
            }
        }
    }

    public func send(_ command: PlaybackCommand, to player: Player) async throws {
        try await deliver(to: player) { Self.event(for: command, player: player, target: $0) }
    }

    public func seek(to seconds: TimeInterval, in player: Player) async throws {
        try await deliver(to: player) { Self.seekEvent(to: seconds, target: $0) }
    }

    private func deliver(to player: Player, _ event: @escaping @Sendable (NSAppleEventDescriptor) -> NSAppleEventDescriptor) async throws {
        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, any Error>) in
            Self.queue.async {
                continuation.resume(with: Result {
                    guard let target = Self.address(of: player) else { throw AdapterError.notAvailable }
                    let reply = try event(target).sendEvent(options: [.waitForReply, .neverInteract], timeout: 5)
                    // The player's own refusal comes inside the reply.
                    if let problem = reply.paramDescriptor(forKeyword: AEKeyword(keyErrorNumber))?.int32Value, problem != 0 {
                        throw NSError(domain: NSOSStatusErrorDomain, code: Int(problem))
                    }
                })
            }
        }
    }

    /// By process, so that a player that has quit is not opened again.
    private static func address(of player: Player) -> NSAppleEventDescriptor? {
        NSRunningApplication.runningApplications(withBundleIdentifier: player.rawValue).first.map { NSAppleEventDescriptor(processIdentifier: $0.processIdentifier) }
    }

    static func event(for command: PlaybackCommand, player: Player, target: NSAppleEventDescriptor) -> NSAppleEventDescriptor {
        let id = switch command {
        case .play: "Play"
        case .pause: "Paus"
        case .togglePlayPause: "PlPs"
        case .next: "Next"
        // "back track": to the start of the song, or to the one before when already there, like the button in Music.
        case .previous: player == .music ? "Back" : "Prev"
        }
        let suite = player == .music ? "hook" : "spfy"
        return NSAppleEventDescriptor(eventClass: code(suite), eventID: code(id), targetDescriptor: target,
                                      returnID: AEReturnID(kAutoGenerateReturnID), transactionID: AETransactionID(kAnyTransactionID))
    }

    /// `set player position to seconds`. Both players use the same code for it.
    static func seekEvent(to seconds: TimeInterval, target: NSAppleEventDescriptor) -> NSAppleEventDescriptor {
        let event = NSAppleEventDescriptor(eventClass: AEEventClass(kAECoreSuite), eventID: AEEventID(kAESetData), targetDescriptor: target,
                                           returnID: AEReturnID(kAutoGenerateReturnID), transactionID: AETransactionID(kAnyTransactionID))
        event.setParam(property("pPos"), forKeyword: AEKeyword(keyDirectObject))
        event.setParam(NSAppleEventDescriptor(double: seconds), forKeyword: AEKeyword(keyAEData))
        return event
    }

    /// A property of the app itself.
    static func property(_ name: String) -> NSAppleEventDescriptor {
        let record = NSAppleEventDescriptor.record()
        record.setDescriptor(NSAppleEventDescriptor(typeCode: DescType(cProperty)), forKeyword: AEKeyword(keyAEDesiredClass))
        record.setDescriptor(NSAppleEventDescriptor.null(), forKeyword: AEKeyword(keyAEContainer))
        record.setDescriptor(NSAppleEventDescriptor(enumCode: OSType(formPropertyID)), forKeyword: AEKeyword(keyAEKeyForm))
        record.setDescriptor(NSAppleEventDescriptor(typeCode: code(name)), forKeyword: AEKeyword(keyAEKeyData))
        return record.coerce(toDescriptorType: DescType(typeObjectSpecifier)) ?? record
    }

    static func code(_ text: String) -> FourCharCode { text.utf8.reduce(0) { $0 << 8 | FourCharCode($1) } }
}
