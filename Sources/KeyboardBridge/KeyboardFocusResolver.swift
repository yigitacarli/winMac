import ApplicationServices
import AppKit
import Foundation

/// No selected text, titles, values, document data or user characters.
/// Only known role/subrole and the selected range's length are inspected.
struct KeyboardFocusEvidence: Equatable, @unchecked Sendable {
    enum Kind: Equatable { case ordinaryTextField, ambiguous, secure }
    enum Selection: Equatable { case unknown, empty, nonempty }
    let kind: Kind
    let selection: Selection
    let element: AXUIElement?
    static let unknown = Self(kind: .ambiguous, selection: .unknown, element: nil)

    static func == (lhs: Self, rhs: Self) -> Bool {
        guard lhs.kind == rhs.kind, lhs.selection == rhs.selection else { return false }
        switch (lhs.element, rhs.element) {
        case (nil, nil): return true
        case (let a?, let b?): return CFEqual(a, b)
        default: return false
        }
    }

    static func classify(role: String?, subrole: String?, rangeLength: Int?, element: AXUIElement? = nil) -> Self {
        let kind: Kind
        if subrole == "AXSecureTextField" { kind = .secure }
        else if role == "AXSearchField" || (role == "AXTextField" && subrole == "AXSearchField") { kind = .ordinaryTextField }
        else { kind = .ambiguous }
        let textRole = role == "AXTextField" || role == "AXSearchField" || role == "AXTextArea"
        let selection: Selection
        if kind == .secure || !textRole { selection = .unknown }
        else if let rangeLength, rangeLength >= 0 { selection = rangeLength > 0 ? .nonempty : .empty }
        else { selection = .unknown }
        return .init(kind: kind, selection: selection, element: element)
    }
}

@MainActor
enum KeyboardFocusResolver {
    /// Remote AX queries only on relevant terminal/IDE chords, not ordinary
    /// typing or paste. Budget each lookup; unknown is not a copied selection.
    static func snapshot(_ target: KeyboardTarget) -> KeyboardFocusEvidence {
        let end = ProcessInfo.processInfo.systemUptime + 0.025
        func timeout(_ element: AXUIElement) -> Bool {
            let remaining = end - ProcessInfo.processInfo.systemUptime
            return remaining > 0 && AXUIElementSetMessagingTimeout(element, Float(min(0.015, remaining))) == .success
        }
        guard let current = NSRunningApplication(processIdentifier: target.pid),
              !current.isTerminated, current.launchDate == target.launchDate,
              current.bundleIdentifier == target.bundleID, !current.isHidden else { return .unknown }
        let app = AXUIElementCreateApplication(target.pid)
        var raw: CFTypeRef?
        guard timeout(app), AXUIElementCopyAttributeValue(app, kAXFocusedUIElementAttribute as CFString, &raw) == .success,
              let raw, CFGetTypeID(raw) == AXUIElementGetTypeID() else { return .unknown }
        let element = raw as! AXUIElement
        var pid: pid_t = 0
        guard AXUIElementGetPid(element, &pid) == .success, pid == target.pid,
              timeout(element) else { return .unknown }
        var values: CFArray?
        guard AXUIElementCopyMultipleAttributeValues(element,
            [kAXRoleAttribute, kAXSubroleAttribute, kAXSelectedTextRangeAttribute, kAXSelectedTextRangesAttribute] as CFArray, [], &values) == .success,
            let fields = values as? [Any], fields.count == 4,
            ProcessInfo.processInfo.systemUptime <= end else { return .unknown }
        let role = fields[0] as? String, subrole = fields[1] as? String
        func validLength(_ field: Any) -> Int? {
            let value = field as CFTypeRef
            var range = CFRange(location: 0, length: 0)
            guard CFGetTypeID(value) == AXValueGetTypeID(),
                  AXValueGetType(value as! AXValue) == .cfRange,
                  AXValueGetValue(value as! AXValue, .cfRange, &range),
                  range.location >= 0, range.length >= 0 else { return nil }
            return range.length
        }
        let length: Int?
        if let single = validLength(fields[2]), single > 0 { length = single }
        else if let ranges = fields[3] as? [Any], ranges.count <= 16 {
            let lengths = ranges.compactMap(validLength)
            if lengths.count == ranges.count { length = lengths.max() ?? 0 }
            else { length = nil }
        } else { length = validLength(fields[2]) }

        return KeyboardFocusEvidence.classify(role: role, subrole: subrole, rangeLength: length, element: element)
    }
}
