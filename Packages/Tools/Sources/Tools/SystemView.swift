import Core
import DesignSystem
import SwiftUI

/// Four glass balls for what fills up, and five lines for what flows.
struct SystemView: View {
    let store: SystemStore
    let back: () -> Void
    let send: (AppAction) -> Void

    var body: some View {
        let now = store.reading
        HStack(spacing: 10) {
            Rail(back: back) {
                Button { send(.tool(.openActivityMonitor)) } label: { Image(systemName: "list.bullet") }
                    .buttonStyle(PillStyle(width: 24))
                    .help("Open Activity Monitor")
                    .accessibilityLabel("Open Activity Monitor")
            }
            HStack(spacing: 6) {
                ball("CPU", now.cpu, Tone.lilac, SystemText.heat(now.heat))
                if let gpu = now.gpu { ball("GPU", gpu, Tone.apricot, "Graphics") }
                ball("Memory", now.memory, Tone.blue, SystemText.memory(now.memoryUsed))
                ball("Disk", now.disk, Tone.mint, "\(SystemText.bytes(Double(now.diskFree))) free")
            }
            VStack(spacing: 0) {
                flow("arrow.down", "Received", now.down, Tone.blue, isBackwards: false)
                flow("arrow.up", "Sent", now.up, Tone.blue, isBackwards: true)
                flow("arrow.up.doc.fill", "Read from disk", now.read, Tone.mint, isBackwards: false)
                flow("arrow.down.doc.fill", "Written to disk", now.written, Tone.mint, isBackwards: true)
                HStack {
                    Text("Swap").ink(0.75)
                    Spacer(minLength: 0)
                    Text(SystemText.memory(now.swapUsed))
                }
                .font(.system(size: 10, weight: .medium).monospacedDigit())
                .frame(height: 16)
                .accessibilityElement(children: .combine)
            }
            .frame(maxWidth: .infinity)
            .padding(.trailing, 6)
        }
    }

    /// The liquid moves, and the number only changes. Rolling digits made macOS paint the glass edges again for every
    /// frame: 15 to 20% of one core.
    private func ball(_ name: String, _ level: Double, _ tone: RGB, _ detail: String) -> some View {
        VStack(spacing: 0) {
            Orb(level: level, tone: level > 0.9 ? Tone.red : tone, side: 54)
                .overlay {
                    Text(SystemText.percent(level))
                        .font(.system(size: 14, weight: .bold, design: .rounded).monospacedDigit())
                        .shadow(color: .black.opacity(0.7), radius: 3)
                }
            Text(name).font(.system(size: 10.5, weight: .semibold)).padding(.top, 3)
            Text(detail).font(.system(size: 9.5).monospacedDigit()).ink(0.75)
        }
        .lineLimit(1)
        .frame(width: 66)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(name): \(SystemText.percent(level)), \(detail)")
        .accessibilityAddTraits(.isStaticText)
    }

    private func flow(_ symbol: String, _ name: String, _ rate: Double, _ tone: RGB, isBackwards: Bool) -> some View {
        HStack(spacing: 5) {
            Image(systemName: symbol).font(.system(size: 9, weight: .bold)).foregroundStyle(tone.color).frame(width: 12)
            Stream(rate: rate, isBackwards: isBackwards, tone: tone).frame(height: 4)
            Text(SystemText.bytes(rate) + "/s").font(.system(size: 10, weight: .medium).monospacedDigit()).frame(width: 52, alignment: .trailing)
        }
        .frame(height: 16)
        .help(name)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(name): \(SystemText.bytes(rate)) per second")
        .accessibilityAddTraits(.isStaticText)
    }
}
