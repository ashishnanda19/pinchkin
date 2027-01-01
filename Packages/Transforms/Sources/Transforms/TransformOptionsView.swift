import Core
import DesignSystem
import SwiftUI

/// The settings of the chosen kind. Each is one line: what it is on the left, the choice on the right.
struct TransformOptionsView: View {
    @Bindable var store: TransformStore

    var body: some View {
        ScrollView {
            VStack(spacing: 0) {
                lines
                if store.kind != .rename { line("Save to") { Choice(selection: $store.options.place, [(.shelf, "The shelf"), (.beside, "Next to the original")]) } }
            }
            .padding(.horizontal, 4)
        }
        .scrollIndicators(.never)
        .scrollBounceBehavior(.basedOnSize)
    }

    @ViewBuilder
    private var lines: some View {
        switch store.kind {
        case .compress:
            line("Compress by") { Choice(selection: $store.options.measure, [(.quality, "Quality"), (.size, "File size")]) }
            if store.options.measure == .quality {
                line("Quality") {
                    DragBar(value: part, onMove: { set($0) }).frame(width: 150, height: 18)
                        .accessibilityRepresentation { Slider(value: $store.options.quality, in: TransformOptions.qualityRange) { Text("Quality") } }
                    Text("\(Int((store.options.quality * 100).rounded()))%").monospacedDigit().frame(width: 38, alignment: .trailing).contentTransition(.numericText(value: store.options.quality))
                }
            } else {
                line("Each file below") { Picked(selection: $store.options.megabytes, TransformOptions.sizes.map { ($0, TransformView.bytes(Int($0 * 1_000_000))) }, label: "Each file below") }
            }
            if store.hasPicture {
                line("Format") { Picked(selection: $store.options.format, [(nil, "Automatic")] + [ConvertFormat.jpg, .heic, .png].map { ($0, $0.title) }, label: "Format") }
                line("Longest side") { Picked(selection: $store.options.longest, [(nil, "Keep")] + TransformOptions.sides.map { ($0, "\($0) pixels") }, label: "Longest side") }
                toggle("Remove metadata", "Place, date and camera", $store.options.cleans)
            }
        case .convert:
            line("Convert to") { Choice(selection: $store.options.target, store.formats.map { ($0, $0.title) }) }
            if store.hasVideo, store.hasPicture { note("Videos always become MP4.") }
        case .resize:
            line("Longest side") { Choice(selection: $store.options.side, TransformOptions.sides.map { ($0, "\($0)") }) }
            note("The shape stays. Smaller pictures are not made larger.")
        case .cutout:
            toggle("Cut close to the subject", "Without the empty space around it", $store.options.crops)
            note("Your Mac does this by itself. Nothing is sent.")
        case .rotate:
            line("Turn") { Choice(selection: $store.options.turns, [(1, "Right"), (2, "Half"), (3, "Left"), (0, "Not")]) }
            toggle("Mirror", "Left becomes right", $store.options.flips)
        case .clean:
            note("Takes out the place, the date and the camera. The picture itself stays as it is where the format allows it.")
        case .pdf:
            line("Name") { field($store.options.pdfName, "Combined") }
            line("Pages") { Choice(selection: $store.options.paper, [(.picture, "As the picture"), (.a4, "A4"), (.letter, "US Letter")]) }
        case .zip:
            line("Name") { field($store.options.zipName, "Archive") }
        case .rename:
            line("New names") { Choice(selection: $store.options.naming, [(.number, "Numbered"), (.replace, "Replace"), (.add, "Add")]) }
            switch store.options.naming {
            case .number: line("Name") { field($store.options.base, "Photo") }
            case .replace:
                line("Find") { field($store.options.find, "Text") }
                line("Replace with") { field($store.options.with, "Nothing") }
            case .add:
                line("Text") { field($store.options.added, "Text") }
                line("Where") { Choice(selection: $store.options.addsInFront, [(true, "In front"), (false, "Behind")]) }
            }
            if let first = store.fitting.first, let new = TransformNames.renamed(store.fitting.map(\.name), store.options).first { note("\(first.name) becomes \(new). This renames the files themselves.") }
        }
    }

