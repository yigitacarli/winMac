// MIT License
// Copyright (c) 2019-2026 Ryan Hanson
// Based on Spectacle, Copyright (c) 2017 Eric Czarny
// Frame-write ordering adapted from Rectangle AccessibilityElement.swift.
// See NOTICE and LICENSES/Rectangle-MIT.txt.

import AppKit
import ApplicationServices
import Darwin

@MainActor
enum SnapWindowAccess {
    private struct AXIdentity: Hashable {
        let element: AXUIElement
        static func == (lhs: Self, rhs: Self) -> Bool { CFEqual(lhs.element, rhs.element) }
        func hash(into hasher: inout Hasher) { hasher.combine(CFHash(element)) }
    }

    static func screens() -> [SnapScreen] {
        NSScreen.screens.compactMap {
            guard let number = $0.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber else { return nil }
            return .init(id: number.uint32Value, frame: $0.frame, visibleFrame: $0.visibleFrame)
        }
    }

    private static var lookupWarming = false
    private static var lookupWarm = false

    /// WindowServer metadata has a measured first-call setup cost. Pay it
    /// once, asynchronously on feature enable, never on the input callback.
    /// No cached result, polling, or persistent metadata; a down during
    /// this short warm-up passes through without snap rather than stalling.
    static func prepareClickSeedLookup() {
        guard !lookupWarm, !lookupWarming else { return }
        lookupWarming = true
        DispatchQueue.global(qos: .utility).async {
            _ = CGWindowListCopyWindowInfo([.optionOnScreenOnly,.excludeDesktopElements],kCGNullWindowID)
            DispatchQueue.main.async {
                lookupWarm = true
                lookupWarming = false
            }
        }
    }

    /// Pin the actual WindowServer window *before* forwarding mouse-down to
    /// the native app. Do not perform any remote AX call in the input tap.
    /// A HID event's optional target metadata is not an authorization to
    /// select another window: only the unoccluded click-time snapshot is.
    static func clickSeed(at point: CGPoint, eventNumber: CGWindowID?, eventTarget: Int64) -> SnapDragSeed? {
        guard lookupWarm else { SnapRouteDiagnostics.mark(.budgetExpired); return nil }
        let started = ProcessInfo.processInfo.systemUptime
        guard AXIsProcessTrusted(), let primaryMaxY = NSScreen.screens.first?.frame.maxY else {
            SnapRouteDiagnostics.mark(.featureDisabled); return nil
        }
        guard !NSApp.windows.contains(where: { $0.isVisible && !$0.ignoresMouseEvents && $0.frame.contains(point) }) else {
            SnapRouteDiagnostics.mark(.ownWindow); return nil
        }
        guard let list = copyClickWindowList() else { SnapRouteDiagnostics.mark(.windowListMissing); return nil }
        guard let candidate = SnapClickCapture.topmost(at: WindowCalculation.flipped(point, primaryMaxY: primaryMaxY),
                                                       windows: list) else {
            SnapRouteDiagnostics.mark(.noTopmostCandidate); return nil
        }
        guard let app = NSRunningApplication(processIdentifier: candidate.pid), allowed(app),
              let launch = app.launchDate, launch.timeIntervalSinceReferenceDate.isFinite else {
            SnapRouteDiagnostics.mark(.candidateIdentityUnavailable); return nil
        }
        guard ProcessInfo.processInfo.systemUptime - started <= SnapClickCapture.budget else {
            SnapRouteDiagnostics.mark(.budgetExpired); return nil
        }
        // The raw pre-dispatch HID window field is a hint, not a stable
        // WindowServer identity (it can be zero or stale). Never use it to
        // override the independently proven *topmost* candidate.
        if let eventNumber, eventNumber != candidate.number { SnapRouteDiagnostics.mark(.eventIDMismatch) }
        guard SnapClickCapture.acceptsEventMetadata(candidate: candidate,
            point: WindowCalculation.flipped(point, primaryMaxY: primaryMaxY), windows: list,
            eventNumber: eventNumber, eventTarget: eventTarget) else {
            SnapRouteDiagnostics.mark(.seedIdentityMismatch); return nil
        }
        let seed = SnapDragSeed(pid:candidate.pid,launch:launch,number:candidate.number,
                     frame:WindowCalculation.flipped(candidate.bounds,primaryMaxY:primaryMaxY),
                     requiresCorrelatedMotion:candidate.skippedVerifiedDockCover)
        // The known cover alone is not proof that the underlying window
        // receives a drag (e.g. Mission Control). Require a titlebar start
        // plus native movement correlation later in SnapEngine.
        guard !seed.requiresCorrelatedMotion || seed.permitsRetry(from:point) else {
            SnapRouteDiagnostics.mark(.seedRejected); return nil
        }
        return seed
    }

