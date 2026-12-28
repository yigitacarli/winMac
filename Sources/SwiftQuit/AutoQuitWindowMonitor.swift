import ApplicationServices
import Foundation

/// Native equivalent of SwiftQuit's WindowDestroyedEvent + knownWindows.
/// All AX queries are read-only and window notifications are scoped to a
/// process launch identity. An unsupported observer never arms auto-quit.
@MainActor
final class AutoQuitWindowMonitor {
    private struct AXIdentity: Hashable {
        let element: AXUIElement
        static func == (lhs: Self, rhs: Self) -> Bool { CFEqual(lhs.element, rhs.element) }
        func hash(into hasher: inout Hasher) { hasher.combine(CFHash(element)) }
    }

    private final class Watch {
        let identity: AutoQuitProcessIdentity
        let application: AXUIElement
        let observer: AXObserver
        var windows: [AutoQuitWindowID: AXUIElement] = [:]

        init(identity: AutoQuitProcessIdentity, application: AXUIElement, observer: AXObserver) {
            self.identity = identity
            self.application = application
            self.observer = observer
        }
    }

    private static let appNotifications = [kAXWindowCreatedNotification]
    private static let windowNotifications = [kAXUIElementDestroyedNotification, kAXWindowMiniaturizedNotification,
                                              kAXWindowDeminiaturizedNotification, kAXWindowResizedNotification]
    // Sheet notification is not advertised by every AX provider; actual
    // attached-child classification still blocks any observed sheet.
    private static let optionalWindowNotifications = [kAXSheetCreatedNotification]
    private var watches: [AutoQuitProcessIdentity: Watch] = [:]
    private var creationHints: [AutoQuitProcessIdentity: AXUIElement] = [:]
    private let event: (AutoQuitWindowEvent, AutoQuitProcessIdentity) -> Void
    private let coverageChanged: (Bool) -> Void
    private var coverageFailures = Set<AutoQuitProcessIdentity>()

    init(coverageChanged: @escaping (Bool) -> Void = { _ in },
         event: @escaping (AutoQuitWindowEvent, AutoQuitProcessIdentity) -> Void) {
        self.event = event
        self.coverageChanged = coverageChanged
    }

    private func setFailure(_ identity: AutoQuitProcessIdentity, failed: Bool) {
        let previouslyLimited = !coverageFailures.isEmpty
        if failed { coverageFailures.insert(identity) }
        else { coverageFailures.remove(identity) }
        if previouslyLimited != !coverageFailures.isEmpty { coverageChanged(!coverageFailures.isEmpty) }
    }

    func inspect(_ identity: AutoQuitProcessIdentity) -> AutoQuitWindowObservation {
        let deadline = ProcessInfo.processInfo.systemUptime + 0.10
        let app = AXUIElementCreateApplication(identity.pid)
        let observation = AutoQuitWindowEnrollment.inspect(
            ensureApplicationWatch: { self.watch(identity, app: app, deadline: deadline) != nil },
            resetWatch: { self.removeWatch(identity) },
            registeredWindows: { Set(self.watches[identity]?.windows.keys.map { $0 } ?? []) },
            inventory: { self.inventory(app: app, identity: identity, deadline: deadline) },
            register: { id, window in
                guard let watch = self.watches[identity] else { return false }
                return self.register(window, id: id, watch: watch, deadline: deadline)
            },
            withinBudget: { ProcessInfo.processInfo.systemUptime < deadline })
        setFailure(identity, failed: observation == .unknown)
        return observation
    }

