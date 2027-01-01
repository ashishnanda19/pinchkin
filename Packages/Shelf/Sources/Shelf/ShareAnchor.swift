import AppKit
import SwiftUI

/// The place from which the menu with the sharing services opens. The panel stays open as long as the menu does.
final class ShareAnchorView: NSView, @preconcurrency NSSharingServicePickerDelegate {
    var onHold: (Bool) -> Void = { _ in }

    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    /// Also comes, without a service, when the menu is closed.
    func sharingServicePicker(_ picker: NSSharingServicePicker, didChoose service: NSSharingService?) {
        onHold(false)
        // The window of the service belongs to us, and would open behind the app in use.
        if service != nil { NSApp.activate() }
    }
}

struct ShareAnchor: NSViewRepresentable {
    let shelf: ShelfStore
    let onHold: (Bool) -> Void

    func makeNSView(context: Context) -> ShareAnchorView { ShareAnchorView() }
    func updateNSView(_ view: ShareAnchorView, context: Context) {
        view.onHold = onHold
        shelf.shareAnchor = view
    }
}