    /// Rectangle first matches AXWindows by WindowServer id. This avoids a
    /// provider-dependent hit-test/parent chain and still resolves the pinned
    /// window after it has moved away from the original click. No global AX
    /// hit-test, unrelated focused window, or guessed geometry fallback.
    static func pinnedWindow(_ seed: SnapDragSeed) -> SnapWindowHandle? {
        let deadline = ProcessInfo.processInfo.systemUptime + SnapClickCapture.budget
        func remaining() -> TimeInterval? {
            let value = deadline - ProcessInfo.processInfo.systemUptime
            return value > 0 && value.isFinite ? value : nil
        }
        func timeout(_ element: AXUIElement) -> Bool {
            guard let seconds = remaining() else { return false }
            return AXUIElementSetMessagingTimeout(element, Float(seconds)) == .success
        }
        func currentCandidate() -> SnapClickCapture.WindowInfo? {
            guard let rows = copyClickWindowList(), remaining() != nil else { return nil }
            let matches = rows.filter { $0.number == seed.number }
            guard matches.count == 1, let info = matches.first, info.pid == seed.pid, info.layer == 0,
                  let alpha = info.alpha, alpha.isFinite, alpha > 0,
                  let bounds = info.bounds, WindowCalculation.valid(bounds),
                  WindowCalculation.sameSize(bounds.size, seed.frame.size) else { return nil }
            return info
        }
        guard AXIsProcessTrusted(), let app = NSRunningApplication(processIdentifier: seed.pid),
              allowed(app), app.launchDate == seed.launch, currentCandidate() != nil,
              let getWindowNumber else { SnapRouteDiagnostics.mark(.seedIdentityMismatch); return nil }
        let application = AXUIElementCreateApplication(seed.pid)
        guard timeout(application) else { return nil }
        var list: CFArray?
        guard AXUIElementCopyAttributeValues(application, kAXWindowsAttribute as CFString, 0, 32, &list) == .success,
              let windows = list as? [AXUIElement], !windows.isEmpty, remaining() != nil else {
            SnapRouteDiagnostics.mark(.ancestorUnavailable); return nil
        }
        var match: AXUIElement?
        for window in windows {
            guard timeout(window) else { SnapRouteDiagnostics.mark(.budgetExpired); return nil }
            var pid: pid_t = 0
            guard AXUIElementGetPid(window, &pid) == .success, pid == seed.pid else { continue }
            var number: CGWindowID = kCGNullWindowID
            guard getWindowNumber(window, &number) == 0, number == seed.number else { continue }
            guard match == nil else { SnapRouteDiagnostics.mark(.nativeIDMismatch); return nil }
            match = window
        }
        guard let window = match else { SnapRouteDiagnostics.mark(.nativeIDUnavailable); return nil }
        guard remaining() != nil, currentCandidate() != nil, isLive(.init(pid: seed.pid, launchDate: seed.launch,
                                                   token: AnyHashable(AXIdentity(element: window)))),
              remaining() != nil,
              AXUIElementSetMessagingTimeout(window, 0.05) == .success else {
            SnapRouteDiagnostics.mark(.finalIdentityMismatch); return nil
        }
        SnapRouteDiagnostics.mark(.captureResolved)
        let id = SnapWindowIdentity(pid: seed.pid, launchDate: seed.launch, token: AnyHashable(AXIdentity(element: window)))
        return makeHandle(window, id: id, number: seed.number)
    }

