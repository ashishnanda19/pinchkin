import Core
import DesignSystem
import SwiftUI

/// Above the items: how many are selected, and what takes them away.
struct ShelfHead: View {
    let shelf: ShelfStore
    let send: (AppAction) -> Void

    nonisolated static let height: CGFloat = 24
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        let count = shelf.selection.count, all = count == shelf.items.count
        HStack(spacing: 7) {
            Button { if all { shelf.clearSelection() } else { shelf.selectAll() } } label: {
                Image(systemName: all ? "checkmark.circle.fill" : count > 0 ? "minus.circle.fill" : "circle")
                    .font(.system(size: 15, weight: .medium))
                    .symbolRenderingMode(.palette)
                    .foregroundStyle(Palette.text.color, count > 0 ? Palette.signal.color : Palette.text.color.opacity(0.5))
                    .contentTransition(.symbolEffect(.replace))
                    .frame(width: 24, height: 24)
                    .contentShape(.rect)
            }
            .buttonStyle(.plain)
            .help(all ? "Select nothing" : "Select everything")
            .accessibilityLabel(all ? "Select nothing" : "Select everything")
            Text(summary)
                .font(.system(size: 11.5, weight: .semibold).monospacedDigit())
                .contentTransition(reduceMotion ? .opacity : .numericText(value: Double(count)))
                .lineLimit(1)
            Spacer(minLength: 0)
            Button { send(.tray(.show(shelf.chosen))) } label: { Image(systemName: "tray.fill") }
                .buttonStyle(PillStyle(width: 30))
                .help("Carry them along in a small window")
                .accessibilityLabel("Carry in the tray")
            // Only for what is selected: one click must not clear the whole shelf.
            Button { send(.shelf(.remove(Array(shelf.selection)))) } label: { Image(systemName: "xmark") }
                .buttonStyle(PillStyle(width: 30))
                .disabled(count == 0)
                .help("Take the selected items off the shelf. The files stay.")
                .accessibilityLabel("Remove the selected items from the shelf")
        }
        .padding(.leading, 4)
        .frame(height: Self.height)
        .animation(reduceMotion ? Motion.crossFade : Motion.snappy.animation, value: count)
        .animation(reduceMotion ? Motion.crossFade : Motion.snappy.animation, value: shelf.items.count)
    }

    private var summary: String {
        let count = shelf.selection.count, shown = count > 0 ? shelf.items.filter { shelf.selection.contains($0.id) } : shelf.items
        let bytes = shown.compactMap(\.bytes).reduce(0, +), size = bytes > 0 ? " · " + ShelfRules.size(bytes) : ""
        return (count > 0 ? "\(count) selected" : shown.count == 1 ? "1 item" : "\(shown.count) items") + size
    }
}

/// Below the items: what can be done with them. It also takes a new name, and shows what was found in a picture.
struct ShelfFoot: View {
    let shelf: ShelfStore
    let send: (AppAction) -> Void
    let onHold: (Bool) -> Void
    let onKeys: (Bool) -> Void

    nonisolated static let height: CGFloat = 28
    @FocusState private var isFocused: Bool
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private enum Face: Equatable { case said(String), working(String), actions, renaming, finding }

    private var face: Face {
        switch shelf.row {
        case .renaming: .renaming
        case .finding: .finding
        case .actions: shelf.working.map { .working($0) } ?? shelf.notice.map { .said($0) } ?? .actions
        }
    }

    var body: some View {
        ZStack {
            switch face {
            case .actions: actions.transition(passing)
            case .said(let text):
                HStack(spacing: 8) {
                    Text(text).contentTransition(.opacity)
                    if shelf.canUndo { Button("Undo") { send(.shelf(.undo)) }.buttonStyle(PillStyle(fill: Palette.signal.color)) }
                    Spacer(minLength: 0)
                }
                .transition(passing)
            case .working(let text):
                HStack(spacing: 8) { ProgressView().controlSize(.small); Text(text); Spacer(minLength: 0) }.transition(passing)
            case .renaming: renaming.transition(passing)
            case .finding: finding.transition(passing)
            }
        }
        .font(.system(size: 11.5, weight: .semibold))
        .lineLimit(1)
        .frame(height: Self.height)
        .animation(reduceMotion ? Motion.crossFade : Motion.morph.animation, value: face)
    }

