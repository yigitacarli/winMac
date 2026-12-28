import Cocoa
import SwiftUI
import Combine

@MainActor
public final class AppDelegate: NSObject, NSApplicationDelegate {
    private var statusItem: NSStatusItem?
    private var cancellables = Set<AnyCancellable>()
    private let panel = MenuBarPanelController()

    public func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.setActivationPolicy(.accessory)
        let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        statusItem = item
        if let button = item.button {
            button.image = Self.menuBarIcon()
            button.image?.isTemplate = true
            button.target = self
            button.action = #selector(togglePanel)
            button.sendAction(on: [.leftMouseDown])
            button.setAccessibilityLabel(L10n.text("winMac ayarları"))
        }

        let screenHotKey = CaptureHotKeyManager.shared
        screenHotKey.start { [weak self] in self?.panel.beginCapture() }
        AppSettings.shared.$screenCaptureShortcut
            .sink { chord in MainActor.assumeIsolated { screenHotKey.update(chord) } }
            .store(in: &cancellables)
        FeatureRuntime.shared.$isPaused
            .sink { paused in MainActor.assumeIsolated { screenHotKey.setPaused(paused) } }
            .store(in: &cancellables)
        if AppSettings.shared.screenCaptureShortcut != nil { ScreenCaptureController.shared.refreshPermission() }

        PermissionsManager.shared.$hasAccessibilityPermission
            .sink { trusted in
                // PermissionsManager only publishes on the main actor. React
                // synchronously so a later pause cannot be undone by a queued grant.
                MainActor.assumeIsolated { FeatureRuntime.shared.setTrusted(trusted) }
            }
            .store(in: &cancellables)
    }

    @objc private func togglePanel() {
        guard let button = statusItem?.button else { return }
        panel.toggle(relativeTo: button)
    }

    public func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        if let button = statusItem?.button { panel.show(relativeTo: button) }
        return true
    }

    public func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { false }

    public func applicationWillTerminate(_ notification: Notification) {
        CaptureHotKeyManager.shared.stop()
        PermissionsManager.shared.stopPolling()
        FeatureRuntime.shared.shutdown()
        cancellables.removeAll()
        panel.close()
    }

    /// The approved Akış silhouette, drawn as a native monochrome template.
    static func menuBarIcon() -> NSImage {
        let size = NSSize(width: 18, height: 18)
        let image = NSImage(size: size, flipped: true) { _ in
            let k = size.width / 32
            func p(_ x: CGFloat, _ y: CGFloat) -> NSPoint {
                NSPoint(x: (x + 0.5) * k, y: (y + 2.5) * k)
            }
            let flow = NSBezierPath()
            flow.move(to: p(4,23)); flow.line(to: p(9,23))
            flow.curve(to: p(14,18), controlPoint1: p(12,23), controlPoint2: p(14,21))
            flow.line(to: p(14,14))
            flow.curve(to: p(19,9), controlPoint1: p(14,11), controlPoint2: p(16,9))
            flow.line(to: p(27,9))
            flow.move(to: p(22,4)); flow.line(to: p(27,9)); flow.line(to: p(22,14))
            flow.lineWidth = 2.8 * k
            flow.lineCapStyle = .round
            flow.lineJoinStyle = .round
            NSColor.black.setStroke(); flow.stroke()
            return true
        }
        image.isTemplate = true
        return image
    }
}
