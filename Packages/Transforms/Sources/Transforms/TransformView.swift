import Core
import DesignSystem
import SwiftUI

/// The files on top, what can be done with them, how, and what comes of it.
struct TransformView: View {
    let store: TransformStore
    let face: TransformFace
    let close: () -> Void

    static let size = CGSize(width: 452, height: 590)
    static let radius: CGFloat = 32
    static let inset: CGFloat = 18

    @Namespace private var namespace
    @State private var pointed: TransformKind?
    @State private var presetName: String?
    @FocusState private var isNaming: Bool
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        VStack(spacing: 12) {
            head
            files
            ZStack(alignment: .top) {
                if case .done(let outcomes, let names) = store.phase {
                    TransformDone(outcomes: outcomes, hasUndo: names?.isEmpty == false, place: store.options.place, kind: store.kind).transition(passing(from: 1.15))
                } else {
                    VStack(spacing: 12) {
                        kinds
                        TransformOptionsView(store: store)
                            .id(store.kind)
                            .transition(reduceMotion ? .opacity : .asymmetric(insertion: .offset(y: 22).combined(with: .opacity), removal: .opacity.animation(Motion.contentOut)))
                    }
                    .disabled(store.phase != .choosing)
                    .transition(passing(from: 0.9))
                }
            }
            .frame(maxHeight: .infinity, alignment: .top)
            foot
        }
        .padding(Self.inset)
        .frame(width: Self.size.width, height: Self.size.height)
        .deskGlass(radius: Self.radius, isDeep: true)
        // Comes down out of the notch, and goes back into it.
        .scaleEffect(face.isHere || reduceMotion ? 1 : 0.4, anchor: .top)
        .offset(y: face.isHere || reduceMotion ? 0 : -90)
        .blur(radius: face.isHere || reduceMotion ? 0 : 16)
        .opacity(face.isHere ? 1 : 0)
        .animation(reduceMotion ? Motion.crossFade : Motion.morph.animation, value: face.isHere)
        .animation(reduceMotion ? Motion.crossFade : Motion.morph.animation, value: store.kind)
        .animation(reduceMotion ? Motion.crossFade : Motion.morph.animation, value: store.phase)
        .animation(reduceMotion ? Motion.crossFade : Motion.land.animation, value: store.chosen)
        .animation(reduceMotion ? Motion.crossFade : Motion.snappy.animation, value: store.presets)
        .animation(reduceMotion ? Motion.crossFade : Motion.snappy.animation, value: presetName == nil)
        .animation(reduceMotion ? Motion.crossFade : Motion.snappy.animation, value: store.isPreparing)
        .onExitCommand(perform: close)
    }

    private func passing(from scale: CGFloat) -> AnyTransition { reduceMotion ? .opacity : .scale(scale: scale).combined(with: .opacity) }

    // MARK: Files

    private var head: some View {
        HStack(alignment: .center) {
            VStack(alignment: .leading, spacing: 1) {
                Text("Transform").font(.system(size: 17, weight: .bold))
                Text(summary).font(.system(size: 11.5, weight: .medium).monospacedDigit()).ink(0.75).contentTransition(.numericText())
            }
            Spacer()
            Button(action: close) { Image(systemName: "xmark").font(.system(size: 10, weight: .bold)) }
                .buttonStyle(PillStyle(width: 28, height: 28))
                .accessibilityLabel("Close")
        }
    }

    private var summary: String {
        let files = store.files, left = files.count - store.fitting.count
        let text = (files.count == 1 ? "1 file" : "\(files.count) files") + (store.total > 0 ? ", \(Self.bytes(store.total))" : "")
        return left > 0 && store.phase == .choosing ? text + " · \(left) cannot do this" : text
    }

    static func bytes(_ count: Int) -> String { Int64(count).formatted(.byteCount(style: .file, spellsOutZero: false)) }

    private var files: some View {
        let isWorking = store.phase != .choosing, lands = store.options.place == .shelf && store.kind != .rename && !reduceMotion
        return HStack(spacing: 6) {
            ScrollView(.horizontal) {
                HStack(spacing: 6) {
                    ForEach(Array(store.files.enumerated()), id: \.element.id) { index, file in
                        chip(file)
                            .transition(reduceMotion ? .opacity : .scale(scale: 0.6).combined(with: .opacity))
                            // While it works they breathe one after the other, and look up to where the results go.
                            .offset(y: isWorking && lands && store.phase.isWorking ? -5 : 0)
                            .animation(reduceMotion ? nil : Motion.land.animation.delay(Double(index) * 0.05), value: store.phase)
                    }
                }
            }
            .scrollIndicators(.never)
            .mask { HStack(spacing: 0) { Color.black; LinearGradient(colors: [.black, .clear], startPoint: .leading, endPoint: .trailing).frame(width: 14) } }
            if store.phase == .choosing {
                Menu {
                    ForEach(store.others) { file in Button(file.name) { store.add(file.id) } }
                    if !store.others.isEmpty { Divider() }
                    Button("Choose Files…") { store.pick() }
                } label: { Label("Add", systemImage: "plus") }
                    .menuStyle(.button)
                    .menuIndicator(.hidden)
                    .buttonStyle(PillStyle(height: 34))
                    .fixedSize()
            }
        }
        .frame(height: 38)
    }

    private func chip(_ file: TrayFile) -> some View {
        let fits = store.kind.takes(file: file.name)
        return HStack(spacing: 7) {
            Group {
                if let picture = file.picture { Image(decorative: picture, scale: 2).resizable().scaledToFill() } else { Image(systemName: "doc.fill").font(.system(size: 13)).ink(0.7) }
            }
            .frame(width: 26, height: 26)
            .clipShape(.rect(cornerRadius: 7, style: .continuous))
            Text(file.name).font(.system(size: 11.5, weight: .semibold)).lineLimit(1).truncationMode(.middle).frame(maxWidth: 110)
            if let size = store.sizes[file.id], size > 0 { Text(Self.bytes(size)).font(.system(size: 10.5).monospacedDigit()).ink(0.65) }
            if store.phase == .choosing, store.files.count > 1 {
                Button { store.remove(file.id) } label: { Image(systemName: "xmark").font(.system(size: 8, weight: .bold)).frame(width: 16, height: 26).contentShape(.rect) }
                    .buttonStyle(.plain)
                    .ink(0.7)
                    .accessibilityLabel("Leave out \(file.name)")
            }
        }
        .padding(.leading, 5)
        .padding(.trailing, 9)
        .frame(height: 36)
        .background(Palette.text.color.opacity(0.1), in: .capsule)
        .opacity(fits ? 1 : 0.4)
        .help(fits ? file.name : "\(file.name) cannot do this and stays as it is")
    }

    // MARK: Kinds

    private var kinds: some View {
        LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 4), count: 3), spacing: 4) {
            ForEach(TransformKind.allCases) { kind in
                let isOn = store.kind == kind, isPossible = store.takes(kind)
                Button { store.kind = kind } label: {
                    HStack(spacing: 8) {
                        Image(systemName: kind.symbol).font(.system(size: 14, weight: .semibold)).frame(width: 22)
                            .symbolEffect(.bounce, options: .speed(1.4), value: isOn && !reduceMotion)
                        Text(kind.title).font(.system(size: 12, weight: .semibold)).multilineTextAlignment(.leading).lineLimit(2)
                        Spacer(minLength: 0)
                    }
                    .padding(.horizontal, 9)
                    .frame(height: 42)
                    .background {
                        // One pane that slides to what is chosen.
                        if isOn {
                            let pane = RoundedRectangle(cornerRadius: 14, style: .continuous).fill(Palette.signal.color)
                            if reduceMotion { pane } else { pane.matchedGeometryEffect(id: "kind", in: namespace) }
                        } else if pointed == kind { RoundedRectangle(cornerRadius: 14, style: .continuous).fill(Palette.text.color.opacity(0.1)) }
                    }
                    .contentShape(.rect)
                }
                .buttonStyle(.plain)
                .onHover { pointed = $0 ? kind : pointed == kind ? nil : pointed }
                .opacity(isPossible ? 1 : 0.35)
                .disabled(!isPossible)
                .accessibilityAddTraits(isOn ? .isSelected : [])
            }
        }
        .animation(Motion.crossFade, value: pointed)
    }

    // MARK: Foot

    private var foot: some View {
        VStack(spacing: 10) {
            if case .done = store.phase {} else { presets }
            HStack(spacing: 8) {
                ResultSize(store: store)
                Spacer(minLength: 0)
                switch store.phase {
                case .done(_, let names):
                    if names?.isEmpty == false { Button("Undo") { store.undoNames() }.buttonStyle(PillStyle(height: 34)) }
                    Button("Do More") { store.again() }.buttonStyle(PillStyle(height: 34))
                    Button("Done", action: close).buttonStyle(PillStyle(fill: Palette.signal.color, height: 34)).keyboardShortcut(.defaultAction)
                default:
                    Button("Cancel", action: close).buttonStyle(PillStyle(height: 34))
                    Button { store.start() } label: { Text(action).contentTransition(.numericText()) }
                        .buttonStyle(PillStyle(fill: Palette.signal.color, height: 34))
                        .keyboardShortcut(.defaultAction)
                        .disabled(store.phase != .choosing || store.fitting.isEmpty)
                }
            }
        }
    }

    private var action: String {
        let count = store.fitting.count, files = count == 1 ? "1 File" : "\(count) Files"
        return switch store.kind {
        case .compress: "Compress \(files)"
        case .convert: "Convert \(files)"
        case .resize: "Resize \(files)"
        case .cutout: count == 1 ? "Remove Background" : "Cut Out \(files)"
        case .rotate: "Rotate \(files)"
        case .clean: "Clean \(files)"
        case .pdf: "Make PDF"
        case .zip: "Make Archive"
        case .rename: "Rename \(files)"
        }
    }

    private var presets: some View {
        HStack(spacing: 6) {
            if let name = presetName {
                TextField("Name of the preset", text: Binding { name } set: { presetName = $0 })
                    .textFieldStyle(.plain)
                    .font(.system(size: 12, weight: .medium))
                    .focused($isNaming)
                    .onSubmit(save)
                    .padding(.horizontal, 11)
                    .frame(height: 26)
                    .background(Palette.text.color.opacity(0.13), in: .capsule)
                    .onAppear { isNaming = true }
                Button("Save", action: save).buttonStyle(PillStyle(fill: Palette.signal.color, height: 26))
                Button { presetName = nil } label: { Image(systemName: "xmark") }.buttonStyle(PillStyle(width: 26, height: 26)).accessibilityLabel("Do not save")
            } else {
                ScrollView(.horizontal) {
                    HStack(spacing: 6) {
                        ForEach(store.presets) { preset in
                            Button(preset.name) { store.use(preset) }
                                .buttonStyle(PillStyle(fill: store.preset == preset.id ? Palette.signal.color : nil, height: 26))
                                .disabled(!store.takes(preset.kind))
                                .contextMenu { if !preset.isBuiltIn { Button("Delete Preset") { store.removePreset(preset.id) } } }
                                .help(preset.isBuiltIn ? preset.kind.title : "\(preset.kind.title). Right-click to delete.")
                        }
                        Button { presetName = "" } label: { Label("Save preset", systemImage: "plus") }.buttonStyle(PillStyle(height: 26))
                    }
                }
                .scrollIndicators(.never)
            }
        }
        .frame(height: 26)
    }

    private func save() {
        store.savePreset(named: presetName ?? "")
        presetName = nil
    }
}

