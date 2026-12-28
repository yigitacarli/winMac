import CoreGraphics
@testable import WinMac

/// Test-only stand-in for a sender attached to a physical HID event.
func syntheticScrollSender(_ event: CGEvent) -> UInt64? {
    guard let field = CGEventField(rawValue: 87) else { return nil }
    let value = event.getIntegerValueField(field)
    return value > 0 ? UInt64(value) : nil
}


/// A stable, test-only WindowServer route; no physical window or AX query.
func syntheticScrollTarget(_ point: CGPoint, _ application: String?) -> ScrollTarget? {
    application.map { .init(application: $0, windowID: 1) }
}