    private func inventory(app: AXUIElement, identity: AutoQuitProcessIdentity,
                           deadline: TimeInterval) -> AutoQuitWindowInventory<AXUIElement> {
        guard setTimeout(app, deadline: deadline) else { return .unknown }
        var value: CFTypeRef?
        guard AXUIElementCopyAttributeValue(app, kAXWindowsAttribute as CFString, &value) == .success,
              var windows = value as? [AXUIElement] else { return .unknown }
        // Swindler registers the created window itself. AX's list can lag
        // the callback. A live, same-PID window element from this exact
        // current observer is positive evidence, but only if it passes
        // the full real-window classifier and destroy registration below.
        if let hint = creationHints[identity], !windows.contains(where: { CFEqual($0, hint) }) {
            guard setTimeout(hint, deadline: deadline) else { return .unknown }
            var owner: pid_t = 0, role: CFTypeRef?
            guard AXUIElementGetPid(hint, &owner) == .success, owner == identity.pid,
                  AXUIElementCopyAttributeValue(hint, kAXRoleAttribute as CFString, &role) == .success,
                  let name = role as? String else { return .unknown }
            if name == kAXWindowRole as String { windows.append(hint) }
            else if name != kAXApplicationRole as String { return .protected }
        }
        guard windows.count <= 32 else { return .protected }
        var observed = [AutoQuitWindowID: AXUIElement]()
        for window in windows {
            guard setTimeout(window, deadline: deadline) else { return .unknown }
            switch classifyWindow(window, pid: identity.pid, deadline: deadline) {
            case .protected: return .protected
            case .unknown: return .unknown
            case .real:
                let id = AutoQuitWindowID(token: AnyHashable(AXIdentity(element: window)))
                observed[id] = window
            }
        }
        return .real(observed)
    }

    private func setTimeout(_ element: AXUIElement, deadline: TimeInterval) -> Bool {
        let remaining = deadline - ProcessInfo.processInfo.systemUptime
        return remaining > 0 && AXUIElementSetMessagingTimeout(element, Float(min(0.05, remaining))) == .success
    }

    private func classifyWindow(_ window: AXUIElement, pid: Int32,
                                deadline: TimeInterval) -> AutoQuitSafety.WindowClassification {
        var owner: pid_t = 0
        guard AXUIElementGetPid(window, &owner) == .success, owner == pid else { return .unknown }
        // Multiple attributes in one read; no titles, document data or
        // user content. A modal standard window (save prompt) is not armable.
        var values: CFArray?
        guard AXUIElementCopyMultipleAttributeValues(window,
              [kAXRoleAttribute, kAXSubroleAttribute, kAXMinimizedAttribute, kAXModalAttribute, kAXSizeAttribute,
               kAXChildrenAttribute, "AXFullScreen"] as CFArray, [], &values) == .success,
              let fields = values as? [Any], fields.count == 7 else { return .unknown }
        let role = fields[0] as? String, subrole = fields[1] as? String
        let minimized = fields[2] as? Bool, modal = fields[3] as? Bool
        let fullScreen = fields[6] as? Bool
        if let role, let subrole, role != "AXWindow" || subrole != "AXStandardWindow" { return .protected }
        if minimized == true || modal == true || fullScreen == true { return .protected }
        let rawSize = fields[4] as CFTypeRef
        var size = CGSize.zero
        guard CFGetTypeID(rawSize) == AXValueGetTypeID(),
              AXValueGetValue(rawSize as! AXValue, .cgSize, &size) else { return .unknown }
        // AX errors/no-value/unsupported are unknown, not a nonmodal or
        // non-fullscreen window. Don't arm from ambiguous attributes.
        let attached = attachedDialog(fields[5], deadline: deadline)
        return AutoQuitSafety.classifyWindow(owner: owner, expected: pid,
            role: role, subrole: subrole, minimized: minimized, modal: modal,
            attachedDialog: attached, fullScreen: fullScreen, size: size)
    }

    /// Inspect the documented first-order AXChildren roles only. A real
    /// standard window can contain an attached sheet while its own AXModal is
    /// false. Missing children, roles or an exhausted budget block arming.
    private func attachedDialog(_ value: Any, deadline: TimeInterval) -> Bool? {
        guard let children = value as? [AXUIElement], children.count <= 24 else { return nil }
        var roles = [String]()
        for child in children {
            guard setTimeout(child, deadline: deadline) else { return nil }
            var role: CFTypeRef?
            guard AXUIElementCopyAttributeValue(child, kAXRoleAttribute as CFString, &role) == .success,
                  let name = role as? String else { return nil }
            roles.append(name)
            if AutoQuitSafety.hasAttachedDialog(roles: roles) == true { return true }
        }
        return AutoQuitSafety.hasAttachedDialog(roles: roles)
    }

