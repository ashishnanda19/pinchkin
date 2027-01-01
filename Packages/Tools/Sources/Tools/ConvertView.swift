import Core
import DesignSystem
import SwiftUI
import Transforms

/// The files of the shelf, what they can become, and how far it is.
struct ConvertView: View {
    let store: ConvertStore
    let back: () -> Void
    let send: (AppAction) -> Void
    /// nothing chosen means all.
    @State private var chosen: Set<UUID> = []
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var picked: [TrayFile] {
        let files = store.files, some = files.filter { chosen.contains($0.id) }
        return some.isEmpty ? files : some
    }

    var body: some View {
        HStack(spacing: 8) {
            Rail(back: back) {
                Button { send(.tool(.convert(.pick))) } label: { Image(systemName: "plus") }
                    .buttonStyle(PillStyle(width: 24))
                    .help("Choose files")
                    .accessibilityLabel("Choose files")
            }
            if store.files.isEmpty, store.jobs.isEmpty {
                Invitation(tool: .converter, title: "Convert pictures and videos", detail: "Drop files on the notch, or choose some. Pictures become PNG, JPG, TIFF or HEIC, videos become MP4. The originals stay as they are.", button: "Choose Files…") { send(.tool(.convert(.pick))) }
            } else {
                VStack(alignment: .leading, spacing: 8) {
                    tray
                    formats
                    jobs
                }
            }
        }
        .animation(reduceMotion ? Motion.crossFade : Motion.land.animation, value: store.jobs.map(\.id))
        .animation(reduceMotion ? Motion.crossFade : Motion.land.animation, value: store.files.map(\.id))
        .animation(Motion.snappy.animation, value: chosen)
    }

    private var tray: some View {
        ScrollView(.horizontal) {
            HStack(spacing: 6) {
                ForEach(store.files) { file in
                    let isOn = chosen.contains(file.id)
                    Button { chosen.formSymmetricDifference([file.id]) } label: {
                        VStack(spacing: 4) {
                            picture(file)
                                .frame(width: 54, height: 54)
                                .overlay(alignment: .bottomTrailing) {
                                    if isOn { Image(systemName: "checkmark.circle.fill").font(.system(size: 16)).symbolRenderingMode(.palette).foregroundStyle(Palette.text.color, Palette.signal.color).offset(x: 4, y: 4).transition(.scale) }
                                }
                            Text(file.name).font(.system(size: 9.5)).lineLimit(1).truncationMode(.middle).ink(0.85)
                        }
                        .frame(width: 66)
                        .opacity(chosen.isEmpty || isOn ? 1 : 0.45)
                        .contentShape(.rect)
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(file.name)
                    .accessibilityAddTraits(isOn ? .isSelected : [])
                }
            }
            .padding(.vertical, 4)
        }
        .scrollIndicators(.never)
        .frame(height: 84)
        .overlay { if store.files.isEmpty { Text("No pictures or videos on the shelf").font(.system(size: 12)).ink(0.75) } }
    }

    @ViewBuilder
    private func picture(_ file: TrayFile) -> some View {
        if let picture = file.picture { Image(decorative: picture, scale: 2).resizable().scaledToFit().clipShape(.rect(cornerRadius: 7, style: .continuous)) } else {
            Image(systemName: ConvertRules.kind(ofFile: file.name) == .video ? "film" : "photo").font(.system(size: 26)).ink(0.75)
        }
    }

    private var formats: some View {
        let files = picked
        return HStack(spacing: 5) {
            Text(files.count == 1 ? "Convert it to" : "Convert \(files.count) files to").font(.system(size: 11.5, weight: .medium)).ink(0.85).padding(.trailing, 2)
            ForEach(ConvertFormat.allCases) { format in
                let able = files.filter { ConvertRules.formats(forFile: $0.name).contains(format) }
                if !able.isEmpty {
                    Button(format.title) { send(.tool(.convert(.start(able.map(\.id), format)))) }
                        .buttonStyle(PillStyle(fill: Palette.signal.color))
                        .accessibilityLabel("Convert to \(format.title)")
                        .transition(.opacity)
                }
            }
        }
        .frame(height: 26)
        .opacity(files.isEmpty ? 0 : 1)
    }

    private var jobs: some View {
        ScrollView {
            VStack(spacing: 2) {
                if store.jobs.isEmpty { Text("The result lands on the shelf, next to the original.").font(.system(size: 11)).ink(0.7).frame(maxWidth: .infinity, alignment: .leading).padding(.top, 6) }
                ForEach(store.jobs) { job in
                    row(job).transition(reduceMotion ? .opacity : .offset(y: -24).combined(with: .opacity))
                }
            }
        }
        .scrollIndicators(.automatic)
        .frame(maxHeight: .infinity)
    }

    private func row(_ job: ConvertJob) -> some View {
        HStack(spacing: 8) {
            Text(job.name).font(.system(size: 11.5, weight: .medium)).lineLimit(1).truncationMode(.middle).frame(width: 150, alignment: .leading)
            switch job.state {
            case .waiting: Text("Waiting").ink(0.7).frame(maxWidth: .infinity, alignment: .leading)
            case .working(let part):
                ProgressLine(progress: part, remaining: nil).frame(height: 4).frame(maxWidth: .infinity).accessibilityHidden(true)
                Text(SystemText.percent(part)).monospacedDigit().frame(width: 34, alignment: .trailing)
            case .done(let before, let after):
                Label("On the shelf", systemImage: "checkmark.circle.fill").foregroundStyle(Tone.mint.color).frame(maxWidth: .infinity, alignment: .leading)
                Text("\(SystemText.bytes(Double(before))) → \(SystemText.bytes(Double(after)))").monospacedDigit().ink(0.7)
            case .failed(let text): Label(text, systemImage: "exclamationmark.circle.fill").foregroundStyle(Tone.apricot.color).frame(maxWidth: .infinity, alignment: .leading)
            }
            Button { send(.tool(.convert(.cancel(job.id)))) } label: { Image(systemName: "xmark").font(.system(size: 9, weight: .bold)).frame(width: 18, height: 22).contentShape(.rect) }
                .buttonStyle(.plain)
                .ink(0.7)
                .help(job.isOver ? "Forget this line" : "Stop")
                .accessibilityLabel(job.isOver ? "Forget \(job.name)" : "Stop \(job.name)")
        }
        .font(.system(size: 10.5, weight: .medium))
        .frame(height: 24)
    }
}
