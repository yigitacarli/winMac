import AppKit
import Foundation

/// A drag captured before a workspace or display transition must never
/// become a drop against a later Space/session. Native notifications are
/// injected for deterministic, non-global tests.
@MainActor
final class SnapContextGate {
    static let workspaceEvents: [Notification.Name] = [
        NSWorkspace.activeSpaceDidChangeNotification,
        NSWorkspace.sessionDidResignActiveNotification,
        NSWorkspace.sessionDidBecomeActiveNotification,
        NSWorkspace.willSleepNotification,
        NSWorkspace.didWakeNotification
    ]
    private(set) var generation: UInt64 = 0
    private var observations: [(NotificationCenter, NSObjectProtocol)] = []
    private var cancelDrag: (() -> Void)?

    func start(displayCenter: NotificationCenter, workspaceCenter: NotificationCenter,
               cancelDrag: @escaping () -> Void) {
        guard observations.isEmpty else { return }
        self.cancelDrag = cancelDrag
        func observe(_ center: NotificationCenter, _ name: Notification.Name) {
            let token = center.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.invalidate() }
            }
            observations.append((center, token))
        }
        observe(displayCenter, NSApplication.didChangeScreenParametersNotification)
        for name in Self.workspaceEvents { observe(workspaceCenter, name) }
    }

    func invalidate() {
        generation &+= 1
        cancelDrag?()
    }

    func stop() {
        for (center, token) in observations { center.removeObserver(token) }
        observations.removeAll()
        generation &+= 1
        cancelDrag = nil
    }
    func isCurrent(_ captured: UInt64) -> Bool { captured == generation }
}
