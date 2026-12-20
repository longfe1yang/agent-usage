import AppKit
import SwiftUI

/// Singleton AppKit window controller for the main dashboard.
/// Using `NSWindow` with `isReleasedWhenClosed = false` avoids SwiftUI `Window`
/// lifecycle issues where closing the dashboard prevents `MenuBarExtra` from
/// re-presenting it reliably.
@MainActor
public final class DashboardWindowController: NSObject {
    public static let shared = DashboardWindowController()

    private var window: NSWindow?

    public func show(store: UsageDashboardStore) {
        let targetWindow: NSWindow
        if let existing = window {
            targetWindow = existing
        } else {
            let hosting = NSHostingController(rootView: DashboardView(store: store))
            let win = NSWindow(
                contentRect: NSRect(x: 0, y: 0, width: 1120, height: 760),
                styleMask: [.titled, .closable, .miniaturizable, .resizable],
                backing: .buffered,
                defer: false
            )
            win.title = "Agent 用量看板"
            win.minSize = NSSize(width: 960, height: 680)
            win.isReleasedWhenClosed = false
            win.setFrameAutosaveName("AgentUsageMainDashboard")
            win.contentViewController = hosting
            win.center()
            self.window = win
            targetWindow = win
        }

        if targetWindow.isMiniaturized {
            targetWindow.deminiaturize(nil)
        }
        NSApp.setActivationPolicy(.regular)
        targetWindow.makeKeyAndOrderFront(nil)
        targetWindow.orderFrontRegardless()
        NSApp.activate(ignoringOtherApps: true)
    }
}