extension TransformStore.Phase { var isWorking: Bool { if case .working = self { true } else { false } } }

/// Before and after as numbers, and as a bar of which only the part stays that is left.
private struct ResultSize: View {
    let store: TransformStore
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var outcomes: [TransformOutcome]? { if case .done(let outcomes, _) = store.phase { outcomes } else { store.ready } }

    var body: some View {
        let sums = outcomes.map { outcomes in
            (before: outcomes.reduce(0) { $0 + $1.before }, after: outcomes.reduce(0) { $0 + ($1.state == .asSmallAsItGets || $1.after == 0 ? $1.before : $1.after) })
        }
        VStack(alignment: .leading, spacing: 5) {
            switch store.phase {
            case .working(let part):
                Text(part >= 1 ? "Saving…" : "Working… \(Int(part * 100))%").contentTransition(.numericText(value: part))
                bar(part, Palette.signalLight.color)
            default:
                if store.kind != .rename, let sums, sums.before > 0 {
                    let part = Double(sums.after) / Double(sums.before)
                    HStack(spacing: 4) {
                        Text(TransformView.bytes(sums.before)).ink(0.7)
                        Image(systemName: "arrow.right").font(.system(size: 9, weight: .bold)).ink(0.7)
                        Text(TransformView.bytes(sums.after)).contentTransition(.numericText(value: -Double(sums.after)))
                        Text(change(part)).foregroundStyle(part <= 1 ? Color(.sRGB, red: 0.36, green: 0.78, blue: 0.63) : Palette.warm.color).contentTransition(.numericText())
                    }
                    bar(min(part, 1), part <= 1 ? Color(.sRGB, red: 0.36, green: 0.78, blue: 0.63) : Palette.warm.color)
                } else if store.isPreparing {
                    HStack(spacing: 6) { ProgressView().controlSize(.mini); Text("Measuring…").ink(0.75) }
                }
            }
        }
        .font(.system(size: 11.5, weight: .semibold).monospacedDigit())
        .lineLimit(1)
        .fixedSize()
        .animation(reduceMotion ? Motion.crossFade : Motion.morph.animation, value: sums?.after)
        .accessibilityElement(children: .combine)
    }