    /// Rectangle obtains a WindowServer candidate first. Never hit-test the
    /// system-wide AX object on the main queue: its timeout mutates global AX
    /// process state, and an unresponsive provider can stall every click.
    static func window(at point: CGPoint, matching seed: SnapDragSeed? = nil,
                       eventNumber: CGWindowID? = nil, onSeed: (SnapDragSeed) -> Void = { _ in }) -> SnapWindowHandle? {
        guard AXIsProcessTrusted(), let primaryMaxY = NSScreen.screens.first?.frame.maxY,
              !NSApp.windows.contains(where: { $0.isVisible && !$0.ignoresMouseEvents && $0.frame.contains(point) })
        else { return nil }
        let quartz = WindowCalculation.flipped(point, primaryMaxY: primaryMaxY)
        func setTimeout(_ element: AXUIElement, _ remaining: TimeInterval) -> Bool {
            remaining.isFinite && remaining > 0 &&
                AXUIElementSetMessagingTimeout(element, Float(remaining)) == .success
        }
        func elementPID(_ element: AXUIElement) -> pid_t? {
            var pid: pid_t = 0
            return AXUIElementGetPid(element, &pid) == .success && pid > 0 ? pid : nil
        }
        func values(_ element: AXUIElement, _ names: [String], _ remaining: TimeInterval) -> [Any]? {
            guard setTimeout(element, remaining) else { return nil }
            var result: CFArray?
            guard AXUIElementCopyMultipleAttributeValues(element, names as CFArray, [], &result) == .success,
                  let array = result as? [Any], array.count == names.count else { return nil }
            return array
        }
        var pinned: SnapDragSeed?
        var retryable = false
        guard let capture = SnapClickCapture.resolve(point: quartz,
            admit: { candidate, launch in
                guard eventNumber.map({ $0 == candidate.number }) ?? true else { return false }
                if let seed {
                    guard candidate.pid == seed.pid, candidate.number == seed.number, launch == seed.launch,
                          WindowCalculation.sameSize(candidate.bounds.size, seed.frame.size) else { return false }
                }
                pinned = .init(pid: candidate.pid, launch: launch, number: candidate.number,
                             frame: WindowCalculation.flipped(candidate.bounds, primaryMaxY: primaryMaxY))
                return true
            }, retryable: { retryable = true }, allowTranslation: seed != nil,
            clock: { ProcessInfo.processInfo.systemUptime },
            windows: { copyClickWindowList() },
            launch: { pid in
                guard AXIsProcessTrusted(), let app = NSRunningApplication(processIdentifier: pid),
                      allowed(app) else { return nil }
                return app.launchDate
            },
            hit: { pid, point, remaining in
                let app = AXUIElementCreateApplication(pid)
                guard setTimeout(app, remaining) else { return nil }
                var hit: AXUIElement?
                return AXUIElementCopyElementAtPosition(app, Float(point.x), Float(point.y), &hit) == .success ? hit : nil
            },
            pidOf: elementPID,
            node: { element, remaining in
                guard let array = values(element, [kAXRoleAttribute, kAXParentAttribute], remaining),
                      let role = array[0] as? String else { return nil }
                let parent = CFGetTypeID(array[1] as CFTypeRef) == AXUIElementGetTypeID()
                    ? (array[1] as! AXUIElement) : nil
                return .init(role: role, parent: parent)
            },
            sameElement: { CFEqual($0, $1) },
            frame: { element, remaining in
                guard let array = values(element, [kAXPositionAttribute, kAXSizeAttribute], remaining),
                      CFGetTypeID(array[0] as CFTypeRef) == AXValueGetTypeID(),
                      CFGetTypeID(array[1] as CFTypeRef) == AXValueGetTypeID() else { return nil }
                var position = CGPoint.zero
                var size = CGSize.zero
                guard AXValueGetValue(array[0] as! AXValue, .cgPoint, &position),
                      AXValueGetValue(array[1] as! AXValue, .cgSize, &size) else { return nil }
                return CGRect(origin: position, size: size)
            },
            number: { element, remaining in
                guard let getWindowNumber else { return .unavailable }
                guard setTimeout(element, remaining) else { return .invalid }
                var number: CGWindowID = kCGNullWindowID
                guard getWindowNumber(element, &number) == 0, number != kCGNullWindowID else { return .unavailable }
                return .known(number)
            }) else {
            if retryable, let pinned { onSeed(pinned) }
            return nil
        }
        let id = SnapWindowIdentity(pid: capture.candidate.pid, launchDate: capture.launch,
                                    token: AnyHashable(AXIdentity(element: capture.element)))
        // Restore the existing timeout on just this retained AX handle for
        // subsequent reads/writes, never on AXUIElementCreateSystemWide().
        guard AXUIElementSetMessagingTimeout(capture.element, 0.05) == .success else {
            if let pinned { onSeed(pinned) }; return nil
        }
        if let pinned { onSeed(pinned) }
        return makeHandle(capture.element, id: id, number: capture.candidate.number)
    }

