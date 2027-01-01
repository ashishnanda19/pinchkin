import AppKit
import Core
import DesignSystem
import NowPlaying
import Shelf
import SwiftUI

/// A little screen above the text of every page. Its notch shows what the page talks about.
struct WelcomeScene: View {
    let page: WelcomePage
    let store: PlaybackStore
    let settings: AppSettings

    static let height: CGFloat = 300
    private static let bar: CGFloat = 30

    /// The parts of the demo on the first page, in order.
    private enum Beat: CaseIterable {
        case logo, arrive, music, today, files, leave

        var seconds: Double {
            switch self {
            case .logo: 2.4
            case .arrive, .leave: 0.8
            case .music, .today: 2.6
            case .files: 3.2
            }
        }
    }

    @State private var beat = Beat.logo
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var showsStage: Bool { page == .lyrics || (page == .finish && settings.stageMode != .off) }

    /// What the little notch shows, or nil while it is closed.
    private var panel: NotchTab? {
        switch page {
        case .welcome:
            switch beat {
            case .logo, .arrive, .leave: nil
            case .music: .music
            case .today: .today
            case .files: .files
            }
        case .music: store.snapshot.track == nil ? nil : .music
        case .lyrics: nil
        // The text beside it says to drag files onto the notch.
        case .finish: showsStage ? nil : .files
        }
    }

    var body: some View {
        let showsLogo = page == .welcome && beat == .logo
        ZStack(alignment: .top) {
            RGB(hex: showsLogo ? BrandMark.ground : showsStage ? 0x16171B : 0x4F6578).color
            if showsStage {
                LittleStage(artwork: store.artwork, showsPoster: settings.stageShowsPoster, showsWords: settings.stageShowsLyrics)
                    .transition(reduceMotion ? .opacity : .scale(scale: 0.94).combined(with: .opacity))
            }
            Logo(isOn: showsLogo).frame(maxHeight: .infinity).padding(.top, Self.bar)
            if !showsStage, !showsLogo {
                LittleDock().frame(maxHeight: .infinity, alignment: .bottom).padding(.bottom, 12)
                    .transition(reduceMotion ? .opacity : .offset(y: 70).combined(with: .opacity))
            }
            menuBar
            LittleNotch(tab: panel, height: Self.bar, track: page == .music ? store.snapshot.track : nil, artwork: page == .music ? store.artwork : nil,
                        isPlaying: page == .welcome || store.snapshot.isPlaying)
            if page == .welcome, !reduceMotion { pointer }
        }
        .frame(maxWidth: .infinity)
        .frame(height: Self.height)
        .clipped()
        .animation(reduceMotion ? Motion.crossFade : Motion.morph.animation, value: panel)
        .animation(reduceMotion ? Motion.crossFade : .easeInOut(duration: 0.5), value: showsLogo)
        .animation(reduceMotion ? Motion.crossFade : .easeInOut(duration: 0.5), value: showsStage)
        .task(id: page) { await play() }
        .accessibilityHidden(true)
    }

    /// Plays the demo a few times, then rests on the open notch.
    private func play() async {
        guard page == .welcome else { return }
        if !reduceMotion {
            for _ in 0..<5 {
                for next in Beat.allCases {
                    beat = next
                    do { try await Task.sleep(for: .seconds(next.seconds)) } catch { return }
                }
            }
        }
        beat = .music
    }

    private var menuBar: some View {
        HStack(spacing: 13) {
            Spacer()
            Image(nsImage: BrandMark.menuBarImage)
                .renderingMode(.template)
                .frame(width: 30, height: 22)
                .background(page == .finish ? Palette.signal.color : .clear, in: .rect(cornerRadius: 6, style: .continuous))
                .scaleEffect(page == .finish && !reduceMotion ? 1.15 : 1)
            Image(systemName: "wifi")
            Image(systemName: "battery.75percent")
        }
        .font(.system(size: 13, weight: .medium))
        .foregroundStyle(.white)
        .padding(.horizontal, 16)
        .frame(height: Self.bar)
        .background(.black.opacity(0.2))
        .animation(reduceMotion ? Motion.crossFade : Motion.land.animation, value: page)
    }

    private var pointer: some View {
        let isAway = beat == .logo || beat == .leave
        return Image(nsImage: NSCursor.arrow.image)
            .scaleEffect(1.3)
            .offset(x: isAway ? 210 : 34, y: isAway ? 214 : 18)
            .opacity(beat == .logo ? 0 : 1)
            .animation(.easeInOut(duration: 0.65), value: beat)
    }
}

/// The Finder and the music apps of this Mac.
private struct LittleDock: View {
    private static let finder = NSWorkspace.shared.urlForApplication(withBundleIdentifier: "com.apple.finder").map { NSWorkspace.shared.icon(forFile: $0.path) }

