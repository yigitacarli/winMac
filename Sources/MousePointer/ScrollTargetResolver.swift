// MIT License
// Copyright (c) 2021-2026 LinearMouse
// Adapted from LinearMouse/Utilities/WindowInfo.swift. See NOTICE.

import ApplicationServices
import CoreGraphics
import Foundation

/// A routing identity, not a pointer coordinate. AX regions are optional for
/// windows that expose no separate scroll area; an unresolved query is not one
/// of those windows.
struct ScrollTarget: Equatable {
    let application: String
    let windowID: CGWindowID
    var scrollRegion: AnyHashable? = nil
}

struct ScrollTargetResolver {
    struct WindowInfo {
        let ownerPid: pid_t
        let id: CGWindowID
        let bounds: CGRect
        let alpha: Double
        let layer: Int
    }

    /// WindowServer's list is front-to-back. Unlike upstream's process-only
    /// lookup, retain its window number and refuse higher-layer obstructions.
    static func topmostWindow(at point: CGPoint, in windows: [WindowInfo]) -> WindowInfo? {
        guard let window = windows.first(where: { $0.alpha > 0 && $0.bounds.contains(point) }),
              window.layer == 0, window.id != kCGNullWindowID, window.ownerPid > 0 else { return nil }
        return window
    }

    static func resolve(at point: CGPoint, expectedApplication: String?) -> ScrollTarget? {
        resolve(at: point, expectedApplication: expectedApplication,
                deadline: ProcessInfo.processInfo.systemUptime + ScrollRuntime.routeBudget)
    }

    static func resolve(at point: CGPoint, expectedApplication: String?, deadline: TimeInterval) -> ScrollTarget? {
        guard deadline.isFinite, ProcessInfo.processInfo.systemUptime < deadline,
              point.x.isFinite, point.y.isFinite,
              let window = topmostWindow(at: point, in: copyWindowList()),
              ProcessInfo.processInfo.systemUptime < deadline,
              window.ownerPid != getpid(),
              expectedApplication == "pid:\(window.ownerPid)" else { return nil }

        let region = scrollRegion(at: point, pid: window.ownerPid, deadline: deadline)
        guard ProcessInfo.processInfo.systemUptime < deadline else { return nil }
        switch region {
        case .region(let element):
            return .init(application: "pid:\(window.ownerPid)", windowID: window.id,
                         scrollRegion: AnyHashable(AXIdentity(element: element)))
        case .window:
            return .init(application: "pid:\(window.ownerPid)", windowID: window.id)
        case .unresolved:
            return nil
        }
    }

    /// Final cheap window identity check if the pointer kept moving while
    /// AX resolved the second point. No AX region cache is reused: the
    /// emitted event stays at the most recently fully verified point.
    static func windowStillMatches(at point: CGPoint, target: ScrollTarget) -> Bool {
        windowStillMatches(at: point, target: target,
                           deadline: ProcessInfo.processInfo.systemUptime + ScrollRuntime.routeBudget)
    }

    static func windowStillMatches(at point: CGPoint, target: ScrollTarget, deadline: TimeInterval) -> Bool {
        guard deadline.isFinite, ProcessInfo.processInfo.systemUptime < deadline,
              point.x.isFinite, point.y.isFinite,
              let window = topmostWindow(at: point, in: copyWindowList()),
              ProcessInfo.processInfo.systemUptime < deadline,
              target.application == "pid:\(window.ownerPid)",
              target.windowID == window.id else { return false }
        return true
    }

    private static func copyWindowList() -> [WindowInfo] {
        let options: CGWindowListOption = [.excludeDesktopElements, .optionOnScreenOnly]
        guard let list = CGWindowListCopyWindowInfo(options, kCGNullWindowID) as? [[String: Any]] else { return [] }
        return list.compactMap { info in
            guard let layer = info[kCGWindowLayer as String] as? Int,
                  let boundsDictionary = info[kCGWindowBounds as String] as? NSDictionary,
                  let bounds = CGRect(dictionaryRepresentation: boundsDictionary),
                  let ownerPid = info[kCGWindowOwnerPID as String] as? pid_t,
                  let id = info[kCGWindowNumber as String] as? CGWindowID else { return nil }
            let alpha = info[kCGWindowAlpha as String] as? Double ?? 1
            return .init(ownerPid: ownerPid, id: id, bounds: bounds, alpha: alpha, layer: layer)
        }
    }

    private struct AXIdentity: Hashable {
        let element: AXUIElement
        static func == (lhs: Self, rhs: Self) -> Bool { CFEqual(lhs.element, rhs.element) }
        func hash(into hasher: inout Hasher) { hasher.combine(CFHash(element)) }
    }

    private enum Region {
        case region(AXUIElement)
        case window
        case unresolved
    }

    /// Ask only the already identified process, never ourselves. Individual
    /// AX handles get a short timeout (not a global timeout for other modules).
    /// The traversal is bounded; inaccessible regions pass raw on failure.
    private static func scrollRegion(at point: CGPoint, pid: pid_t, deadline: TimeInterval) -> Region {
        // One caller-owned absolute deadline includes WindowServer and every
        // region hop. AX messaging timeout is the remaining budget, never
        // a fresh per-call allowance.
        func setTimeout(_ element: AXUIElement) -> Bool {
            let remaining = deadline - ProcessInfo.processInfo.systemUptime
            return remaining > 0 && AXUIElementSetMessagingTimeout(element, Float(remaining)) == .success
        }
        let app = AXUIElementCreateApplication(pid)
        guard setTimeout(app) else { return .unresolved }
        var hit: AXUIElement?
        let result = AXUIElementCopyElementAtPosition(app, Float(point.x), Float(point.y), &hit)
        guard ProcessInfo.processInfo.systemUptime < deadline else { return .unresolved }
        if result == .notImplemented || result == .noValue { return .window }
        guard result == .success, var element = hit else { return .unresolved }

        for _ in 0..<24 {
            var actualPid: pid_t = 0
            guard AXUIElementGetPid(element, &actualPid) == .success, actualPid == pid,
                  setTimeout(element) else { return .unresolved }
            var values: CFArray?
            let result = AXUIElementCopyMultipleAttributeValues(element,
                [kAXRoleAttribute, kAXParentAttribute] as CFArray, [], &values)
            guard ProcessInfo.processInfo.systemUptime < deadline else { return .unresolved }
            if result == .notImplemented || result == .attributeUnsupported { return .window }
            guard result == .success, let attributes = values as? [Any], attributes.count == 2,
                  let role = attributes[0] as? String else { return .unresolved }
            if role == kAXScrollAreaRole as String || role == "AXWebArea" {
                return .region(element)
            }
            if role == kAXWindowRole as String || role == kAXApplicationRole as String { return .window }
            let parent = attributes[1] as CFTypeRef
            guard CFGetTypeID(parent) == AXUIElementGetTypeID() else { return .unresolved }
            let next = parent as! AXUIElement
            guard !CFEqual(next, element) else { return .unresolved }
            element = next
        }
        return .unresolved
    }
}
