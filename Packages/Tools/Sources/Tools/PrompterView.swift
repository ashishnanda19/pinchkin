import Core
import DesignSystem
import SwiftUI

/// A text right below the camera. The lines sit on a drum that turns, and each word lights up when it is its turn.
struct PrompterView: View {
    let store: PrompterStore
    let voice: Dictation
    let back: () -> Void
    let send: (AppAction) -> Void
    let onKeys: (Bool) -> Void
    @State private var isWriting = false
    @FocusState private var isFocused: Bool
    @Environment(\.accessibilityReduceMotion) private var reduceMotion


    var body: some View {
        HStack(spacing: 8) {
            Rail(back: leave) {
                // Above the button that ends writing, which stays where it was.
                if isWriting { VoiceButton(voice: voice, tool: .prompter, width: 24) { send(.tool(.dictate(.prompter))) } }
                Button { if isWriting { finish() } else { write() } } label: { Image(systemName: isWriting ? "checkmark" : "pencil").contentTransition(.symbolEffect(.replace)) }
                    .buttonStyle(PillStyle(fill: isWriting ? Palette.signal.color : nil, width: 24))
                    .help(isWriting ? "Done" : "Change the text")
                    .accessibilityLabel(isWriting ? "Done" : "Change the text")
            }
            if isWriting { editor } else if store.script.wordCount == 0 {
                Invitation(tool: .prompter, title: "Speak into the camera", detail: "Write or paste a text. It runs right below the camera, as fast as you speak.", button: "Write a Text", act: write)
            } else {
                VStack(spacing: 8) {
                    drum
                    controls
                }
            }
        }
        .onDisappear { if isWriting { store.write(store.draft) } }
    }

    private func leave() {
        if isWriting { finish() }
        back()
    }

    // MARK: Writing

    private func write() {
        send(.tool(.prompter(.pause)))
        store.draft = store.settings.script
        isWriting = true
        onKeys(true)
        Task { isFocused = true }
    }

    private func finish() {
        voice.cancel()
        store.write(store.draft)
        isWriting = false
        onKeys(false)
    }

    private var editor: some View {
        @Bindable var store = store
        return VStack(spacing: 4) {
            writing($store.draft)
            if voice.problem != nil || voice.isLoading { VoiceTrouble(voice: voice) { send(.tool(.openMicrophoneSettings)) } }
        }
    }

    private func writing(_ text: Binding<String>) -> some View {
        TextEditor(text: text)
            .font(.system(size: 15))
            .scrollContentBackground(.hidden)
            .focused($isFocused)
            .padding(6)
            .background(Palette.text.color.opacity(0.08), in: .rect(cornerRadius: 12, style: .continuous))
            .accessibilityLabel("Text of the prompter")
    }

    // MARK: Speaking

    private var drum: some View {
        let current = store.line, lines = store.script.lines
        return Drum(script: store.script, line: current, word: store.word, isPlaying: store.isPlaying)
            .frame(maxWidth: .infinity)
            .frame(maxHeight: .infinity)
            .contentShape(.rect)
            .onTapGesture { place in send(.tool(.prompter(.line(min(max(current + Drum.line(at: place.y), 0), lines.count - 1))))) }
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(lines.indices.contains(current) ? lines[current].words.joined(separator: " ") : "")
            .accessibilityAddTraits(.isStaticText)
    }

    private var controls: some View {
        let speed = store.settings.scriptSpeed
        return HStack(spacing: 6) {
            Button { send(.tool(.prompter(store.isPlaying ? .pause : .play))) } label: {
                Image(systemName: store.isPlaying ? "pause.fill" : "play.fill").contentTransition(.symbolEffect(.replace))
            }
            .buttonStyle(PillStyle(fill: Palette.signal.color, width: 46))
            .accessibilityLabel(store.isPlaying ? "Pause" : store.isAtEnd ? "Start again" : "Start")
            Button { send(.tool(.prompter(.restart))) } label: { Image(systemName: "backward.end.fill") }
                .buttonStyle(PillStyle(width: 24))
                .help("Back to the beginning")
                .accessibilityLabel("Back to the beginning")
            // How far it is.
            ProgressLine(progress: store.progress, remaining: store.isPlaying ? store.remaining : nil)
                .frame(height: 3)
                .accessibilityHidden(true)
            Text(Duration.seconds(store.remaining).formatted(.time(pattern: .minuteSecond)))
                .font(.system(size: 11, weight: .medium).monospacedDigit())
                .accessibilityLabel("\(Int(store.remaining)) seconds left")
            HStack(spacing: 0) {
                Button { send(.tool(.prompter(.speed(speed - 10)))) } label: { Image(systemName: "tortoise.fill") }.help("Slower").accessibilityLabel("Slower")
                Text("\(speed)").font(.system(size: 11, weight: .bold).monospacedDigit()).contentTransition(reduceMotion ? .opacity : .numericText(value: Double(speed))).frame(width: 28)
                    .help("Words per minute").accessibilityLabel("\(speed) words per minute")
                Button { send(.tool(.prompter(.speed(speed + 10)))) } label: { Image(systemName: "hare.fill") }.help("Faster").accessibilityLabel("Faster")
            }
            .buttonStyle(PillStyle(width: 28))
            .animation(Motion.snappy.animation, value: speed)
        }
        .padding(.trailing, 4)
        .frame(height: 26)
    }
}
