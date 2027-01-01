#if DEBUG
import Core
import CoreGraphics
import Foundation
import ImageIO
import UniformTypeIdentifiers

/// A pretend player for previews, tests and Phase 1. It makes no sound and reads nothing from the system.
public actor MockNowPlayingProvider: NowPlayingProvider {
    public struct Item: Sendable {
        public let track: Track
        public let artwork: Data?

        public init(track: Track, artwork: Data?) {
            self.track = track
            self.artwork = artwork
        }
    }

    public nonisolated let snapshots: AsyncStream<PlaybackSnapshot>
    private let continuation: AsyncStream<PlaybackSnapshot>.Continuation
    private let items: [Item]
    private let now: @Sendable () -> Date
    private var index = 0
    private var isPlaying = false
    private var elapsed: TimeInterval = 0
    private var measuredAt: Date
    private var endOfTrack: Task<Void, Never>?

    public init(items: [Item] = MockNowPlayingProvider.sampleItems, now: @escaping @Sendable () -> Date = { .now }) {
        (snapshots, continuation) = AsyncStream.makeStream(bufferingPolicy: .bufferingNewest(1))
        self.items = items
        self.now = now
        measuredAt = now()
    }

    public func start() { setPlaying(true) }

    public func stop() {
        endOfTrack?.cancel()
        continuation.finish()
    }

    public func send(_ command: PlaybackCommand) {
        switch command {
        case .play: setPlaying(true)
        case .pause: setPlaying(false)
        case .togglePlayPause: setPlaying(!isPlaying)
        case .next: move(by: 1)
        case .previous: move(by: -1)
        }
    }

    public func seek(to seconds: TimeInterval) {
        guard !items.isEmpty else { return }
        elapsed = min(max(seconds, 0), items[index].track.duration ?? .infinity)
        measuredAt = now()
        publish()
    }

    private func setPlaying(_ playing: Bool) {
        elapsed = current.position(at: now())
        measuredAt = now()
        isPlaying = playing && !items.isEmpty
        publish()
    }

    private func move(by step: Int) {
        guard !items.isEmpty else { return }
        index = (index + step + items.count) % items.count
        elapsed = 0
        measuredAt = now()
        publish()
    }

    private var current: PlaybackSnapshot {
        guard !items.isEmpty else { return .empty }
        return PlaybackSnapshot(
            track: items[index].track, isPlaying: isPlaying, elapsed: elapsed,
            measuredAt: measuredAt, rate: isPlaying ? 1 : 0, artwork: items[index].artwork)
    }

    private func publish() {
        continuation.yield(current)
        endOfTrack?.cancel()
        guard isPlaying, let duration = items[index].track.duration else { return }
        let remaining = duration - elapsed
        endOfTrack = Task { [weak self] in
            do { try await Task.sleep(for: .seconds(remaining)) } catch { return }
            await self?.send(.next)
        }
    }
}

extension MockNowPlayingProvider {
    /// Invented tracks that cover the awkward cases: a long title, missing metadata, Hindi, and no duration.
    public static let sampleItems: [Item] = [
        item("Evening Signal", "The Paper Lanterns", "Low Tide", 214, artwork: (0x8B83E6, 0xF4B393)),
        item("A Remarkably Long Song Title That Will Never Fit on a Single Line of the Panel", "Northbound Ferry",
             "Timetables", 187, artwork: (0x2E7D6B, 0xE9D8A6)),
        item("शाम की रोशनी", "नमूना कलाकार", nil, 241, artwork: (0xB23A48, 0xFCB9B2)),
        item("Untitled Live Stream", nil, nil, nil, artwork: nil),
    ]

    private static func item(
        _ title: String, _ artist: String?, _ album: String?, _ duration: TimeInterval?, artwork: (UInt32, UInt32)?
    ) -> Item {
        Item(
            track: Track(title: title, artist: artist, album: album, duration: duration, sourceBundleID: "mock"),
            artwork: artwork.flatMap { gradientPNG(from: $0.0, to: $0.1) })
    }

    static func gradientPNG(from: UInt32, to: UInt32, side: Int = 300) -> Data? {
        func color(_ hex: UInt32) -> CGColor {
            CGColor(srgbRed: CGFloat((hex >> 16) & 0xFF) / 255, green: CGFloat((hex >> 8) & 0xFF) / 255,
                    blue: CGFloat(hex & 0xFF) / 255, alpha: 1)
        }
        guard let space = CGColorSpace(name: CGColorSpace.sRGB),
              let context = CGContext(data: nil, width: side, height: side, bitsPerComponent: 8, bytesPerRow: 0,
                                      space: space, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue),
              let gradient = CGGradient(colorsSpace: space, colors: [color(from), color(to)] as CFArray, locations: nil)
        else { return nil }
        context.drawLinearGradient(gradient, start: .zero, end: CGPoint(x: side, y: side), options: [])
        let data = NSMutableData()
        guard let image = context.makeImage(),
              let destination = CGImageDestinationCreateWithData(data, UTType.png.identifier as CFString, 1, nil)
        else { return nil }
        CGImageDestinationAddImage(destination, image, nil)
        return CGImageDestinationFinalize(destination) ? data as Data : nil
    }
}
#endif
