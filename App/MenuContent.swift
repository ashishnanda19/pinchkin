import Core
import Lyrics
import NotchKit
import NowPlaying
import SwiftUI

struct MenuContent: View {
    let store: PlaybackStore
    let settings: AppSettings
    let lyrics: LyricsStore
    let neighbour: NotchNeighbour
    let dispatcher: ActionDispatcher

    var body: some View {
        if let track = store.snapshot.track {
            Text([track.title, track.artist].compactMap(\.self).joined(separator: ", "))
        } else {
            Text(store.isDetectionWorking ? "Nothing is playing" : "Music detection is not working on this macOS version")
        }
        if store.snapshot.isRefused { Button("Allow Control in System Settings…") { dispatcher.send(.openAutomationSettings) } }
        Group {
            Button(store.snapshot.isPlaying ? "Pause" : "Play") { dispatcher.send(.playback(.togglePlayPause)) }
            Button("Next") { dispatcher.send(.playback(.next)) }
            Button("Previous") { dispatcher.send(.playback(.previous)) }
        }
        .disabled(!store.snapshot.canControl)
        Divider()
        if let name = neighbour.name { Text("\(name) also draws in the notch") }
        // The way in without a mouse.
        Button("Open the Notch") { dispatcher.send(.openNotch) }
        Picker("Music Stage on the Desktop", selection: Binding(
            get: { settings.stageMode }, set: { dispatcher.send(.setStageMode($0)) })) {
            Text("Off").tag(StageMode.off)
            Text("While Music Plays").tag(StageMode.whilePlaying)
            Text("Always").tag(StageMode.always)
        }
        if settings.stageShowsLyrics { lyricsNote }
        Toggle("Small Player on the Desktop", isOn: Binding(get: { settings.playerFloats }, set: { dispatcher.send(.setPlayerFloats($0)) }))
        Divider()
        // Closed too early, the welcome would otherwise only return at the next start.
        if !settings.welcomeDone { Button("Finish the Welcome…") { dispatcher.send(.openWelcome) } }
        Button("Check for Updates…") { dispatcher.send(.update(.check)) }
        Button("Settings…") { dispatcher.send(.openSettings) }.keyboardShortcut(",")
        Button("Quit \(AppInfo.name)") { dispatcher.send(.quit) }.keyboardShortcut("q")
    }

    @ViewBuilder
    private var lyricsNote: some View {
        switch lyrics.state {
        case .unavailable: Text("No timed lyrics for this song")
        case .failed: Text("Lyrics could not be loaded")
        case .idle, .loading, .ready: EmptyView()
        }
    }
}