    private func watch(_ identity: AutoQuitProcessIdentity, app: AXUIElement, deadline: TimeInterval) -> Watch? {
        if let existing = watches[identity] { return existing }
        for old in Array(watches.keys) where old.pid == identity.pid { remove(old) }
        var observer: AXObserver?
        let status = AXObserverCreate(identity.pid, { observer, element, notification, refcon in
            guard let refcon else { return }
            let monitor = Unmanaged<AutoQuitWindowMonitor>.fromOpaque(refcon).takeUnretainedValue()
            // The observer run-loop source is installed on the main loop.
            MainActor.assumeIsolated {
                monitor.receive(observer, element: element, notification: notification as String)
            }
        }, &observer)
        guard status == .success, let observer else { return nil }
        let watch = Watch(identity: identity, application: app, observer: observer)
        let refcon = Unmanaged.passUnretained(self).toOpaque()
        for notification in Self.appNotifications {
            guard setTimeout(app, deadline: deadline),
                  AXObserverAddNotification(observer, app, notification as CFString, refcon) == .success else { return nil }
        }
        watches[identity] = watch
        CFRunLoopAddSource(CFRunLoopGetMain(), AXObserverGetRunLoopSource(observer), .commonModes)
        return watch
    }

    private func register(_ window: AXUIElement, id: AutoQuitWindowID, watch: Watch, deadline: TimeInterval) -> Bool {
        let refcon = Unmanaged.passUnretained(self).toOpaque()
        for notification in Self.windowNotifications {
            let status = setTimeout(window, deadline: deadline)
                ? AXObserverAddNotification(watch.observer, window, notification as CFString, refcon)
                : .cannotComplete
            guard status == .success || status == .notificationAlreadyRegistered else { return false }
        }
        for notification in Self.optionalWindowNotifications {
            guard setTimeout(window, deadline: deadline) else { return false }
            let status = AXObserverAddNotification(watch.observer, window, notification as CFString, refcon)
            guard status == .success || status == .notificationAlreadyRegistered ||
                  status == .notificationUnsupported else { return false }
        }
        watch.windows[id] = window
        return true
    }

    private func receive(_ observer: AXObserver, element: AXUIElement, notification: String) {
        guard let watch = watches.values.first(where: { CFEqual($0.observer, observer) }) else { return }
        if notification == kAXUIElementDestroyedNotification as String {
            let id = AutoQuitWindowID(token: AnyHashable(AXIdentity(element: element)))
            guard watch.windows.removeValue(forKey: id) != nil else {
                // Callback can arrive during registration before the
                // dictionary commit. Never accept a stale positive result.
                event(.invalidated, watch.identity)
                return
            }
            event(.destroyed(id), watch.identity)
        } else if notification == kAXWindowCreatedNotification as String {
            // Scoped to this synchronous callback, never retain a stale
            // created element into a deferred/poll registration.
            creationHints[watch.identity] = element
            defer { creationHints.removeValue(forKey: watch.identity) }
            event(.created, watch.identity)
        } else if notification == kAXWindowDeminiaturizedNotification as String {
            event(.restored, watch.identity)
        } else {
            // Miniaturizing, resizing/fullscreen transitions, sheets, even
            // if undone before the next poll, invalidate pending evidence.
            event(.invalidated, watch.identity)
        }
    }

    func retain(_ identities: Set<AutoQuitProcessIdentity>) {
        for old in Set(watches.keys).union(coverageFailures) where !identities.contains(old) { remove(old) }
    }

    func remove(_ identity: AutoQuitProcessIdentity) {
        removeWatch(identity)
        creationHints.removeValue(forKey: identity)
        setFailure(identity, failed: false)
    }

    private func removeWatch(_ identity: AutoQuitProcessIdentity) {
        guard let watch = watches.removeValue(forKey: identity) else { return }
        CFRunLoopRemoveSource(CFRunLoopGetMain(), AXObserverGetRunLoopSource(watch.observer), .commonModes)
        // Release the observer and its window references together. Even if
        // a stale notification exists, the source is detached and the watch
        // no longer matches receive(). Avoid repeated remote unregister calls.
    }
}