    var body: some View {
        HStack(spacing: 8) {
            ForEach(Array(([Self.finder].compactMap(\.self) + InstalledPlayer.all.map(\.icon)).enumerated()), id: \.offset) { _, icon in
                Image(nsImage: icon).resizable().interpolation(.high).frame(width: 40, height: 40)
            }
        }
        .padding(6)
        .background(.white.opacity(0.18), in: .rect(cornerRadius: 15, style: .continuous))
    }
}

/// The full logo, character and name. Its file has the same ground as the little screen, so only the drawing shows.
private struct Logo: View {
    let isOn: Bool
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        Image("Logo")
            .resizable()
            .scaledToFit()
            .frame(width: 440)
            .scaleEffect(isOn || reduceMotion ? 1 : 0.9)
            .opacity(isOn ? 1 : 0)
    }
}

/// The notch of the little screen, closed or open on one of its tabs.
private struct LittleNotch: View {
    let tab: NotchTab?
    let height: CGFloat
    let track: Track?
    let artwork: CGImage?
    let isPlaying: Bool

    private static let open = CGSize(width: 450, height: 172)

    var body: some View {
        let radius: CGFloat = tab == nil ? 9 : 30
        UnevenRoundedRectangle(bottomLeadingRadius: radius, bottomTrailingRadius: radius, style: .continuous)
            .fill(Palette.notch.color)
            .overlay(alignment: .top) {
                if let tab {
                    VStack(spacing: 12) {
                        tabs(tab)
                        Group {
                            switch tab {
                            case .music: music
                            case .today: LittleDay()
                            case .files: LittleShelf()
                            // The welcome shows no tools.
                            case .tools: EmptyView()
                            }
                        }
                        .frame(height: 104)
                        .transition(.opacity)
                    }
                    .padding(.horizontal, 28)
                    .frame(width: Self.open.width)
                    .foregroundStyle(Palette.text.color)
                    .transition(.asymmetric(insertion: .opacity.animation(Motion.contentIn), removal: .opacity.animation(Motion.contentOut)))
                }
            }
            .clipShape(.rect(bottomLeadingRadius: radius, bottomTrailingRadius: radius, style: .continuous))
            .frame(width: tab == nil ? 150 : Self.open.width, height: tab == nil ? height : Self.open.height)
    }

    private func tabs(_ selected: NotchTab) -> some View {
        HStack(spacing: 4) {
            ForEach(NotchTab.allCases, id: \.self) { tab in
                Image(systemName: tab == .music ? "music.note" : tab == .today ? "\(Calendar.current.component(.day, from: .now)).calendar" : tab == .files ? "square.stack.fill" : "circle.grid.2x2.fill")
                    .font(.system(size: 11, weight: .semibold))
                    .opacity(tab == selected ? 1 : 0.55)
                    .frame(width: 28, height: 20)
                    .background(Palette.text.color.opacity(tab == selected ? 0.2 : 0), in: .capsule)
            }
            Spacer()
        }
        .frame(height: height)
    }

    private var music: some View {
        HStack(spacing: 18) {
            CoverPicture(artwork: artwork, side: 86)
            VStack(alignment: .leading, spacing: 9) {
                if let track {
                    VStack(alignment: .leading, spacing: 1) {
                        Text(track.title).font(.system(size: 15, weight: .semibold))
                        if let artist = track.artist { Text(artist).font(.system(size: 12.5)).opacity(0.7) }
                    }
                    .lineLimit(1)
                } else {
                    Capsule().frame(width: 150, height: 8)
                    Capsule().frame(width: 96, height: 7).opacity(0.5)
                }
                Capsule().opacity(0.25).frame(height: 4).overlay(alignment: .leading) { Capsule().frame(width: 104) }
                HStack(spacing: 22) {
                    Image(systemName: "backward.fill")
                    Image(systemName: isPlaying ? "pause.fill" : "play.fill").font(.system(size: 20))
                    Image(systemName: "forward.fill")
                }
                .font(.system(size: 14))
                .frame(maxWidth: .infinity)
            }
        }
    }
}

/// The calendar tab with today's date and blocks without names.
private struct LittleDay: View {
    private static let blocks: [(x: CGFloat, width: CGFloat, y: CGFloat, color: UInt32)] = [(8, 74, 8, 0x5B54C7), (100, 92, 8, 0x2F9E77), (150, 78, 40, 0xC9702F)]

