#if DEBUG
import AppKit
import Core
import NowPlaying

/// Scenes for the pictures in the README. `scripts/film.sh` films them with a picture behind.
/// Files and the song come from the folder in NOTCH_FILM, never from the user's shelf or player.
extension AppDelegate {
    private struct Song: Decodable {
        let title, artist, album: String
        let duration, start: TimeInterval
    }

    private static let film = ProcessInfo.processInfo.environment["NOTCH_FILM"].map { URL(filePath: $0) }

    private static let song: Song? = film.flatMap { try? JSONDecoder().decode(Song.self, from: Data(contentsOf: $0.appending(path: "song.json"))) }

    /// Plays without a sound. The lyrics are the real ones.
    static var filmPlayer: MockNowPlayingProvider? {
        guard let song, let film else { return nil }
        let track = Track(title: song.title, artist: song.artist, album: song.album, duration: song.duration, sourceBundleID: "film")
        return MockNowPlayingProvider(items: [.init(track: track, artwork: try? Data(contentsOf: film.appending(path: "cover.jpg")))])
    }

    /// Lies below the wallpaper, so only the camera sees it, which takes nothing but the windows of this app.
    static func filmGround() -> NSWindow? {
        guard let film, let image = NSImage(contentsOf: film.appending(path: "ground.jpg")), let frame = NSScreen.screens.first?.frame else { return nil }
        let window = NSWindow(contentRect: frame, styleMask: .borderless, backing: .buffered, defer: false)
        (window.isReleasedWhenClosed, window.ignoresMouseEvents, window.level) = (false, true, NSWindow.Level(Int(CGWindowLevelForKey(.desktopWindow)) - 8))
        window.collectionBehavior = [.canJoinAllSpaces, .stationary, .ignoresCycle]
        let view = NSView(), layer = CALayer()
        (layer.contents, layer.contentsGravity) = (image, .resizeAspectFill)
        (view.layer, view.wantsLayer) = (layer, true)
        window.contentView = view
        window.orderFrontRegardless()
        return window
    }

    func runFilm(_ scene: String, write: @escaping (String) -> Void, folder: URL) async {
        func pause(_ seconds: Double) async { try? await Task.sleep(for: .seconds(seconds)) }
        func wait(_ seconds: Double = 8, _ done: () -> Bool) async {
            for _ in 0..<Int(seconds * 50) where !done() { await pause(0.02) }
            if !done() { write("FAIL it takes too long") }
        }
        guard let film = Self.film, (try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)) != nil else { return write("FAIL no folder") }
        let pictures = ((try? FileManager.default.contentsOfDirectory(at: film.appending(path: "pictures"), includingPropertiesForKeys: nil)) ?? []).sorted { $0.lastPathComponent < $1.lastPathComponent }
        await pause(1.5)
        switch scene {
        case "film-stage":
            stage.probeUncovered()
            store.seek(to: (Self.song?.start ?? 0) - 3)
            await wait { lyrics.state != .idle && lyrics.state != .loading }
            write("INFO lyrics \(lyrics.state)")
            await pause(3)
            write("ROLL")
            await pause(13)
        case "film-music":
            store.seek(to: Self.song?.start ?? 0)
            notch.show(.music)
            write("ROLL")
            notch.probeHold(true)
            await pause(3)
            notch.probeHold(false)
            dispatcher.send(.setPlayerFloats(true))
            await pause(3)
            dispatcher.send(.setPlayerFloats(false))
        case "film-airdrop":
            dispatcher.send(.setCatchesAirDrop(true))
            await pause(0.8)
            write("ROLL")
            await pause(0.6)
            for (index, picture) in pictures.prefix(2).enumerated() {
                let url = folder.appending(path: picture.lastPathComponent)
                try? FileManager.default.copyItem(at: picture, to: url)
                let note = "0081;\(String(Int(Date.now.timeIntervalSince1970), radix: 16));sharingd;\(UUID().uuidString)"
                _ = note.withCString { setxattr(url.path(percentEncoded: false), "com.apple.quarantine", $0, strlen($0), 0, 0) }
                await wait { trayWindow.count == index + 1 }
                await pause(1.8)
            }
            dispatcher.send(.tray(.expand(true)))
            await pause(2)
        case "film-files":
            notch.show(.files)
            write("ROLL")
            await pause(0.4)
            notch.probeHold(true)
            await pause(0.9)
            shelf.add(files: pictures.compactMap { picture in
                let url = folder.appending(path: picture.lastPathComponent)
                return (try? FileManager.default.copyItem(at: picture, to: url)).map { url }
            })
            await wait { shelf.count == pictures.count }
            await pause(1.2)
            let ids = shelf.files.map(\.id)
            for count in 1...max(1, ids.count) {
                shelf.probeSelect(Set(ids.prefix(count)))
                await pause(0.3)
            }
            await pause(0.8)
            dispatcher.send(.transform(.open(ids, .compress)))
            await wait { transform.probeState.contains("bytes") }
            await pause(1.2)
            for step in 1...12 {
                transform.probeQuality(0.72 - Double(step) * 0.02)
                await pause(0.04)
            }
            await pause(1.6)
            for kind in [TransformKind.convert, .resize, .cutout, .rotate, .clean, .pdf, .zip, .rename] {
                transform.probeKind(kind)
                write("SHOW \(kind.rawValue)")
                await pause(1.3)
            }
            transform.probeKind(.compress)
            await pause(0.9)
            transform.probeStart()
            await wait(20) { transform.probeState.hasPrefix("done") }
            await pause(2.2)
            dispatcher.send(.transform(.close))
            notch.probeHold(false)
            shelf.removeAll()
        default: write("FAIL no such scene")
        }
    }
}
#endif
