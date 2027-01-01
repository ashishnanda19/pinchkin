import Core
import DesignSystem
import SwiftUI
import Today

enum CallText {
    static func when(_ meeting: DayEvent, now: Date) -> String {
        let wait = meeting.start.timeIntervalSince(now)
        return wait <= 0 ? "Now" : wait < 12 * 3600 ? "In \(DayText.span(wait))" : meeting.start.formatted(date: .omitted, time: .shortened)
    }
}

/// One switch that silences the microphone for every app, the call that is on, and the next meeting.
struct CallsView: View {
    let store: CallStore
    let back: () -> Void
    let send: (AppAction) -> Void
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        HStack(spacing: 12) {
            Rail(back: back) {}
            microphone
            call.frame(maxWidth: .infinity, alignment: .leading)
            next.frame(width: 128)
        }
        .animation(reduceMotion ? Motion.crossFade : Motion.morph.animation, value: store.state)
    }

    private var microphone: some View {
        let state = store.state, isHeard = state.app != nil && !state.isMuted
        let tone = state.isMuted ? Tone.red : Tone.mint
        return Button { send(.tool(.calls(.mute(!state.isMuted)))) } label: {
            ZStack {
                Ripples(isOn: isHeard, tone: Tone.mint)
                Circle().fill(tone.color.opacity(isHeard || state.isMuted ? 0.9 : 0.26)).padding(11)
                    .scaleEffect(state.isMuted && !reduceMotion ? 0.9 : 1)
                Image(systemName: state.isMuted ? "mic.slash.fill" : "mic.fill")
                    .font(.system(size: 23, weight: .semibold))
                    .foregroundStyle(isHeard || state.isMuted ? Palette.notch.color : Palette.text.color)
                    .contentTransition(reduceMotion ? .opacity : .symbolEffect(.replace))
            }
            .frame(width: 80, height: 80)
            .contentShape(.circle)
        }
        .buttonStyle(.plain)
        .disabled(!state.canMute)
        .opacity(state.canMute ? 1 : 0.45)
        .help(state.canMute ? "\(state.isMuted ? "Switch on" : "Mute") \(state.microphone ?? "the microphone") for all apps" : "A microphone in use has no switch")
        .accessibilityLabel("Microphone for all apps")
        .accessibilityValue(state.isMuted ? "Muted" : "On")
    }

    private var call: some View {
        let state = store.state
        return VStack(alignment: .leading, spacing: 3) {
            HStack(spacing: 6) {
                if let app = state.app { AppIcon(bundleID: app.bundleID, side: 17) }
                Text(state.app.map { "\($0.name) is listening" } ?? "No call").font(.system(size: 13, weight: .semibold))
            }
            HStack(spacing: 5) {
                if state.isCameraOn, !state.isMuted, store.notice == nil { Circle().fill(Tone.mint.color).frame(width: 6, height: 6).accessibilityHidden(true) }
                Text(store.notice ?? (state.isMuted ? "Microphone muted" : state.isCameraOn ? "Camera on" : state.app == nil ? "The switch mutes every app" : "Camera off"))
                    .font(.system(size: 11)).ink(0.75)
                    .contentTransition(.opacity)
            }
            if state.app != nil {
                HStack(spacing: 6) {
                    Button("Show") { send(.tool(.calls(.show))) }.buttonStyle(PillStyle())
                    if store.canLeave {
                        Button("Leave") { send(.tool(.calls(.leave))) }.buttonStyle(PillStyle(fill: RGB(hex: 0xC42B34).color))
                            .help("Closes the tab with the call")
                    }
                }
                .padding(.top, 4)
                .transition(.opacity)
            }
        }
        .lineLimit(1)
    }

    @ViewBuilder
    private var next: some View {
        TimelineView(.everyMinute) { context in
            VStack(alignment: .leading, spacing: 2) {
                if let meeting = store.meeting {
                    HStack(spacing: 5) {
                        Capsule().fill(meeting.color.color).frame(width: 3, height: 24).accessibilityHidden(true)
                        VStack(alignment: .leading, spacing: 0) {
                            Text(meeting.title).font(.system(size: 11.5, weight: .semibold))
                            Text(CallText.when(meeting, now: max(context.date, .now))).font(.system(size: 10.5).monospacedDigit()).ink(0.75)
                        }
                    }
                    Button { send(.tool(.calls(.join))) } label: { Label("Join", systemImage: "video.fill") }.buttonStyle(PillStyle(fill: Palette.signal.color)).padding(.top, 5)
                        .accessibilityLabel("Join \(meeting.title)")
                } else if store.calendarAccess == .notAsked {
                    Text("Next meeting").font(.system(size: 11.5, weight: .semibold))
                    Text("From your calendar").font(.system(size: 10.5)).ink(0.75)
                    Button("Show It") { send(.tool(.calls(.connectCalendar))) }.buttonStyle(PillStyle()).padding(.top, 5)
                } else {
                    Text(store.calendarAccess == .allowed ? "No meeting today" : "Calendar is off").font(.system(size: 11.5, weight: .semibold))
                    Text(store.calendarAccess == .allowed ? "with a video link" : "Allow it in Settings").font(.system(size: 10.5)).ink(0.75)
                }
            }
            .lineLimit(1)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
        }
    }
}