    /// One row leaves upwards, the next one comes from below.
    private var passing: AnyTransition {
        reduceMotion ? .opacity : .asymmetric(insertion: .offset(y: 14).combined(with: .opacity), removal: .offset(y: -14).combined(with: .opacity))
    }

    private var actions: some View {
        let ids = shelf.chosen, files = shelf.found(ids).filter { !$0.item.isLink }.map(\.item.id)
        return HStack(spacing: 6) {
            button("Share", "square.and.arrow.up", fill: Palette.signal.color, .shelf(.share(ids)), if: !ids.isEmpty).background { ShareAnchor(shelf: shelf, onHold: onHold) }
            button("ZIP", "zipper.page", .transform(.now(files, .zip)), if: !files.isEmpty)
            button("Transform", "wand.and.sparkles", .transform(.open(files, nil)), if: !files.isEmpty).layoutPriority(1)
            button("Copy", "doc.on.doc", .shelf(.copy(ids)), if: !ids.isEmpty)
            button("Save", "arrow.down.circle", .shelf(.saveToDownloads(files)), if: !files.isEmpty).help("Put copies into the Downloads folder")
        }
    }

    private func button(_ title: String, _ symbol: String, fill: Color? = nil, _ action: AppAction, if isEnabled: Bool) -> some View {
        Button { send(action) } label: { HStack(spacing: 5) { Image(systemName: symbol); Text(title).fixedSize() }.frame(maxWidth: .infinity) }
            .buttonStyle(PillStyle(fill: fill, height: Self.height))
            .disabled(!isEnabled)
    }

    private var renaming: some View {
        @Bindable var shelf = shelf
        return HStack(spacing: 6) {
            TextField("New name", text: $shelf.draft)
                .textFieldStyle(.plain)
                .font(.system(size: 12.5, weight: .medium))
                .tint(Palette.signal.color)
                .focused($isFocused)
                .onSubmit(finish)
                .onExitCommand { end() }
                .padding(.horizontal, 12)
                .frame(height: Self.height)
                .background(Palette.text.color.opacity(0.13), in: .capsule)
                .accessibilityLabel("New name")
            Button("Cancel") { end() }.buttonStyle(PillStyle(height: Self.height))
            Button("Rename", action: finish).buttonStyle(PillStyle(fill: Palette.signal.color, height: Self.height)).disabled(shelf.draft.trimmingCharacters(in: .whitespaces).isEmpty)
        }
        .onAppear {
            onKeys(true)
            Task { isFocused = true }
        }
        .onDisappear { onKeys(false) }
    }

    private func finish() { Task { await shelf.finishRenaming() } }
    private func end() { shelf.closeRow() }

    @ViewBuilder
    private var finding: some View {
        if case .finding(let found) = shelf.row {
            HStack(spacing: 6) {
                Image(systemName: found.isCode ? "qrcode" : "text.quote").foregroundStyle(Palette.signalLight.color).accessibilityHidden(true)
                Text(found.text.split(whereSeparator: \.isNewline).joined(separator: " ")).truncationMode(.tail).help(found.text)
                Spacer(minLength: 0)
                if found.link != nil { Button("Open") { send(.shelf(.useFinding(.open))) }.buttonStyle(PillStyle(fill: Palette.signal.color)) }
                if found.isCode { Button("Copy") { send(.shelf(.useFinding(.copy))) }.buttonStyle(PillStyle()) } else { Label("Copied", systemImage: "checkmark").ink(0.8) }
                Button("Keep") { send(.shelf(.useFinding(.keep))) }.buttonStyle(PillStyle()).help("Put it on the shelf")
                Button { send(.shelf(.useFinding(.dismiss))) } label: { Image(systemName: "xmark") }.buttonStyle(PillStyle(width: 24)).accessibilityLabel("Close")
            }
        }
    }
}
