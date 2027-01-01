import Core
import Foundation

public protocol NowPlayingProvider: Sendable {
    var snapshots: AsyncStream<PlaybackSnapshot> { get }
    func start() async throws
    func stop() async
    func send(_ command: PlaybackCommand) async throws
    func seek(to seconds: TimeInterval) async throws
}
