import AppKit
import Core
import DesignSystem
import SwiftUI

extension Assistant {
    var name: String { self == .claude ? "Claude" : "ChatGPT" }
    var tone: RGB { self == .claude ? RGB(hex: 0xE8734A) : Palette.text }
    var tool: Tool { self == .claude ? .claude : .chatgpt }
    fileprivate var bundleIDs: [String] { self == .claude ? ["com.anthropic.claudefordesktop"] : ChatGPTEngine.bundleIDs }
}

/// The icon of an app, as the Finder shows it. Read from the app on this Mac, never a copy. The picture leaves a tenth free on each side.
struct AppIcon: View {
    let bundleIDs: [String]
    let side: CGFloat
    /// Shown if the app is not there.
    var stand = "app.fill"

    init(bundleID: String, side: CGFloat) { (bundleIDs, self.side) = ([bundleID], side) }
    init(_ bundleIDs: [String], side: CGFloat, stand: String) { (self.bundleIDs, self.side, self.stand) = (bundleIDs, side, stand) }

    var body: some View {
        Group {
            if let url = bundleIDs.lazy.compactMap(NSWorkspace.shared.urlForApplication(withBundleIdentifier:)).first {
                Image(nsImage: NSWorkspace.shared.icon(forFile: url.path(percentEncoded: false))).resizable().interpolation(.high)
            } else { Image(systemName: stand).font(.system(size: side * 0.5)).ink(0.75) }
        }
        .frame(width: side, height: side)
        .accessibilityHidden(true)
    }
}

struct AssistantIcon: View {
    let assistant: Assistant
    let side: CGFloat

    var body: some View { AppIcon(assistant.bundleIDs, side: side, stand: "text.bubble.fill") }
}

struct ToolIcon: View {
    let tool: Tool
    let side: CGFloat

    var body: some View {
        switch tool {
        case .weather: AppIcon(["com.apple.weather"], side: side, stand: "cloud.sun.fill")
        case .markets: AppIcon(["com.apple.stocks"], side: side, stand: "chart.xyaxis.line")
        case .converter: ConverterIcon(side: side)
        case .agents: AgentsIcon(side: side)
        case .apps: AppIcon(["com.apple.apps.launcher"], side: side, stand: "square.grid.3x3.fill")
        case .system: AppIcon(["com.apple.ActivityMonitor"], side: side, stand: "waveform.path.ecg")
        case .copies: ClipboardIcon(side: side)
        case .calls: AppIcon(["com.apple.FaceTime"], side: side, stand: "video.fill")
        case .prompter: PrompterIcon(side: side)
        case .claude: AssistantIcon(assistant: .claude, side: side)
        case .chatgpt: AssistantIcon(assistant: .chatgpt, side: side)
        case .limits: LimitsIcon(side: side)
        case .sound: SoundIcon(side: side)
        }
    }
}

/// The tile of a macOS icon, in the proportions of Apple's own: lighter at the top, with a thin light edge.
private struct IconTile<Picture: View>: View {
    let side: CGFloat
    let top: RGB
    let bottom: RGB
    @ViewBuilder let picture: Picture

    var body: some View {
        let tile = side * 0.8, shape = RoundedRectangle(cornerRadius: tile * 0.235, style: .continuous)
        ZStack {
            shape.fill(LinearGradient(colors: [top.color, bottom.color], startPoint: .top, endPoint: .bottom))
            picture
            shape.strokeBorder(LinearGradient(colors: [.white.opacity(0.45), .white.opacity(0.08)], startPoint: .top, endPoint: .bottom), lineWidth: max(side / 100, 0.5))
        }
        .frame(width: tile, height: tile)
        .clipShape(shape)
        .frame(width: side, height: side)
        .accessibilityHidden(true)
    }
}

// Apple has no apps for the next six. They are our own drawings and belong together: one clear shape each, plain surfaces,
// light from above. Everything is measured in hundredths of the tile.

/// A board with its clip.
struct ClipboardIcon: View {
    let side: CGFloat

