import Core
import CoreGraphics
import Foundation
import ImageIO
import Observation

/// Main-actor view of the player. Views read it; only a provider changes it.
@MainActor
@Observable
public final class PlaybackStore {
    public private(set) var snapshot = PlaybackSnapshot.empty
    public private(set) var artwork: CGImage?
    /// Names the cover in `artwork`: its track, which can still be the one before, and the size of its data, because a
    /// player may send a stand-in first.
    public private(set) var artworkID: String?
    /// False once the provider has given up.
    public private(set) var isDetectionWorking = true

    @ObservationIgnored public var onChange: ((PlaybackSnapshot) -> Void)?
    @ObservationIgnored private let provider: any NowPlayingProvider
    @ObservationIgnored private let artworkGrace: Duration
    @ObservationIgnored private var listening: Task<Void, Never>?
    @ObservationIgnored private var decoding: Task<Void, Never>?

    public init(provider: any NowPlayingProvider, artworkGrace: Duration = .seconds(1)) {
        self.provider = provider
        self.artworkGrace = artworkGrace
    }

    public func start() {
        guard listening == nil else { return }
        let snapshots = provider.snapshots
        listening = Task { [weak self] in
            for await snapshot in snapshots { self?.apply(snapshot) }
            if !Task.isCancelled { self?.isDetectionWorking = false }
        }
        resume()
    }

    /// Continues after `pause`.
    public func resume() {
        Task { [provider] in
            do { try await provider.start() } catch {
                Log.nowPlaying.error("provider failed to start: \(error.localizedDescription, privacy: .public)")
            }
        }
    }

    /// Stops the provider for a while, before the Mac sleeps.
    public func pause() async { await provider.stop() }

    public func stop() async {
        listening?.cancel()
        decoding?.cancel()
        await provider.stop()
    }

    public func send(_ command: PlaybackCommand) {
        Task { [provider] in
            do { try await provider.send(command) } catch {
                Log.nowPlaying.error("command failed: \(error.localizedDescription, privacy: .public)")
            }
        }
    }

    public func seek(to seconds: TimeInterval) {
        Task { [provider] in
            do { try await provider.seek(to: seconds) } catch {
                Log.nowPlaying.error("seek failed: \(error.localizedDescription, privacy: .public)")
            }
        }
    }

    private func apply(_ new: PlaybackSnapshot) {
        let old = snapshot
        snapshot = new
        if new.artwork != old.artwork || new.track?.id != old.track?.id { decodeArtwork(new) }
        onChange?(new)
    }

    private func decodeArtwork(_ snapshot: PlaybackSnapshot) {
        decoding?.cancel()
        guard let data = snapshot.artwork else {
            // Artwork often follows a moment after the track. Keeping the old one avoids an empty flash.
            decoding = Task { [weak self, artworkGrace] in
                if snapshot.track != nil { do { try await Task.sleep(for: artworkGrace) } catch { return } }
                if !Task.isCancelled { self?.show(nil, id: nil) }
            }
            return
        }
        decoding = Task { [weak self] in
            let image = await Self.thumbnail(from: data)
            // A cancelled decode belongs to an older track, so its result is dropped.
            guard !Task.isCancelled else { return }
            self?.show(image, id: snapshot.track.map { "\($0.id) \(data.count)" })
        }
    }

    private func show(_ image: CGImage?, id: String?) { (artwork, artworkID) = (image, id) }

    /// Decodes off the main actor, scaled to about twice the size of the poster on the Music Stage.
    @concurrent
    nonisolated static func thumbnail(from data: Data, maxPixels: Int = 900) async -> CGImage? {
        guard let source = CGImageSourceCreateWithData(data as CFData, nil) else { return nil }
        let options = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceShouldCacheImmediately: true,
            kCGImageSourceThumbnailMaxPixelSize: maxPixels,
        ] as [CFString: Any]
        return CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary)
    }
}
