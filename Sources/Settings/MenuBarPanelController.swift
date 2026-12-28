import AppKit
import SwiftUI

/// Distinguishes a status-button click that already closed the popover from a
/// later click that should open it; no global mouse monitor is needed.
struct PanelClickGate {
    private var closingEvent: Int?
    mutating func recordAnchorClose(event: Int) { closingEvent = event }
    mutating func suppressToggle(for event: Int?) -> Bool {
        defer { closingEvent = nil }
        guard let event else { return false }
        return closingEvent == event
    }
}

/// One transient popover for the lifetime of the agent. The tab model survives
/// every close; no window, menu, or service lifecycle is owned here.
@MainActor
final class MenuBarPanelController: NSObject, NSPopoverDelegate {
    let selection = PanelSelection()
    private lazy var popover: NSPopover = {
        let popover = NSPopover()
        popover.behavior = .transient
        popover.animates = !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
        let hosting = NSHostingController(rootView: LiveSettingsPanel(selection: selection, close: { [weak self] in self?.close() },
            closeForCapture: { [weak self] in self?.closeForCapture() }))
        hosting.sizingOptions = [.preferredContentSize]
        popover.contentViewController = hosting
        popover.contentSize = hosting.sizeThatFits(in: NSSize(width: 388, height: 700))
        popover.delegate = self
        return popover
    }()
    private weak var anchor: NSStatusBarButton?
    private var clickGate = PanelClickGate()

    func toggle(relativeTo button: NSStatusBarButton) {
        // Transient popovers can close on the same outside click that invokes
        // the status button. Don't reopen on that event.
        if clickGate.suppressToggle(for: NSApp.currentEvent?.eventNumber) { return }
        if popover.isShown { close() } else { show(relativeTo: button) }
    }

    func show(relativeTo button: NSStatusBarButton) {
        guard !popover.isShown else { return }
        if ScreenCaptureController.shared.prepareForMenu() { selection.tab = .screen }
        anchor = button
        let focusFromKeyboard = !PanelInputOrigin.isPointer(NSApp.currentEvent?.type)
        popover.animates = !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
        selection.updateViewport(visibleHeight: button.window?.screen?.visibleFrame.height)
        selection.refreshAppCatalog()
        // Anchor to the menu bar of the actual status-item screen, not NSScreen.main.
        popover.show(relativeTo: button.bounds, of: button, preferredEdge: .minY)
        NSWorkspace.shared.notificationCenter.addObserver(self, selector: #selector(accessibilityDisplayChanged),
            name: NSWorkspace.accessibilityDisplayOptionsDidChangeNotification, object: nil)
        for name in [NSWorkspace.didLaunchApplicationNotification, NSWorkspace.didTerminateApplicationNotification] {
            NSWorkspace.shared.notificationCenter.addObserver(self, selector: #selector(applicationInventoryChanged),
                name: name, object: nil)
        }
        NSApp.activate(ignoringOtherApps: true)
        popover.contentViewController?.view.window?.makeKey()
        // AppKit can restore an old first responder when the same popover is
        // reopened. Request SwiftUI focus after the key-window transition.
        DispatchQueue.main.async { [weak self] in
            guard let self, self.popover.isShown else { return }
            self.selection.requestSelectedTabFocus(keyboard: focusFromKeyboard)
        }
    }

    func close() {
        if popover.isShown { popover.performClose(nil) }
    }

    func beginCapture() { ScreenCaptureController.shared.begin(closePanel: { [weak self] in self?.closeForCapture() }) }

    private func closeForCapture() {
        // Do not leave a transitioning settings popover over the selection.
        popover.animates = false
        if popover.isShown { popover.close() }
    }

    @objc private func accessibilityDisplayChanged() {
        popover.animates = !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
    }

    @objc private func applicationInventoryChanged() {
        if selection.tab == .autoQuit { selection.refreshAppCatalog() }
    }

    func popoverDidClose(_ notification: Notification) {
        CaptureHotKeyManager.shared.cancelRecording()
        NSWorkspace.shared.notificationCenter.removeObserver(self,
            name: NSWorkspace.accessibilityDisplayOptionsDidChangeNotification, object: nil)
        for name in [NSWorkspace.didLaunchApplicationNotification, NSWorkspace.didTerminateApplicationNotification] {
            NSWorkspace.shared.notificationCenter.removeObserver(self, name:name, object:nil)
        }
    }

    func popoverWillClose(_ notification: Notification) {
        guard let button = anchor, let window = button.window,
              let event = NSApp.currentEvent, event.type == .leftMouseDown,
              window.convertToScreen(button.convert(button.bounds, to: nil)).contains(NSEvent.mouseLocation)
        else { return }
        clickGate.recordAnchorClose(event: event.eventNumber)
    }
}