    private static func copyClickWindowList() -> [SnapClickCapture.WindowInfo]? {
        guard let list = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements],
                                                   kCGNullWindowID) as? [[String: Any]] else { return nil }
        // Rectangle excludes Dock/WindowManager from candidate discovery.
        // Native diagnosis on macOS found a canonical Dock layer-20 surface
        // whose positive-alpha bounds cover an entire display. Preserve the
        // stricter occlusion policy except for that exact compositor record.
        let displayBounds = NSScreen.screens.compactMap {
            ($0.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber)
                .map { CGDisplayBounds($0.uint32Value) }
        }
        // Preserve ordering AND malformed entries: an inconclusive covering
        // record cannot silently become an authorized lower window.
        return list.map { info in
            let bounds = (info[kCGWindowBounds as String] as? NSDictionary).flatMap { CGRect(dictionaryRepresentation: $0) }
            let alpha = info[kCGWindowAlpha as String] as? Double
            let layer = info[kCGWindowLayer as String] as? Int
            let pid = info[kCGWindowOwnerPID as String] as? pid_t
            let number = info[kCGWindowNumber as String] as? CGWindowID
            var verifiedDockCover = false
            // Only the exact layer/alpha/display geometry merits looking up
            // the potential *system* owner. No arbitrary app-name filtering.
            if layer == 20, alpha == 1, let bounds,
               displayBounds.contains(where: { WindowCalculation.matches($0, bounds) }),
               let pid, pid > 0, let app = NSRunningApplication(processIdentifier: pid), !app.isTerminated {
                verifiedDockCover = SnapClickCapture.isDockCompositorCover(
                    bounds: bounds, alpha: alpha, layer: layer, bundleID: app.bundleIdentifier,
                    bundlePath: app.bundleURL?.path, displayBounds: displayBounds)
            }
            return .init(bounds: bounds, alpha: alpha, layer: layer, pid: pid, number: number,
                         verifiedDockCompositorCover: verifiedDockCover)
        }
    }

    static func focusedWindow() -> SnapWindowHandle? {
        guard AXIsProcessTrusted(), let app = NSWorkspace.shared.frontmostApplication, allowed(app) else { return nil }
        let element = AXUIElementCreateApplication(app.processIdentifier)
        _ = AXUIElementSetMessagingTimeout(element, 0.05)
        guard let window = elementAttribute(element, kAXFocusedWindowAttribute) else { return nil }
        return handle(window)
    }

    private static func allowed(_ app: NSRunningApplication) -> Bool {
        !app.isTerminated && !app.isHidden && app.activationPolicy == .regular &&
        app.processIdentifier != ProcessInfo.processInfo.processIdentifier &&
        !SnapEngine.isExcluded(bundleID: app.bundleIdentifier ?? "", name: app.localizedName ?? "")
    }

    private static func handle(_ window: AXUIElement) -> SnapWindowHandle? {
        var pid: pid_t = 0
        guard AXUIElementGetPid(window, &pid) == .success, pid > 0,
              let app = NSRunningApplication(processIdentifier: pid), allowed(app) else { return nil }
        _ = AXUIElementSetMessagingTimeout(window, 0.05)
        let id = SnapWindowIdentity(pid: pid, launchDate: app.launchDate, token: AnyHashable(AXIdentity(element: window)))
        let number = windowNumber(for: window, pid: pid)
        return makeHandle(window, id: id, number: number)
    }

    private static func makeHandle(_ window: AXUIElement, id: SnapWindowIdentity,
                                   number: CGWindowID?) -> SnapWindowHandle {
        .init(id: id, read: { state(window, id: id) },
                     write: { writeFrame($0, to: window, id: id, windowNumber: number) },
                     windowNumber: number,
                     writeDuringDrag: { writeFrame($0, to: window, id: id, windowNumber: number, adjustSizeFirst: false) })
    }

    // Rectangle Utilities/AXExtension.swift:getWindowId uses the AX window
    // number SPI. Resolve dynamically so an unavailable symbol falls back
    // safely rather than causing a link/launch failure.
    private typealias GetWindowNumber = @convention(c) (AXUIElement, UnsafeMutablePointer<CGWindowID>) -> Int32
    private static let getWindowNumber: GetWindowNumber? = {
        guard let handle = dlopen("/System/Library/Frameworks/ApplicationServices.framework/ApplicationServices", RTLD_LAZY),
              let symbol = dlsym(handle, "_AXUIElementGetWindow") else { return nil }
        return unsafeBitCast(symbol, to: GetWindowNumber.self)
    }()

    private static func windowNumber(for window: AXUIElement, pid: pid_t) -> CGWindowID? {
        var number: CGWindowID = kCGNullWindowID
        if let getWindowNumber, getWindowNumber(window, &number) == 0, number != kCGNullWindowID {
            return number
        }
        return rawFrame(window).flatMap { uniqueWindowNumber(pid: pid, raw: $0) }
    }

    /// Rectangle getWindowId matches PID/frame. Require a unique public
    /// WindowServer match, rather than the upstream first-match fallback.
    private static func uniqueWindowNumber(pid: pid_t, raw: CGRect) -> CGWindowID? {
        guard let list = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements],
                                                   kCGNullWindowID) as? [[String: Any]] else { return nil }
        let candidates = list.compactMap { info -> CGWindowID? in
            guard info[kCGWindowOwnerPID as String] as? pid_t == pid,
                  info[kCGWindowLayer as String] as? Int == 0,
                  let bounds = info[kCGWindowBounds as String] as? NSDictionary,
                  let frame = CGRect(dictionaryRepresentation: bounds),
                  WindowCalculation.matches(frame, raw),
                  let number = info[kCGWindowNumber as String] as? CGWindowID,
                  number != kCGNullWindowID else { return nil }
            return number
        }
        return candidates.count == 1 ? candidates[0] : nil
    }

    private static func isLive(_ id: SnapWindowIdentity) -> Bool {
        guard AXIsProcessTrusted(), let app = NSRunningApplication(processIdentifier: id.pid),
              allowed(app), app.launchDate == id.launchDate else { return false }
        return true
    }

    private static func state(_ window: AXUIElement, id: SnapWindowIdentity) -> SnapWindowState? {
        guard isLive(id), let primaryMaxY = NSScreen.screens.first?.frame.maxY,
              attribute(window, kAXRoleAttribute) as? String == kAXWindowRole as String,
              let fullScreen = fullScreenState(window),
              let minimized = boolAttribute(window, kAXMinimizedAttribute),
              let raw = rawFrame(window) else { return nil }
        if let subrole = attribute(window, kAXSubroleAttribute) as? String,
           [kAXDialogSubrole as String, kAXSystemDialogSubrole as String, kAXFloatingWindowSubrole as String].contains(subrole) {
            return nil
        }
        let minimum = sizeAttribute(window, "AXMinSize") ?? sizeAttribute(window, "AXMinimumSize")
        return .init(frame: WindowCalculation.flipped(raw, primaryMaxY: primaryMaxY),
                     canMove: settable(window, kAXPositionAttribute),
                     canResize: settable(window, kAXSizeAttribute),
                     isFullScreen: fullScreen, isMinimized: minimized, minimumSize: minimum)
    }

    private static func attribute(_ element: AXUIElement, _ name: String) -> CFTypeRef? {
        var value: CFTypeRef?
        return AXUIElementCopyAttributeValue(element, name as CFString, &value) == .success ? value : nil
    }

    private static func elementAttribute(_ element: AXUIElement, _ name: String) -> AXUIElement? {
        guard let value = attribute(element, name), CFGetTypeID(value) == AXUIElementGetTypeID() else { return nil }
        return (value as! AXUIElement)
    }

    private static func boolAttribute(_ element: AXUIElement, _ name: String) -> Bool? {
        var value: CFTypeRef?
        let error = AXUIElementCopyAttributeValue(element, name as CFString, &value)
        if error == .attributeUnsupported || error == .noValue { return false }
        return error == .success ? value as? Bool : nil
    }

    private static func fullScreenState(_ window: AXUIElement) -> Bool? {
        var value: CFTypeRef?
        let result = AXUIElementCopyAttributeValue(window, "AXFullScreen" as CFString, &value)
        if result == .success { return value as? Bool }
        guard result == .attributeUnsupported || result == .noValue else { return nil }
        // Rectangle's fallback recognizes the zoom-button subrole of the
        // full-screen button on windows without AXFullScreen.
        let button = elementAttribute(window, "AXFullScreenButton")
        if let button {
            _ = AXUIElementSetMessagingTimeout(button, 0.05)
            return (attribute(button, kAXSubroleAttribute) as? String).map { $0 == kAXZoomButtonSubrole as String }
        }
        return false
    }

    private static func settable(_ element: AXUIElement, _ name: String) -> Bool {
        var result = DarwinBoolean(false)
        return AXUIElementIsAttributeSettable(element, name as CFString, &result) == .success && result.boolValue
    }

    private static func sizeAttribute(_ element: AXUIElement, _ name: String) -> CGSize? {
        guard let value = attribute(element, name), CFGetTypeID(value) == AXValueGetTypeID() else { return nil }
        var size = CGSize.zero
        guard AXValueGetValue(value as! AXValue, .cgSize, &size), size.width.isFinite, size.height.isFinite,
              size.width >= 0, size.height >= 0 else { return nil }
        return size
    }

    private static func rawFrame(_ element: AXUIElement) -> CGRect? {
        guard let position = attribute(element, kAXPositionAttribute), CFGetTypeID(position) == AXValueGetTypeID(),
              let size = sizeAttribute(element, kAXSizeAttribute) else { return nil }
        var point = CGPoint.zero
        guard AXValueGetValue(position as! AXValue, .cgPoint, &point) else { return nil }
        let rect = CGRect(origin: point, size: size)
        return WindowCalculation.valid(rect) ? rect : nil
    }

    /// Rectangle size-position-size plus immediate destination retry.
    /// Focus, display topology, permission and actual element must remain
    /// valid between individual operations, not just at transaction start.
    private static func writeFrame(_ rect: CGRect, to element: AXUIElement,
                                   id: SnapWindowIdentity, windowNumber: CGWindowID?,
                                   adjustSizeFirst: Bool = true) -> Bool {
        guard let current = state(element, id: id), current.permits(rect),
              let primaryMaxY = NSScreen.screens.first?.frame.maxY,
              let before = rawFrame(element) else { return false }
        let topology = screens()
        let source = WindowCalculation.screenContaining(current.frame, screens: topology)
        let destination = WindowCalculation.screenContaining(rect, screens: topology)
        guard let destination else { return false }
        let target = WindowCalculation.flipped(rect, primaryMaxY: primaryMaxY)
        let app = AXUIElementCreateApplication(id.pid)
        _ = AXUIElementSetMessagingTimeout(app, 0.05)

        func authorized() -> Bool {
            let currentScreens = screens()
            guard isLive(id), NSWorkspace.shared.frontmostApplication?.processIdentifier == id.pid,
                  let focused = elementAttribute(app, kAXFocusedWindowAttribute), CFEqual(focused, element),
                  currentScreens.first?.id == topology.first?.id,
                  currentScreens.count == topology.count, topology.allSatisfy({ currentScreens.contains($0) }),
                  fullScreenState(element) == false, boolAttribute(element, kAXMinimizedAttribute) == false,
                  settable(element, kAXPositionAttribute), settable(element, kAXSizeAttribute) else { return false }
            // AX focus identity plus known WindowServer number. Missing
            // optional number doesn't replace the captured element.
            if let windowNumber, let actual = Self.windowNumber(for: focused, pid: id.pid), actual != windowNumber { return false }
            return true
        }

        guard authorized() else { return false }
        let enhanced = id.launchDate != nil && attribute(app, "AXEnhancedUserInterface") as? Bool == true
        let changed = enhanced && AXUIElementSetAttributeValue(app, "AXEnhancedUserInterface" as CFString, kCFBooleanFalse) == .success
        defer {
            // Restore only the same process's setting, not a PID-reused app.
            if changed, let running = NSRunningApplication(processIdentifier: id.pid),
               running.launchDate == id.launchDate, attribute(app, "AXEnhancedUserInterface") as? Bool == false {
                _ = AXUIElementSetAttributeValue(app, "AXEnhancedUserInterface" as CFString, kCFBooleanTrue)
            }
        }
        return SnapFrameTransaction.apply(before: before, target: target, adjustSizeFirst: adjustSizeFirst,
            acrossDisplays: source != nil && source?.id != destination.id && windowNumber != nil && id.launchDate != nil,
            destinationLimit: destination.visibleFrame.size,
            authorized: authorized, read: { rawFrame(element) },
            setPosition: { position in
                var position = position
                guard let value = AXValueCreate(.cgPoint, &position) else { return false }
                return AXUIElementSetAttributeValue(element, kAXPositionAttribute as CFString, value) == .success
            },
            setSize: { size in
                var size = size
                guard let value = AXValueCreate(.cgSize, &size) else { return false }
                return AXUIElementSetAttributeValue(element, kAXSizeAttribute as CFString, value) == .success
            },
            retryAllowed: { partial in
                let normalized = WindowCalculation.flipped(partial, primaryMaxY: primaryMaxY)
                return WindowCalculation.screenContaining(normalized, screens: topology)?.id == destination.id &&
                    Self.windowNumber(for: element, pid: id.pid) == windowNumber
            })
    }

}

