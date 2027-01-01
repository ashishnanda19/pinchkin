import AppKit
import Core
import CoreMedia
import Observation
import ScreenCaptureKit
import SwiftUI

/// macOS asks the user before an app may read the screen. The answer counts after the app has been reopened.
public enum ScreenAccess {
    public static var isGranted: Bool { CGPreflightScreenCaptureAccess() }
    /// Shows the system's question the first time. Later calls do nothing if the user said no.
    public static func request() { CGRequestScreenCaptureAccess() }
}

/// Reads the pixels behind one panel while it is open, for the bending glass.
/// Pictures go straight to the graphics processor. Nothing is stored or sent, and the last one is dropped after closing.
@MainActor
@Observable
final class BackdropLens {
    /// True while there is a picture to show. The panel uses Apple's glass until then.
    private(set) var isShowing = false
    /// Time from opening to the first picture, for the debug probes.
    private(set) var firstPictureDelay: Duration?
    var isEnabled: Bool { settings.bendingGlass && renderer != nil }

    @ObservationIgnored let renderer: LensRenderer?
    @ObservationIgnored weak var surface: LensSurface?
    @ObservationIgnored private let settings: AppSettings
    @ObservationIgnored private let display: CGDirectDisplayID
    @ObservationIgnored private let window: CGWindowID
    @ObservationIgnored private var filter: SCContentFilter?
    @ObservationIgnored private var stream: SCStream?
    @ObservationIgnored private var output: StreamOutput?
    @ObservationIgnored private var clearing: Task<Void, Never>?
    /// Changes with every start and stop, so late answers from the system are recognised.
    @ObservationIgnored private var session = 0

    init(settings: AppSettings, display: CGDirectDisplayID, window: CGWindowID) {
        self.settings = settings
        self.display = display
        self.window = window
        do { renderer = try LensRenderer() } catch {
            renderer = nil
            Log.notch.error("no bending glass: \(error.localizedDescription, privacy: .public)")
        }
    }

    /// Asks the system for the display and our window ahead of time, so the first opening is quicker. Captures nothing.
    func prepare() {
        guard isEnabled, filter == nil, ScreenAccess.isGranted else { return }
        Task { _ = try? await contentFilter() }
    }

    func start() {
        guard isEnabled, stream == nil, ScreenAccess.isGranted, !NSWorkspace.shared.accessibilityDisplayShouldReduceTransparency,
              let surface, let region = surface.regionOnDisplay else { return }
        clearing?.cancel()
        session += 1
        let (current, scale) = (session, surface.scale)
        Task { await capture(region, scale: scale, session: current) }
    }

    private func capture(_ region: CGRect, scale: CGFloat, session current: Int) async {
        let began = ContinuousClock.now
        do {
            let filter = try await contentFilter()
            guard current == session else { return }
            let configuration = SCStreamConfiguration()
            configuration.sourceRect = region
            configuration.width = Int(region.width * scale)
            configuration.height = Int(region.height * scale)
            configuration.pixelFormat = kCVPixelFormatType_32BGRA
            configuration.colorSpaceName = LensSurface.colorSpace
            configuration.minimumFrameInterval = CMTime(value: 1, timescale: Self.picturesPerSecond)
            configuration.showsCursor = false
            let output = StreamOutput(
                onPicture: { [weak self] in self?.receive($0, session: current, began: began) },
                onStop: { [weak self] in self?.stopped($0, session: current) })
            let stream = SCStream(filter: filter, configuration: configuration, delegate: output)
            try stream.addStreamOutput(output, type: .screen, sampleHandlerQueue: output.queue)
            (self.stream, self.output) = (stream, output)
            try await stream.startCapture()
            // Closed while the system was still starting.
            if current != session { try? await stream.stopCapture() }
        } catch {
            stopped(error, session: current)
        }
    }

    /// Ends the capture at once. The last picture stays until the panel has finished closing.
    func stop() {
        session += 1
        if let stream { Task { try? await stream.stopCapture() } }
        (stream, output) = (nil, nil)
        guard isShowing else { return }
        clearing?.cancel()
        clearing = Task { [weak self] in
            do { try await Task.sleep(for: .milliseconds(700)) } catch { return }
            self?.clear()
        }
    }

    private func clear() {
        isShowing = false
        surface?.picture = nil
        renderer?.forgetTextures()
    }

    /// Everything on this display except our own panel. Kept, because asking the system takes time.
    private func contentFilter() async throws -> SCContentFilter {
        if let filter { return filter }
        let content = try await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: false)
        guard let screen = content.displays.first(where: { $0.displayID == display }),
              let own = content.windows.first(where: { $0.windowID == window }) else { throw LensError.panelNotFound }
        let made = SCContentFilter(display: screen, excludingWindows: [own])
        filter = made
        return made
    }

    private func receive(_ picture: Picture, session: Int, began: ContinuousClock.Instant) {
        guard session == self.session, let surface else { return }
        surface.picture = picture.buffer
        guard !isShowing else { return }
        firstPictureDelay = ContinuousClock.now - began
        withAnimation(.easeOut(duration: 0.15)) { isShowing = true }
    }

    private func stopped(_ error: any Error, session: Int) {
        guard session == self.session else { return }
        Log.notch.error("screen capture ended: \(error.localizedDescription, privacy: .public)")
        self.session += 1
        (stream, output, filter) = (nil, nil, nil)
        clear()
        // The user pressed stop in the system's recording control, so do not start again at the next hover.
        if (error as? SCStreamError)?.code == .userStopped { settings.bendingGlass = false }
    }

    /// Enough for text scrolling behind soft glass. 60 raised this app's own use from about 2 to 3.5% CPU.
    private static let picturesPerSecond: CMTimeScale = 30

    enum LensError: Error { case panelNotFound }
}

/// A captured picture on its way from the capture queue to the main actor. It is only read.
struct Picture: @unchecked Sendable {
    let buffer: CVPixelBuffer
}

private final class StreamOutput: NSObject, SCStreamOutput, SCStreamDelegate, Sendable {
    let queue = DispatchQueue(label: "notch.lens", qos: .userInteractive)
    private let onPicture: @MainActor @Sendable (Picture) -> Void
    private let onStop: @MainActor @Sendable (any Error) -> Void

    init(onPicture: @escaping @MainActor @Sendable (Picture) -> Void, onStop: @escaping @MainActor @Sendable (any Error) -> Void) {
        self.onPicture = onPicture
        self.onStop = onStop
    }

    func stream(_ stream: SCStream, didOutputSampleBuffer sample: CMSampleBuffer, of type: SCStreamOutputType) {
        // Without a change on screen there is no new picture, only a status.
        guard type == .screen, let buffer = sample.imageBuffer else { return }
        let picture = Picture(buffer: buffer)
        DispatchQueue.main.async { [onPicture] in onPicture(picture) }
    }

    func stream(_ stream: SCStream, didStopWithError error: any Error) {
        DispatchQueue.main.async { [onStop] in onStop(error) }
    }
}