    var body: some View {
        HStack(spacing: 20) {
            VStack(spacing: 0) {
                Text(Date.now, format: .dateTime.weekday(.abbreviated)).font(.system(size: 13, weight: .semibold)).foregroundStyle(Palette.today.color)
                Text(Date.now, format: .dateTime.day()).font(.system(size: 42, weight: .semibold))
            }
            .frame(width: 70)
            ZStack(alignment: .topLeading) {
                ForEach(0..<5, id: \.self) { Rectangle().opacity(0.14).frame(width: 1).offset(x: CGFloat($0) * 66) }
                ForEach(Self.blocks, id: \.x) { block in
                    RoundedRectangle(cornerRadius: 6, style: .continuous).fill(RGB(hex: block.color).color).frame(width: block.width, height: 25).offset(x: block.x, y: block.y)
                }
                Rectangle().fill(Palette.today.color).frame(width: 2).offset(x: 128)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .frame(height: 76)
        }
    }
}

/// The files tab: a picture drops onto the board, beside a folder and AirDrop.
private struct LittleShelf: View {
    @State private var hasLanded = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        HStack(spacing: 22) {
            ZStack(alignment: .bottomLeading) {
                RoundedRectangle(cornerRadius: 14, style: .continuous).fill(Palette.text.color.opacity(0.08))
                Rectangle().fill(Palette.text.color.opacity(0.3)).frame(height: 2).offset(y: -14)
                HStack(alignment: .bottom, spacing: 20) {
                    FolderPicture(isOpen: !hasLanded).frame(width: 66)
                    Image(nsImage: NSWorkspace.shared.icon(for: .pdf)).resizable().interpolation(.high).frame(width: 58, height: 58)
                    Image(nsImage: NSWorkspace.shared.icon(for: .jpeg)).resizable().interpolation(.high).frame(width: 58, height: 58)
                        .rotationEffect(.degrees(hasLanded || reduceMotion ? 0 : -14), anchor: .bottom)
                        .offset(y: hasLanded || reduceMotion ? 0 : -46)
                        .opacity(hasLanded ? 1 : 0)
                }
                .padding(.leading, 20)
                .padding(.bottom, 16)
            }
            .clipShape(.rect(cornerRadius: 14, style: .continuous))
            if let icon = AirDropIcon.image { Image(nsImage: icon).resizable().interpolation(.high).frame(width: 64, height: 64) }
        }
        .task {
            do { try await Task.sleep(for: .seconds(0.7)) } catch { return }
            withAnimation(reduceMotion ? Motion.crossFade : Motion.land.animation) { hasLanded = true }
        }
    }
}

/// The desktop with the Music Stage. The words pass by like lyrics.
private struct LittleStage: View {
    let artwork: CGImage?
    let showsPoster: Bool
    let showsWords: Bool

    /// Our own words, not those of a song.
    private static let words = [String(localized: "every"), String(localized: "word"), String(localized: "arrives"), String(localized: "with the"), String(localized: "music")]
    @State private var current = 0
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        let light = Palette.primary.color
        ZStack {
            HStack(spacing: 80) {
                if showsPoster { CoverPicture(artwork: artwork, side: 128).rotationEffect(.degrees(-3)).shadow(color: .black.opacity(0.5), radius: 12, y: 8) }
                if showsWords {
                    ZStack(alignment: .leading) {
                        ForEach(Self.words.indices, id: \.self) { index in
                            let distance = index - current
                            Text(Self.words[index])
                                .font(.system(size: 40, weight: .heavy))
                                .foregroundStyle(Palette.text.color)
                                .scaleEffect(distance == 0 ? 1 : 0.5, anchor: .leading)
                                .blur(radius: distance == 0 ? 0 : 1.5)
                                .opacity(distance == 0 ? 1 : abs(distance) == 1 ? 0.4 : 0)
                                .offset(y: CGFloat(distance) * 46)
                        }
                    }
                    .frame(width: 190, alignment: .leading)
                    .transition(.opacity)
                }
            }
            .padding(.top, 22)
            Rectangle().stroke(light, lineWidth: 14).blur(radius: 12)
            Rectangle().strokeBorder(light, lineWidth: 1.5)
        }
        .animation(reduceMotion ? Motion.crossFade : Motion.lyric.animation, value: current)
        .animation(reduceMotion ? Motion.crossFade : Motion.morph.animation, value: [showsWords, showsPoster])
        .task {
            // Long enough to read the page, then it rests.
            for step in 1...60 where !reduceMotion {
                do { try await Task.sleep(for: .seconds(current == Self.words.count - 1 ? 1.4 : 0.6)) } catch { return }
                current = step % Self.words.count
            }
        }
    }
}

/// The real cover, or a plain one with a note.
struct CoverPicture: View {
    let artwork: CGImage?
    let side: CGFloat

    var body: some View {
        Group {
            if let artwork { Image(decorative: artwork, scale: 1).resizable().scaledToFill() } else {
                RGB(hex: 0x3A3A40).color
                    .overlay { Image(systemName: "music.note").font(.system(size: side * 0.38, weight: .semibold)).foregroundStyle(Palette.text.color.opacity(0.8)) }
            }
        }
        .frame(width: side, height: side)
        .clipShape(.rect(cornerRadius: side * 0.14, style: .continuous))
        .accessibilityHidden(true)
    }
}