/// Pure click acquisition policy; real adapters touch only the candidate
/// process. A monotonic overall deadline bounds AX hit/ancestor/geometry/ID
/// lookups rather than granting a new independent timeout to each node.
enum SnapClickCapture {
    static let budget: TimeInterval = 0.050
    static let maximumAncestors = 24

    struct WindowInfo {
        var bounds: CGRect?
        var alpha: Double?
        var layer: Int?
        var pid: pid_t?
        var number: CGWindowID?
        var verifiedDockCompositorCover = false
    }
    struct Candidate: Equatable {
        let bounds: CGRect
        let pid: pid_t
        let number: CGWindowID
        var skippedVerifiedDockCover = false
    }
    struct Node<Element> {
        let role: String
        let parent: Element?
    }
    enum NumberEvidence {
        case known(CGWindowID)
        case unavailable
        case invalid
    }
    struct Capture<Element> {
        let candidate: Candidate
        let launch: Date
        let element: Element
    }

    private static func usableBounds(_ rect: CGRect) -> Bool {
        !rect.isNull && !rect.isInfinite && rect.origin.x.isFinite && rect.origin.y.isFinite &&
            rect.width.isFinite && rect.height.isFinite && rect.width >= 0 && rect.height >= 0
    }

    /// Exact fingerprint observed on the real macOS WindowServer. Do not
    /// generalize to arbitrary Dock windows, other system overlays, third-
    /// party windows, or malformed metadata. The event's explicit recipient
    /// guard remains independent, including when it points to this cover.
    static func isDockCompositorCover(bounds: CGRect?, alpha: Double?, layer: Int?,
                                      bundleID: String?, bundlePath: String?,
                                      displayBounds: [CGRect]) -> Bool {
        guard layer == 20, alpha == 1, bundleID == "com.apple.dock",
              bundlePath == "/System/Library/CoreServices/Dock.app", let bounds,
              WindowCalculation.valid(bounds) else { return false }
        return displayBounds.contains {
            WindowCalculation.valid($0) && WindowCalculation.matches($0, bounds)
        }
    }

