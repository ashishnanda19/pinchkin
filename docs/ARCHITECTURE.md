# How Pinchkin is built

A native app in Swift 6 and SwiftUI, with Core Animation and Metal where something moves. One app target and a local Swift package for each part. The Xcode project, its target and the bundle id `local.notchstage.app` still have the product's first name.

## Modules
- `App/`: entry point, menu bar item, wiring. The only place that knows concrete providers.
- `Packages/Core`: models, `AppAction`, dispatcher, settings, logging.
- `Packages/DesignSystem`: logo (`BrandMark`, from the SVG files in the project folder), colour roles, the glass of small windows (`DeskGlass`), bars (`DragBar`), buttons (`PillStyle`). No colour gradients in the interface; motion tokens, panel glass tokens, contrast, `PanelPointer` (where the pointer is in a panel; use `onPointer` or `PointerPlace`, never `onHover`, for what lies in the notch).
- `Packages/NowPlaying`: provider protocol, `LivePlayerProvider` (Apple Music and Spotify; adapter process and state), `PlayerRemote` (controls them directly by Apple events), `Volume.swift` (volume of the Mac through Core Audio; probes use `SampleVolume` and never touch the real one), mock provider for probes and tests, `PlaybackStore`.
- `Vendor/mediaremote-adapter`: built adapter, bundled and not linked. Rebuild with `scripts/build-adapter.sh`.
- `Packages/NotchKit`: geometry, panel, state machine (`NotchStateMachine.swift`), notch views, the small player (`PlayerCard`; its window is `App/MiniPlayer.swift`), tabs (`PanelHeader.swift`), full-screen apps and other notch apps (`WindowList`), bending glass (`BackdropLens`, `LensRenderer`, `LensView`), debug probes.
- `Packages/Stage`: desktop Music Stage: window, lock screen (`LockScreenLayer`, private API; clock and user in `LockPlaces`, opening for the password field in `LockTyping`), light shader (`StageLight`), change of covers (`PosterDissolve`), timed words (`WordTimeline`, `WordLayers`), cover colours.
- `Packages/Lyrics`: LRCLIB client, parsers for line and word times, disk cache, `LyricsStore`.
- `Packages/Shelf`: items and rules, disk work (`ShelfDisk`, the only code that deletes, and only in its own folder), reading drops, the files tab (`ShelfView`) with AirDrop (`AirDropTarget`) and folders (`FolderPicture`), tiles, the rows above and below them (`ShelfBars`), selecting by dragging a frame (`RubberBand`), keyboard, menu and everything done with files (`ShelfActions`), the tray (`TrayWindow`), files that come by AirDrop (`ArrivalWatcher`) and the wave of light for AirDrop (`ArrivalLight`, `WaveMoment`, shader in `WaveView`).
- `Packages/Transforms`: what can be made of files (`TransformEngine`, `Converter`, `PictureFile`), its window (`TransformWindow`), reading text and codes (`Reader`). `Tray` is how it sees the shelf.
- `Packages/Today`: calendar tab (`CalendarStore`, `DayPlan`, `DayView`) and battery (`BatteryStore`, `BatteryView`).
- `Packages/Tools`: the fourth tab (`ToolsView`, `ToolBox`): system load (`MacSystem`, `Orb`), copies (`CopyStore`), microphone and calls (`MacCalls`, `CallTab`), teleprompter (`Script`, `Drum`), conversations with Claude and ChatGPT (`ChatStore`, `ChatView`, `ClaudeEngine`, `ChatGPTEngine`, both on `LineProcess`; who pays and the way to the Claude app, `ClaudeApp`), dictation (`Dictation`, `MacSpeech`, `VoiceButton`), icons (`Icons`), the bench (`BenchLayout`, `ToolsView`), what the closed notch shows (`Glance`), weather (`Weather`, Open-Meteo), prices (`Market`, Yahoo), converter (`Convert`), quick apps (`Launcher`), approvals of coding agents (`CodexTrust` asks Codex if it trusts us, `AgentLink` writes their settings, `AgentWire` is helper and socket, `AgentStore`), what is left of the AI plans (`Limits`, `LimitStore`), volume of each app (`MacSound`, `SoundStore`), notifications (`Banner` reads the ones of macOS, `NoticeStore`, `NoticeView`; it also closes the notice of AirDrop). `App/HotKey.swift` is its shortcut. `App/Main.swift` starts either the app or, with `--agent-hook`, the helper.
- `Packages/Updates`: signed feed (`Release`, `UpdateFeed`), `UpdateStore`, and `Installer`, which replaces the app and opens it again.
- `App/Settings/`: settings window, its pages and previews, login item.
- `App/Welcome/`: the four welcome screens; `App/AppWindow.swift` is the window class they share with the settings.

No module imports `App`. Every user action goes through `ActionDispatcher`. `spikes/` is throwaway code.

No module imports `App`. Every user action goes through `ActionDispatcher`, which also logs it, so no action may carry what the user typed, copied or plays.

## What leaves the Mac
| Where to | What for | When |
|---|---|---|
| lrclib.net | Title, artist, album and length of a song, for its lyrics | While lyrics are on |
| Yahoo Finance | Prices | Only after prices are turned on |
| Open-Meteo | Weather and places | Only after a place is chosen |
| GitHub | Updates | Only when you press the button |
| Claude and ChatGPT | Your questions, sent by their own programs with your own sign-in | Only when you ask |

## Releases
`scripts/release.sh VERSION "What is new"` does everything: version, disk image, signed feed, GitHub release, Homebrew cask and npm package. Only the maintainer has the two keys it needs.