    var body: some View {
        let unit = side * 0.8 / 100
        IconTile(side: side, top: RGB(hex: 0x4DA3FF), bottom: RGB(hex: 0x0A66DB)) {
            RoundedRectangle(cornerRadius: 10 * unit, style: .continuous).fill(.white).frame(width: 50 * unit, height: 60 * unit)
                .shadow(color: .black.opacity(0.2), radius: 3.5 * unit, y: 2 * unit)
                .overlay {
                    VStack(alignment: .leading, spacing: 6.5 * unit) {
                        ForEach(Array([28.0, 28, 17].enumerated()), id: \.offset) { _, width in Capsule().frame(width: width * unit, height: 4.6 * unit) }
                    }
                    .foregroundStyle(RGB(hex: 0x9CC4F5).color)
                    .offset(y: 5 * unit)
                }
                .overlay(alignment: .top) { Capsule().fill(RGB(hex: 0x0B4FA8).color).frame(width: 26 * unit, height: 12 * unit).offset(y: -6 * unit) }
                .offset(y: 4 * unit)
        }
    }
}

/// Two rings, partly used up.
struct LimitsIcon: View {
    let side: CGFloat

    var body: some View {
        let unit = side * 0.8 / 100
        IconTile(side: side, top: RGB(hex: 0x48484D), bottom: RGB(hex: 0x141417)) {
            ZStack {
                ring(0.72, 58, RGB(hex: 0xE8734A), unit)
                ring(0.45, 34, RGB(hex: 0x7DB4FF), unit)
            }
        }
    }

    private func ring(_ left: Double, _ width: CGFloat, _ tone: RGB, _ unit: CGFloat) -> some View {
        ZStack {
            Circle().stroke(.white.opacity(0.16), lineWidth: 8 * unit)
            Circle().trim(from: 0, to: left).stroke(tone.color, style: .init(lineWidth: 8 * unit, lineCap: .round)).rotationEffect(.degrees(-90))
        }
        .frame(width: width * unit, height: width * unit)
    }
}

/// Three faders of a mixing desk.
struct SoundIcon: View {
    let side: CGFloat

    var body: some View {
        let unit = side * 0.8 / 100
        IconTile(side: side, top: RGB(hex: 0xFFB45C), bottom: RGB(hex: 0xE57A12)) {
            HStack(spacing: 11 * unit) {
                ForEach(Array([14.0, -11, 5].enumerated()), id: \.offset) { _, place in
                    Capsule().fill(.white.opacity(0.45)).frame(width: 6 * unit, height: 56 * unit)
                        .overlay {
                            Capsule().fill(.white).frame(width: 17 * unit, height: 11 * unit).shadow(color: .black.opacity(0.25), radius: 2 * unit, y: 1.5 * unit).offset(y: place * unit)
                        }
                        .frame(width: 17 * unit)
                }
            }
        }
    }
}

/// The lens of the camera with the script right below it.
struct PrompterIcon: View {
    let side: CGFloat

    var body: some View {
        let unit = side * 0.8 / 100
        IconTile(side: side, top: RGB(hex: 0x48484D), bottom: RGB(hex: 0x141417)) {
            ZStack {
                ZStack {
                    Circle().fill(LinearGradient(colors: [Color(white: 0.8), Color(white: 0.4)], startPoint: .top, endPoint: .bottom))
                    Circle().fill(Color(white: 0.03)).padding(2.4 * unit)
                    Circle().fill(LinearGradient(colors: [RGB(hex: 0x1B2A4A).color, RGB(hex: 0x4F7FD6).color], startPoint: .top, endPoint: .bottom)).padding(8.5 * unit)
                    Circle().fill(Color(white: 0.02)).padding(13.5 * unit)
                    Circle().fill(.white.opacity(0.95)).frame(width: 4.4 * unit).offset(x: -4.6 * unit, y: -5 * unit)
                }
                .frame(width: 37 * unit, height: 37 * unit)
                .offset(y: -19 * unit)
                VStack(spacing: 6.5 * unit) {
                    Capsule().fill(.white).frame(width: 56 * unit, height: 7 * unit)
                    Capsule().fill(.white.opacity(0.5)).frame(width: 40 * unit, height: 7 * unit)
                }
                .offset(y: 22 * unit)
            }
        }
    }
}