    static func topmost(at point: CGPoint, windows: [WindowInfo]) -> Candidate? {
        guard point.x.isFinite, point.y.isFinite else { return nil }
        var skippedCover = false
        for record in windows {
            // Except for the exact verified full-display Dock compositor,
            // only a positively transparent/non-covering row may be skipped.
            // Any other occluding or malformed row still fails closed.
            if record.alpha == 0 { continue }
            guard let bounds = record.bounds, usableBounds(bounds) else { return nil }
            guard bounds.contains(point) else { continue }
            if record.verifiedDockCompositorCover, record.layer == 20, record.alpha == 1 {
                skippedCover = true; continue
            }
            guard let alpha = record.alpha, alpha.isFinite, alpha > 0,
                  record.layer == 0, let pid = record.pid, pid > 0,
                  let number = record.number, number != kCGNullWindowID else { return nil }
            return .init(bounds:bounds,pid:pid,number:number,skippedVerifiedDockCover:skippedCover)
        }
        return nil
    }

    /// A nonzero confirmed target conflict is not a stale hint. Only
    /// absent or demonstrably off-point window metadata may be ignored;
    /// never select a different window from the event field itself.
    static func acceptsEventMetadata(candidate: Candidate, point: CGPoint, windows: [WindowInfo],
                                     eventNumber: CGWindowID?, eventTarget: Int64) -> Bool {
        guard eventTarget <= 0 || eventTarget == Int64(candidate.pid) else { return false }
        guard let eventNumber, eventNumber != candidate.number else { return true }
        let matches = windows.filter { $0.number == eventNumber }
        return matches.allSatisfy { row in
            guard let bounds = row.bounds, usableBounds(bounds) else { return false }
            return !bounds.contains(point)
        }
    }