## Traps we already found
- Every SwiftUI animation in the open panel, even of one number, repaints its shaded glass edges in software: 15 to 22% of one core. What moves all the time there has to be a Core Animation layer (`Orb`, `Drum`).
- An app can listen to another microphone than the one chosen in System Settings. Ask each process for its devices.
- SwiftUI describes its views to VoiceOver only when asked through the `AXUIElement` interface; `accessibilityChildren()` finds nothing. Inside our own process ask on the main thread, or SwiftUI runs on the wrong one and crashes.
- An element that VoiceOver should read a value for needs a role. Without one (`AXUnknown`) macOS drops the value. Use `accessibilityRepresentation` or the `isStaticText` trait.
- Text with opacity 0 does not exist for VoiceOver.
- SwiftUI's `colorSchemeContrast` ignores the appearance of the window. Views in the panel read `hasMoreContrast` instead, which the probe can switch on.
- `TimelineView(.animation(minimumInterval:))` keeps the display link at full rate. Use a timer-based schedule for slow updates.
- `TimelineView` ran its display loop at 120 Hz whatever interval it was given (measured). Play continuous movement with Core Animation; see `PrismLight.swift`.
- An animation added to a layer with `beginTime` 0 starts now. SwiftUI re-attaches views, so give looping animations a fixed `beginTime`.
- `screencapture` covers the screen with a window that takes every click. Do not record during the behaviour probe.
- Changing `glassEffect` between `.clear` and `.identity` while the panel moves makes macOS draw the glass at full size, outside the shape. Fade it with opacity instead.
- SwiftUI tracks the mouse over the whole transparent panel. `FirstClickHostingView.tracksPointer` turns that off while the panel is closed.
- Core Animation redraws pictures on the main thread unless their pixels are BGRA (`premultipliedFirst`, `byteOrder32Little`) and in the window's colour space.
- `NSWorkspace.desktopImageURL` answers for the current Space. Switching Spaces changes it, so it does not show whether the wallpaper setting changed.
- Profiling tools (`sample`, `footprint`) add CPU time to the app they look at. Measure without them.
- With `CODE_SIGN_INJECT_BASE_ENTITLEMENTS = NO` Xcode also drops the calendar entitlement it makes from the build settings. It stands in `NotchStage.entitlements`.
- The Finder does not save a window layout that is set within the first second after opening.
- `hdiutil` is deprecated in macOS 27. Use `diskutil image`.
- A browser tab with a paused video can stay the active player of macOS for hours. The adapter then controls the browser; `PlayerRemote` reaches Music and Spotify directly.
- `didLaunchApplicationNotification` and its counterpart leave out menu bar apps. Observe `NSWorkspace.runningApplications`.
- `receivePromisedFiles` throws an exception outside a real drop, so it cannot be called from tests.
- The lock screen covers windows of every public level. Only a Space on its own layer (SkyLight) gets there. Its own window is opaque and holds wallpaper, clock and password field.
- `occlusionState` and the window list say "visible" for windows that the lock screen hides. Take a picture instead.
- Codex refuses to start with a feature name it does not know. Read `codex features list` first and switch off only what is there.
- Claude and ChatGPT are separate programs. They end about a second after the app, when their input closes.
- A task group whose children return `(String, Result<Quote?, any Error>)` delivers empty values in optimised builds (Swift 6.4), and right ones in Debug. Return an enum. Check such code with an optimised build.
- The passthrough export of AVFoundation puts any codec into an MP4, also ones that players cannot open. Look at the codec first.
- A repeating animation that goes on from the shown place can drift further with every restart. Bring its start back into one period (`OrbView.start`).
- Yahoo sends commodities without the prices of the day, and then only the ones of each day.
- `umask` counts for the whole process. Set the rights of a socket between `bind` and `listen` instead.
- The processor counters of macOS rest for up to a second at times. Two readings closer than that can show 0%.
- Codex skips a hook that the user has not trusted, without a word. Ask it with `hooks/list` (`LIVE_CODEX=1 swift test --filter CodexTrust`).
- `onHover` and `onContinuousHover` can miss that the pointer has left, above all when what lies under it grows or moves. In the notch they also stopped coming at all. Use `onPointer` or `PointerPlace`, on a view that does not move itself.
- A view with opacity 0 takes no clicks and is no part of a hover area. A button that only shows under the pointer can vanish on the way to it.
- SwiftUI reacts to no synthetic pointer event, whoever gets it. Probes set `simulatedPointer` of the panel.
- Notification Center has one window (layer 23) that is on the screen only while a banner or its list shows. `CGWindowListCreateDescriptionFromArray` for that one window costs 0.04 ms, a list of all windows 3.7 ms.
- macOS 27 hides the images of menu entries. Set `preferredImageVisibility = .visible`.
- Xcode ignores an `INFOPLIST_KEY_` that it does not know, without a word. `NSAudioCaptureUsageDescription` stands in `Info.plist`. Look at the built one with `plutil -p`.
- `NSMenu.popUp` blocks the main thread for tasks too. Only a timer in the common modes of the run loop still runs.
- A process tap that macOS has not allowed gives silence, not an error. Never silence the other app before real sound has arrived.
- `withObservationTracking` that calls itself again must not also be called from elsewhere: every call leaves one more observer, and they double with each change.
- Notification Center tells of a new banner (`AXCreated`) about 0.1 s before it can be read. A banner read in that moment may have only some of its lines.
- A plus sign in a `claude://` link must be written as `%2B`. `URLComponents` leaves it as it is.
- The block of `installAudioTap` runs on a thread of its own. Make it outside an actor.
- Never write hooks into the real `~/.claude`, `~/.codex` or `~/.gemini` from a test. Use a sample home and a socket of its own (`NOTCH_AGENT_SOCKET`).

A line that only tests the bot.
