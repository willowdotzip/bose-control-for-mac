import AppKit
import Combine
import SwiftUI

@MainActor
final class StatusMenu: NSObject {
    private let manager: BoseBluetoothManager
    private let openWindow: () -> Void
    private var observation: AnyCancellable?
    private var statusItem: NSStatusItem?
    private let popover = NSPopover()

    init(manager: BoseBluetoothManager, openWindow: @escaping () -> Void) {
        self.manager = manager
        self.openWindow = openWindow
    }

    func install() {
        let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        statusItem = item
        guard let button = item.button else { return }
        button.target = self
        button.action = #selector(clicked)
        button.sendAction(on: [.leftMouseUp, .rightMouseUp])
        button.image = QCArtwork.pair
        button.imagePosition = .imageLeading
        button.font = .systemFont(ofSize: 12, weight: .medium)
        popover.animates = false
        popover.behavior = .transient
        popover.delegate = self

        observation = Publishers.CombineLatest3(manager.$connectionState, manager.$modes, manager.$activeModeSlot)
            .map { state, modes, slot in
                LabelState(connected: state.isConnected, modes: modes, slot: slot)
            }
            .removeDuplicates()
            .sink { [weak item] label in
                guard let item, let button = item.button else { return }
                if item.length != label.width { item.length = label.width }
                button.title = label.title.isEmpty ? "" : " " + label.title
                button.setAccessibilityLabel(label.title.isEmpty ? "Bose Control" : "Bose Control, \(label.title)")
                button.toolTip = "Bose Control · Right-click for quick actions"
            }
    }

    struct LabelState: Equatable {
        let title: String
        let width: CGFloat

        @MainActor
        init(connected: Bool, modes: [AudioModeSlot], slot: UInt8) {
            let current = connected ? modes.first { $0.slotId == slot } : nil
            title = current?.name ?? (connected && slot == 0xFF ? "Custom" : "")
            // The status item anchors the popover. Size it for all modes, never just the current one.
            let font = NSFont.systemFont(ofSize: 12, weight: .medium)
            let widest = modes.filter { !$0.isEmptyCustomSlot }.map {
                ($0.name as NSString).size(withAttributes: [.font: font]).width
            }.max() ?? 0
            width = (connected && (widest > 0 || !title.isEmpty))
                ? min(156, max(102, ceil(widest) + QCArtwork.pair.size.width + 20))
                : 34
        }
    }

    static func showsMenu(for type: NSEvent.EventType?, modifiers: NSEvent.ModifierFlags) -> Bool {
        type == .rightMouseUp || (type == .leftMouseUp && modifiers.contains(.control))
    }

    @objc private func clicked(_ button: NSStatusBarButton) {
        let event = NSApp.currentEvent
        if Self.showsMenu(for: event?.type, modifiers: event?.modifierFlags ?? []) {
            popover.performClose(nil)
            makeMenu().popUp(positioning: nil, at: NSPoint(x: 0, y: button.bounds.maxY + 4), in: button)
        } else if popover.isShown {
            popover.performClose(nil)
        } else {
            showPopover()
        }
    }

    func showPopover() {
        guard let button = statusItem?.button, !popover.isShown else { return }
        manager.refreshLaunchAtLogin()
        let view = ControlCenterView(manager: manager) { [weak self] in self?.showWindow() }
        let controller = NSHostingController(rootView: view)
        controller.sizingOptions = [.preferredContentSize, .intrinsicContentSize]
        popover.contentViewController = controller
        NSApp.activate(ignoringOtherApps: true)
        popover.show(relativeTo: button.bounds, of: button, preferredEdge: .minY)
        popover.contentViewController?.view.window?.makeKey()
    }

    func makeMenu() -> NSMenu {
        manager.refreshLaunchAtLogin()
        let menu = NSMenu()
        menu.autoenablesItems = false
        @discardableResult
        func add(_ title: String, _ action: Selector? = nil, to parent: NSMenu? = nil) -> NSMenuItem {
            let item = (parent ?? menu).addItem(withTitle: title, action: action, keyEquivalent: "")
            item.target = self
            item.isEnabled = action != nil
            return item
        }

        if manager.connectionState.isConnected {
            add(manager.deviceInfo.productName)
            let levels = manager.battery
            var parts: [String] = []
            if levels.left == nil && levels.right == nil {
                if let combined = levels.combined { parts.append("Battery \(combined)%") }
            } else {
                if let left = levels.left { parts.append("L \(left)%") }
                if let right = levels.right { parts.append("R \(right)%") }
            }
            if let caseLevel = levels.caseLevel { parts.append("Case \(caseLevel)%") }
            if !parts.isEmpty { add(parts.joined(separator: "   ")) }
            menu.addItem(.separator())
            for mode in manager.visibleModes {
                let item = add(mode.name, #selector(selectMode(_:)))
                item.tag = Int(mode.slotId)
                item.state = mode.slotId == manager.activeModeSlot ? .on : .off
                item.image = NSImage(systemSymbolName: mode.sfSymbol, accessibilityDescription: nil)
            }
            let spatial = NSMenu()
            spatial.autoenablesItems = false
            for mode in ImmersiveAudioMode.allCases {
                let item = add(mode.label, #selector(selectImmersive(_:)), to: spatial)
                item.tag = Int(mode.rawValue)
                item.state = mode == manager.immersiveAudio ? .on : .off
            }
            let submenu = add("Immersive Audio")
            submenu.submenu = spatial
            submenu.isEnabled = true
            menu.addItem(.separator())
            add("Refresh", #selector(refresh))
        } else {
            add(manager.connectionState.statusText)
            if case .disconnected = manager.connectionState {
                add("Reconnect", #selector(refresh))
            }
        }
        add("Open Bose Control", #selector(showWindow))
        let loginItem = add("Launch at Login", #selector(toggleLaunchAtLogin))
        loginItem.state = manager.launchAtLogin ? .on : .off
        menu.addItem(.separator())
        add("Quit Bose Control", #selector(quit)).keyEquivalent = "q"
        return menu
    }

    @objc private func selectMode(_ item: NSMenuItem) {
        guard let slot = UInt8(exactly: item.tag), manager.visibleModes.contains(where: { $0.slotId == slot }) else { return }
        manager.selectMode(slot)
    }

    @objc private func selectImmersive(_ item: NSMenuItem) {
        guard let raw = UInt8(exactly: item.tag), let mode = ImmersiveAudioMode(rawValue: raw) else { return }
        manager.setImmersiveAudio(mode)
    }

    @objc private func refresh() { manager.refreshAll() }
    @objc private func toggleLaunchAtLogin() { manager.setLaunchAtLogin(!manager.launchAtLogin) }
    @objc private func quit() { NSApp.terminate(nil) }
    @objc private func showWindow() {
        popover.performClose(nil)
        openWindow()
    }
}

extension StatusMenu: NSPopoverDelegate {
    func popoverDidShow(_ notification: Notification) {
        manager.setVisible(.popover, true)
    }

    func popoverDidClose(_ notification: Notification) {
        manager.setVisible(.popover, false)
        popover.contentViewController = nil
    }
}