    private static func isExact(_ evidence: NumberEvidence, _ number: CGWindowID) -> Bool {
        if case .known(let n) = evidence { return n == number }; return false
    }

    static func resolve<Element>(point: CGPoint, admit: (Candidate, Date) -> Bool = { _,_ in true },
                                 retryable: () -> Void = {}, allowTranslation: Bool = false, clock: () -> TimeInterval,
                                 windows: () -> [WindowInfo]?,
                                 launch: (pid_t) -> Date?,
                                 hit: (pid_t, CGPoint, TimeInterval) -> Element?,
                                 pidOf: (Element) -> pid_t?,
                                 node: (Element, TimeInterval) -> Node<Element>?,
                                 sameElement: (Element, Element) -> Bool,
                                 frame: (Element, TimeInterval) -> CGRect?,
                                 number: (Element, TimeInterval) -> NumberEvidence) -> Capture<Element>? {
        let deadline = clock() + budget
        func remaining() -> TimeInterval? {
            let value = deadline - clock()
            return value.isFinite && value > 0 ? value : nil
        }
        guard point.x.isFinite, point.y.isFinite, remaining() != nil,
              let initial = windows(), let candidate = topmost(at: point, windows: initial),
              remaining() != nil, let initialLaunch = launch(candidate.pid),
              initialLaunch.timeIntervalSinceReferenceDate.isFinite, admit(candidate, initialLaunch) else { return nil }
        guard let limit = remaining(), var element = hit(candidate.pid, point, limit) else { retryable(); return nil }

        for _ in 0..<maximumAncestors {
            guard remaining() != nil else { retryable(); return nil }
            guard pidOf(element) == candidate.pid else { return nil }
            guard let limit = remaining(), let result = node(element, limit), remaining() != nil else { retryable(); return nil }
            if result.role == kAXWindowRole as String {
                guard let limit = remaining(), let raw = frame(element, limit), WindowCalculation.valid(raw),
                      let numberLimit = remaining() else { retryable(); return nil }
                let evidence = number(element, numberLimit)
                if case .known(let nativeNumber) = evidence, nativeNumber != candidate.number { return nil }
                if case .invalid = evidence { return nil }
                guard remaining() != nil, let final = windows() else { retryable(); return nil }
                // A changed identity, occluding overlay, ambiguous initial
                // provider or recycled process is terminal for this gesture.
                guard launch(candidate.pid) == initialLaunch else { return nil }
                guard let current = topmost(at: point, windows: final),
                      current.pid == candidate.pid, current.number == candidate.number else {
                    // If the pinned window has translated entirely away
                    // from the old down-point, a different window now there
                    // is expected. Never acquire that other window: only
                    // authorize a later retry for the original exact ID.
                    let pinned = final.filter { $0.number == candidate.number }
                    if isExact(evidence,candidate.number), pinned.count == 1, let row=pinned.first,
                       row.pid == candidate.pid, row.layer == 0, let alpha=row.alpha, alpha > 0,
                       let rect=row.bounds, usableBounds(rect), !rect.contains(point),
                       WindowCalculation.sameSize(rect.size,candidate.bounds.size) { retryable() }
                    return nil
                }
                guard remaining() != nil else { retryable(); return nil }
                let stable = WindowCalculation.matches(raw, candidate.bounds) &&
                    WindowCalculation.matches(current.bounds, candidate.bounds) && WindowCalculation.matches(current.bounds, raw)
                let translated = isExact(evidence, candidate.number) && raw.contains(point) &&
                    WindowCalculation.sameSize(current.bounds.size, raw.size) &&
                    WindowCalculation.sameSize(current.bounds.size, candidate.bounds.size)
                guard stable || (allowTranslation && translated) else {
                    if translated { retryable() }; return nil
                }
                switch evidence {
                case .known(let nativeNumber):
                    guard nativeNumber == candidate.number else { return nil }
                case .invalid:
                    return nil
                case .unavailable:
                    // Rectangle window-id fallback, but only if all viable
                    // same-process layer-zero geometry matches identify the
                    // exact candidate uniquely. Malformed same-process rows
                    // cannot establish uniqueness.
                    var numbers: [CGWindowID] = []
                    for record in final {
                        if record.alpha == 0 { continue }
                        if let pid = record.pid, pid != candidate.pid { continue }
                        if let layer = record.layer, layer != 0 { continue }
                        guard let bounds = record.bounds, usableBounds(bounds) else { return nil }
                        if WindowCalculation.matches(bounds, raw) {
                            guard record.pid == candidate.pid, record.layer == 0,
                                  let alpha = record.alpha, alpha.isFinite, alpha > 0,
                                  let number = record.number, number != kCGNullWindowID else { return nil }
                            numbers.append(number)
                        }
                    }
                    guard numbers == [candidate.number] else { return nil }
                }
                guard remaining() != nil else { return nil }
                return .init(candidate: candidate, launch: initialLaunch, element: element)
            }
            guard result.role != kAXSheetRole as String, result.role != kAXApplicationRole as String,
                  let parent = result.parent, !sameElement(parent, element) else { return nil }
            element = parent
        }
        return nil
    }
}

/// Read only, following Rectangle's MacTilingDefaults; never change macOS's
/// preferences or show a modal prompt. Drag and keyboard can be toggled separately.
enum NativeTilingConflict {
    static var isEnabled: Bool {
        guard #available(macOS 15, *), let defaults = UserDefaults(suiteName: "com.apple.WindowManager") else { return false }
        if #available(macOS 15.1, *) { return enabled(in: defaults, includesTop: true) }
        return enabled(in: defaults, includesTop: false)
    }

    static func enabled(in defaults: UserDefaults, includesTop: Bool = true) -> Bool {
        var keys = ["EnableTilingByEdgeDrag", "EnableTilingOptionAccelerator"]
        if includesTop { keys.append("EnableTopTilingByEdgeDrag") }
        return keys.contains { defaults.object(forKey: $0) as? Bool ?? true }
    }
}