    private var part: Double {
        let range = TransformOptions.qualityRange
        return (store.options.quality - range.lowerBound) / (range.upperBound - range.lowerBound)
    }

    private func set(_ part: Double) {
        let range = TransformOptions.qualityRange
        store.options.quality = ((range.lowerBound + part * (range.upperBound - range.lowerBound)) * 100).rounded() / 100
    }

    private func line(_ title: String, @ViewBuilder _ content: () -> some View) -> some View {
        HStack(spacing: 8) {
            Text(title)
            Spacer(minLength: 8)
            content()
        }
        .font(.system(size: 12, weight: .medium))
        .frame(height: 36)
    }

    private func toggle(_ title: String, _ detail: String, _ isOn: Binding<Bool>) -> some View {
        line(title) {
            Text(detail).font(.system(size: 10.5)).ink(0.65)
            Toggle(title, isOn: isOn).toggleStyle(.switch).controlSize(.mini).labelsHidden().tint(Palette.signal.color)
        }
    }

    private func note(_ text: String) -> some View {
        Text(text).font(.system(size: 11)).ink(0.7).lineLimit(2).multilineTextAlignment(.leading).frame(maxWidth: .infinity, minHeight: 32, alignment: .leading).contentTransition(.opacity)
    }

    private func field(_ text: Binding<String>, _ prompt: String) -> some View {
        TextField(prompt, text: text)
            .textFieldStyle(.plain)
            .tint(Palette.signal.color)
            .padding(.horizontal, 11)
            .frame(width: 210, height: 26)
            .background(Palette.text.color.opacity(0.12), in: .capsule)
    }
}

/// A few choices side by side. A pane slides to the chosen one.
private struct Choice<Value: Hashable>: View {
    @Binding var selection: Value
    let all: [(Value, String)]
    @Namespace private var namespace
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    init(selection: Binding<Value>, _ all: [(Value, String)]) { (_selection, self.all) = (selection, all) }

    var body: some View {
        HStack(spacing: 0) {
            ForEach(all, id: \.0) { value, title in
                let isOn = value == selection
                Button { selection = value } label: {
                    Text(title).font(.system(size: 11.5, weight: .semibold)).ink(isOn ? 1 : 0.75)
                        .padding(.horizontal, 11)
                        .frame(height: 26)
                        .background {
                            if isOn {
                                let pane = Capsule().fill(Palette.signal.color)
                                if reduceMotion { pane } else { pane.matchedGeometryEffect(id: "choice", in: namespace) }
                            }
                        }
                        .contentShape(.capsule)
                }
                .buttonStyle(.plain)
                .accessibilityAddTraits(isOn ? .isSelected : [])
            }
        }
        .background(Palette.text.color.opacity(0.1), in: .capsule)
        .animation(reduceMotion ? Motion.crossFade : Motion.morph.animation, value: selection)
    }
}

/// One of many, in a menu.
private struct Picked<Value: Hashable>: View {
    @Binding var selection: Value
    let all: [(Value, String)]
    let label: String

    init(selection: Binding<Value>, _ all: [(Value, String)], label: String) { (_selection, self.all, self.label) = (selection, all, label) }

    var body: some View {
        Menu {
            Picker(label, selection: $selection) { ForEach(all, id: \.0) { Text($1).tag($0) } }.pickerStyle(.inline).labelsHidden()
        } label: {
            HStack(spacing: 5) {
                Text(all.first { $0.0 == selection }?.1 ?? "").contentTransition(.opacity)
                Image(systemName: "chevron.up.chevron.down").font(.system(size: 8, weight: .bold)).ink(0.7)
            }
        }
        .menuStyle(.button)
        .menuIndicator(.hidden)
        .buttonStyle(PillStyle(height: 26))
        .fixedSize()
        .accessibilityLabel(label)
    }
}
