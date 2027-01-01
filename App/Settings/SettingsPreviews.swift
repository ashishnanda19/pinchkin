import Core
import DesignSystem
import SwiftUI

/// The upper part of a small screen with the logo on it. Its notch opens like the real one, after the chosen delay.
struct NotchPreview: View {
    let delay: TimeInterval

    @State private var isOpen = false
    @State private var waiting: Task<Void, Never>?
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        ZStack(alignment: .top) {
            // The file of the logo has the same ground, so only the drawing shows. Open, the notch would cut it off.
            RGB(hex: BrandMark.ground).color
            Image("Logo")
                .resizable()
                .scaledToFit()
                .frame(width: 270)
                .frame(height: 94)
                .padding(.top, 18)
                .opacity(isOpen ? 0 : 1)
            Rectangle().fill(.black.opacity(0.18)).frame(height: 18)
            UnevenRoundedRectangle(bottomLeadingRadius: isOpen ? 20 : 7, bottomTrailingRadius: isOpen ? 20 : 7, style: .continuous)
                .fill(.black)
                .overlay {
                    HStack(spacing: 10) {
                        RoundedRectangle(cornerRadius: 7, style: .continuous)
                            .fill(RGB(hex: 0x3A3A40).color)
                            .overlay { Image(systemName: "music.note").font(.system(size: 14, weight: .semibold)).foregroundStyle(Palette.text.color.opacity(0.8)) }
                            .frame(width: 34, height: 34)
                        VStack(alignment: .leading, spacing: 6) {
                            Capsule().fill(Palette.text.color).frame(width: 92, height: 6)
                            Capsule().fill(Palette.text.color.opacity(0.5)).frame(width: 60, height: 5)
                            Capsule().fill(Palette.text.color.opacity(0.3)).frame(height: 3)
                        }
                    }
                    .padding(.horizontal, 18)
                    .padding(.top, 14)
                    .opacity(isOpen ? 1 : 0)
                }
                .clipped()
                .frame(width: isOpen ? 230 : 96, height: isOpen ? 78 : 18)
                .contentShape(.rect)
                .onHover(perform: hover)
        }
        .frame(height: 112)
        .frame(maxWidth: .infinity)
        .clipShape(.rect(cornerRadius: 10, style: .continuous))
        .animation(reduceMotion ? Motion.crossFade : isOpen ? Motion.morph.animation : Motion.settle.animation, value: isOpen)
        .accessibilityHidden(true)
    }

    private func hover(_ isInside: Bool) {
        waiting?.cancel()
        waiting = Task {
            // Closing takes as long as with the real one.
            do { try await Task.sleep(for: .seconds(isInside ? delay : 0.4)) } catch { return }
            isOpen = isInside
        }
    }
}

