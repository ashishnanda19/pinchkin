import Carbon.HIToolbox
import Core

/// Control-Option-C in any app. Needs no permission, because macOS only reports this one combination.
@MainActor
final class HotKey {
    private var key: EventHotKeyRef?
    private var handler: EventHandlerRef?
    private let act: () -> Void

    /// nil if another app has taken the combination.
    init?(act: @escaping () -> Void) {
        self.act = act
        var kind = EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed))
        InstallEventHandler(GetApplicationEventTarget(), { _, _, context in
            guard let context else { return OSStatus(eventNotHandledErr) }
            let hotKey = Unmanaged<HotKey>.fromOpaque(context).takeUnretainedValue()
            // Carbon calls this on the main thread.
            MainActor.assumeIsolated { hotKey.act() }
            return noErr
        }, 1, &kind, Unmanaged.passUnretained(self).toOpaque(), &handler)
        // The four letters are "Pnch".
        let answer = RegisterEventHotKey(UInt32(kVK_ANSI_C), UInt32(controlKey | optionKey), EventHotKeyID(signature: 0x506E_6368, id: 1), GetApplicationEventTarget(), 0, &key)
        guard answer == noErr else {
            Log.app.error("the shortcut for Claude is not free: \(answer)")
            return nil
        }
    }

    isolated deinit {
        if let key { UnregisterEventHotKey(key) }
        if let handler { RemoveEventHandler(handler) }
    }
}