    private func change(_ part: Double) -> String {
        let percent = Int((abs(1 - part) * 100).rounded())
        return percent == 0 ? "same size" : part < 1 ? "\(percent)% smaller" : "\(percent)% larger"
    }

    private func bar(_ part: Double, _ color: Color) -> some View {
        ZStack(alignment: .leading) {
            Capsule().fill(Palette.text.color.opacity(0.16))
            Capsule().fill(color).frame(width: max(160 * part, 4))
        }
        .frame(width: 160, height: 4)
        .accessibilityHidden(true)
    }
}

/// What has come of each file.
private struct TransformDone: View {
    let outcomes: [TransformOutcome]
    let hasUndo: Bool
    let place: TransformOptions.Place
    let kind: TransformKind
    @State private var isHere = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        let failed = outcomes.count { if case .failed = $0.state { true } else { false } }
        VStack(spacing: 14) {
            Image(systemName: failed == outcomes.count ? "exclamationmark.circle.fill" : "checkmark.circle.fill")
                .font(.system(size: 46))
                .symbolRenderingMode(.palette)
                .foregroundStyle(Palette.text.color, failed == outcomes.count ? Palette.today.color : Palette.signal.color)
                .symbolEffect(.drawOn, isActive: !isHere && !reduceMotion)
            Text(title(failed)).font(.system(size: 15, weight: .semibold)).multilineTextAlignment(.center)
            ScrollView {
                VStack(spacing: 2) {
                    ForEach(Array(outcomes.enumerated()), id: \.offset) { index, outcome in
                        row(outcome)
                            .opacity(isHere ? 1 : 0)
                            .offset(y: isHere || reduceMotion ? 0 : 16)
                            .animation(reduceMotion ? Motion.crossFade : Motion.land.animation.delay(min(Double(index) * 0.05, 0.4)), value: isHere)
                    }
                }
            }
            .scrollIndicators(.automatic)
        }
        .padding(.top, 18)
        .onAppear { isHere = true }
    }

    private func title(_ failed: Int) -> String {
        if failed == outcomes.count { return "This did not work" }
        if kind == .rename { return "The files have new names" }
        return place == .beside ? "Saved next to the originals" : "On the shelf"
    }

    private func row(_ outcome: TransformOutcome) -> some View {
        HStack(spacing: 8) {
            switch outcome.state {
            case .made(let url):
                Text(kind == .rename ? outcome.name : url.lastPathComponent).lineLimit(1).truncationMode(.middle)
                Spacer(minLength: 8)
                if outcome.after > 0 { Text("\(TransformView.bytes(outcome.before)) → \(TransformView.bytes(outcome.after))").monospacedDigit().ink(0.7) }
            case .asSmallAsItGets:
                Text(outcome.name).lineLimit(1).truncationMode(.middle)
                Spacer(minLength: 8)
                Text("Already as small as it gets").ink(0.7)
            case .failed(let text):
                Text(outcome.name).lineLimit(1).truncationMode(.middle)
                Spacer(minLength: 8)
                Text(text).foregroundStyle(Palette.warm.color)
            }
        }
        .font(.system(size: 11.5, weight: .medium))
        .frame(height: 26)
    }
}
