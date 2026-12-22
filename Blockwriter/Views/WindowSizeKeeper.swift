import AppKit
import SwiftUI

/// Remembers the size of the last used document window, so the next one opens like it
/// (SPEC §11). The scene's `defaultSize` reads it back. A background view in `DocumentWindow`.
struct WindowSizeKeeper: NSViewRepresentable {
    /// First launch: sidebar, a medium text column with its gutters, and the inspector's toolbar fit.
    static let initialSize = CGSize(width: 1140, height: 760)
    /// The smallest size a document window can have (and the smallest worth remembering).
    static let minimumSize = CGSize(width: 620, height: 420)

    func makeNSView(context: Context) -> Probe { Probe() }

    func updateNSView(_ view: Probe, context: Context) {}

    final class Probe: NSView {
        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            NotificationCenter.default.removeObserver(self)
            guard let window else { return }
            // Not on every resize: opening, zooming and full screen pass through sizes nobody chose.
            for name in [NSWindow.didEndLiveResizeNotification, NSWindow.willCloseNotification] {
                NotificationCenter.default.addObserver(self, selector: #selector(remember), name: name, object: window)
            }
        }

        @objc private func remember(_ notification: Notification) {
            guard let window, !window.styleMask.contains(.fullScreen) else { return }
            Preferences.shared.windowSize = window.contentRect(forFrameRect: window.frame).size
        }
    }
}
