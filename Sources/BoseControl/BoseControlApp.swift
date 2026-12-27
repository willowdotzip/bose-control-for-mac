import SwiftUI
import AppKit

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate, NSWindowDelegate {
    private let manager = BoseBluetoothManager()
    private var menu: StatusMenu?
    private var window: NSWindow?

    func applicationDidFinishLaunching(_ notification: Notification) {
        menu = StatusMenu(manager: manager) { [weak self] in self?.openWindow() }
        menu?.install()
        if CommandLine.arguments.contains("--show-controls") {
            DispatchQueue.main.async { [weak self] in self?.menu?.showPopover() }
        }
    }

    private func openWindow() {
        manager.refreshLaunchAtLogin()
        if window == nil {
            let content = ControlCenterView(manager: manager, isStandaloneWindow: true).fixedSize()
            let controller = NSHostingController(rootView: content)
            controller.sizingOptions = [.preferredContentSize, .intrinsicContentSize]
            let panel = NSWindow(contentViewController: controller)
            panel.title = "Bose Control"
            panel.styleMask = [.titled, .closable, .miniaturizable]
            panel.delegate = self
            panel.isReleasedWhenClosed = false
            panel.center()
            window = panel
        }
        NSApp.activate(ignoringOtherApps: true)
        if window?.isMiniaturized == true { window?.deminiaturize(nil) }
        window?.makeKeyAndOrderFront(nil)
    }

    func windowDidChangeOcclusionState(_ notification: Notification) {
        manager.setVisible(.window, window?.occlusionState.contains(.visible) == true)
    }

    func windowWillClose(_ notification: Notification) {
        manager.setVisible(.window, false)
        window = nil
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { false }
}

@main
struct BoseControlApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate

    var body: some Scene {
        Settings { EmptyView() }
    }
}