/// A miniature of the Stage. It follows the switches below it.
struct StagePreview: View {
    let settings: AppSettings
    let artwork: CGImage?

    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        let isOff = settings.stageMode == .off, shape = RoundedRectangle(cornerRadius: 12, style: .continuous)
        let light = Palette.primary.color
        ZStack {
            shape.fill(RGB(hex: 0x17181D).color)
            HStack(spacing: settings.stageShowsPoster && settings.stageShowsLyrics ? 46 : 0) {
                if settings.stageShowsPoster {
                    VStack(alignment: .leading, spacing: 5) {
                        cover
                            .frame(width: 58, height: 58)
                            .clipShape(.rect(cornerRadius: 6, style: .continuous))
                            .shadow(color: .black.opacity(0.5), radius: 8, y: 5)
                            .rotationEffect(.degrees(-3))
                        Capsule().fill(Palette.text.color).frame(width: 46, height: 5).padding(.top, 4)
                        Capsule().fill(Palette.text.color.opacity(0.6)).frame(width: 32, height: 4)
                    }
                    .transition(.scale(scale: 0.8).combined(with: .opacity))
                }
                if settings.stageShowsLyrics {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("words that").opacity(0.35).font(.system(size: 13, weight: .bold)).blur(radius: 0.8)
                        Text("follow").font(.system(size: 26, weight: .heavy))
                        Text("the song").opacity(0.35).font(.system(size: 13, weight: .bold)).blur(radius: 0.8)
                    }
                    .foregroundStyle(Palette.text.color)
                    .transition(.scale(scale: 0.8).combined(with: .opacity))
                }
            }
            // Two layers of light, like the real edge: a wide soft one and a thin bright one.
            shape.stroke(light, lineWidth: 5 + 9 * settings.stageGlow).blur(radius: 9).opacity(min(settings.stageGlow, 1))
            shape.strokeBorder(light, lineWidth: 1.5).opacity(min(settings.stageGlow, 1))
        }
        .clipShape(shape)
        .frame(width: 262, height: 164)
        .saturation(isOff ? 0 : 1)
        .opacity(isOff ? 0.45 : 1)
        .blur(radius: isOff ? 2 : 0)
        .overlay {
            if isOff { Text("Off").font(.system(size: 13, weight: .semibold)).padding(.horizontal, 12).padding(.vertical, 5).foregroundStyle(Palette.text.color).background(Palette.surface.color, in: .capsule) }
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 4)
        .animation(reduceMotion ? Motion.crossFade : Motion.morph.animation, value: [settings.stageShowsPoster, settings.stageShowsLyrics, isOff])
        .accessibilityHidden(true)
    }

    @ViewBuilder
    private var cover: some View {
        if let artwork { Image(decorative: artwork, scale: 1).resizable().scaledToFill() } else {
            RGB(hex: 0x3A3A40).color
                .overlay { Image(systemName: "music.note").font(.system(size: 22, weight: .semibold)).foregroundStyle(Palette.text.color.opacity(0.8)) }
        }
    }
}

struct AboutPage: View {
    let openWelcome: () -> Void
    @State private var showsLicence = false

    /// Shipped with the app, as the licence asks.
    private static let licence = Bundle.main.url(forResource: "mediaremote-adapter-LICENSE", withExtension: "txt").flatMap { try? String(contentsOf: $0, encoding: .utf8) }

    var body: some View {
        Section {
            HStack(spacing: 16) {
                Image(nsImage: NSApp.applicationIconImage)
                    .resizable()
                    .interpolation(.high)
                    .frame(width: 76, height: 76)
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 2) {
                    Text(AppInfo.name).font(.title2.weight(.semibold))
                    Text("Version \(AppInfo.version)").foregroundStyle(.secondary).textSelection(.enabled)
                }
                Spacer()
                Button("Show the Welcome Again", action: openWelcome)
            }
            .padding(.vertical, 6)
        }
        Section("Open source") {
            LabeledContent {
                Link("GitHub", destination: AppInfo.website).accessibilityLabel("\(AppInfo.name) on GitHub")
            } label: {
                Text("Made in the open")
                Text("Source code, ideas and help. MIT licence")
            }
        }
        Section("Made with") {
            LabeledContent {
                Link("Website", destination: URL(string: "https://github.com/ungive/mediaremote-adapter")!).accessibilityLabel("mediaremote-adapter website")
            } label: {
                Text("mediaremote-adapter")
                Text("Reads and controls the music that is playing. BSD 3-Clause licence")
            }
            if let licence = Self.licence {
                DisclosureGroup("Licence text", isExpanded: $showsLicence) {
                    Text(licence).font(.system(size: 11, design: .monospaced)).foregroundStyle(.secondary).textSelection(.enabled)
                }
            }
            LabeledContent {
                Link("Website", destination: URL(string: "https://lrclib.net")!).accessibilityLabel("LRCLIB website")
            } label: {
                Text("LRCLIB")
                Text("Lyrics with times, collected by volunteers")
            }
        }
    }
}
