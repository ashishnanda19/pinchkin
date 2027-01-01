import AppKit
import ScreenCaptureKit
// capture PID OUT.mp4 X,Y,W,H SCALE SECONDS   or   capture PID OUT.png X,Y,W,H SCALE
// Films or photographs the windows of one app, and nothing else that is on the screen.
final class Ear: NSObject, SCRecordingOutputDelegate, SCStreamDelegate, @unchecked Sendable {
    func recordingOutputDidStartRecording(_ o: SCRecordingOutput) { print("RECORDING", Date().timeIntervalSince1970) }
    func recordingOutput(_ o: SCRecordingOutput, didFailWithError e: any Error) { print("FAIL", e) }
    func recordingOutputDidFinishRecording(_ o: SCRecordingOutput) { print("FINISHED") }
    func stream(_ s: SCStream, didStopWithError e: any Error) { print("STOPPED", e) }
}

@main enum Capture {
    static func main() async throws {
        setvbuf(stdout, nil, _IONBF, 0)
        let a = CommandLine.arguments, pid = pid_t(a[1])!, out = URL(fileURLWithPath: a[2]), r = a[3].split(separator: ",").map { Double($0)! }, scale = Double(a[4])!
        let content = try await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: false)
        guard let display = content.displays.first, let app = content.applications.first(where: { $0.processID == pid }) else { print("FAIL the app was not found"); exit(1) }
        let filter = SCContentFilter(display: display, including: [app], exceptingWindows: [])
        let setup = SCStreamConfiguration()
        setup.sourceRect = CGRect(x: r[0], y: r[1], width: r[2], height: r[3])
        (setup.width, setup.height, setup.showsCursor, setup.minimumFrameInterval, setup.captureResolution) = (Int(r[2] * scale), Int(r[3] * scale), false, CMTime(value: 1, timescale: 60), .best)
        setup.colorSpaceName = CGColorSpace.sRGB
        if out.pathExtension == "png" {
            let image: CGImage = try await SCScreenshotManager.captureImage(contentFilter: filter, configuration: setup)
            try NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:])!.write(to: out)
            print("DONE")
            return
        }
        let ear = Ear(), stream = SCStream(filter: filter, configuration: setup, delegate: ear), how = SCRecordingOutputConfiguration()
        (how.outputURL, how.videoCodecType, how.outputFileType) = (out, .hevc, .mp4)
        try stream.addRecordingOutput(SCRecordingOutput(configuration: how, delegate: ear))
        try await stream.startCapture()
        let end = Date().addingTimeInterval(Double(a[5])!)
        while Date() < end, kill(pid, 0) == 0 { try await Task.sleep(for: .milliseconds(100)) }
        try? await stream.stopCapture()
        try await Task.sleep(for: .seconds(1)); print("DONE")
    }
}