/// Two arrows in a loop: what goes in comes out as something else.
struct ConverterIcon: View {
    let side: CGFloat

    private struct Arrow: Shape {
        func path(in rect: CGRect) -> Path {
            func at(_ x: CGFloat, _ y: CGFloat) -> CGPoint { CGPoint(x: rect.minX + x * rect.width, y: rect.minY + y * rect.height) }
            return Path { path in
                path.move(to: at(0.06, 0.5))
                path.addLine(to: at(0.06, 0.4))
                path.addQuadCurve(to: at(0.28, 0.18), control: at(0.06, 0.18))
                path.addLine(to: at(0.88, 0.18))
                path.move(to: at(0.72, 0))
                path.addLine(to: at(0.9, 0.18))
                path.addLine(to: at(0.72, 0.36))
            }
        }
    }

    var body: some View {
        let unit = side * 0.8 / 100, line = StrokeStyle(lineWidth: 8.5 * unit, lineCap: .round, lineJoin: .round)
        IconTile(side: side, top: RGB(hex: 0x7D7AFF), bottom: RGB(hex: 0x4B45D6)) {
            ZStack {
                Arrow().stroke(.white, style: line)
                Arrow().stroke(.white.opacity(0.62), style: line).rotationEffect(.degrees(180))
            }
            .frame(width: 56 * unit, height: 56 * unit)
            .shadow(color: .black.opacity(0.18), radius: 2 * unit, y: 1.5 * unit)
        }
    }
}

/// A key of dark glass in a ring of steel, with a green tick: nothing happens on this Mac before you have pressed it.
struct AgentsIcon: View {
    let side: CGFloat

    var body: some View {
        let unit = side * 0.8 / 100
        IconTile(side: side, top: RGB(hex: 0x3A3A3E), bottom: RGB(hex: 0x121214)) {
            ZStack {
                // Only shades of grey, as light runs around brushed steel.
                Circle().fill(AngularGradient(colors: [0.95, 0.55, 0.82, 0.48, 0.9, 0.55, 0.95].map { Color(white: $0) }, center: .center))
                    .frame(width: 66 * unit, height: 66 * unit)
                    .shadow(color: .black.opacity(0.6), radius: 4 * unit, y: 3 * unit)
                Circle().fill(LinearGradient(colors: [Color(white: 0.05), Color(white: 0.19)], startPoint: .top, endPoint: .bottom)).frame(width: 57 * unit, height: 57 * unit)
                Path { path in
                    path.move(to: CGPoint(x: 0, y: 10.8 * unit))
                    path.addLine(to: CGPoint(x: 9.7 * unit, y: 20 * unit))
                    path.addLine(to: CGPoint(x: 27 * unit, y: 0))
                }
                .stroke(RGB(hex: 0x32D74B).color, style: StrokeStyle(lineWidth: 7 * unit, lineCap: .round, lineJoin: .round))
                .frame(width: 27 * unit, height: 20 * unit)
                .offset(y: 0.5 * unit)
            }
        }
    }
}

extension CodingAgent {
    var name: String {
        switch self {
        case .claude: "Claude Code"
        case .codex: "Codex"
        case .antigravity: "Antigravity"
        }
    }

    fileprivate var bundleIDs: [String] {
        switch self {
        case .claude: ["com.anthropic.claudefordesktop"]
        case .codex: ChatGPTEngine.bundleIDs
        case .antigravity: ["com.google.antigravity", "com.google.antigravity-ide"]
        }
    }
}

struct AgentIcon: View {
    let agent: CodingAgent
    let side: CGFloat

    var body: some View { AppIcon(agent.bundleIDs, side: side, stand: "terminal.fill") }
}

/// For notifications, and for an app that is not on this Mac.
struct BellIcon: View {
    let side: CGFloat

    var body: some View {
        IconTile(side: side, top: RGB(hex: 0xFF6B62), bottom: RGB(hex: 0xD93A33)) {
            Image(systemName: "bell.badge.fill").font(.system(size: side * 0.42, weight: .medium)).foregroundStyle(.white)
        }
    }
}
