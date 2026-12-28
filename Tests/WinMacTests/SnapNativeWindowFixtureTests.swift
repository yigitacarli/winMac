import AppKit
import XCTest
@testable import WinMac

/// Real hidden AppKit window owned solely by the XCTest process. No
/// global tap, AX call, window order-front, user application or OS setting.
@MainActor
final class SnapNativeWindowFixtureTests: XCTestCase {
    func testRapidDropAndKeyboardRestoreWithRealHiddenWindowGeometry() throws {
        let app = NSApplication.shared
        _ = app // AppKit owns the fixture; don't activate it.
        let native = NSWindow(contentRect: CGRect(x: 250, y: 200, width: 360, height: 240),
                              styleMask: [.titled, .resizable], backing: .buffered, defer: true)
        native.isReleasedWhenClosed = false
        defer { native.close() }
        XCTAssertFalse(native.isVisible)
        let original = native.frame
        let screen = SnapScreen(id: 1, frame: CGRect(x: 100, y: 100, width: 900, height: 700),
                                visibleFrame: CGRect(x: 100, y: 100, width: 900, height: 700))
        let identity = SnapWindowIdentity(pid: 42, launchDate: Date(timeIntervalSince1970: 1), token: "fixture")
        var writes = 0, jobs: [@MainActor @Sendable () -> Void] = []
        let handle = SnapWindowHandle(id: identity, read: { .init(frame: native.frame) }, write: { target in
            writes += 1
            return SnapFrameTransaction.apply(before: native.frame, target: target, adjustSizeFirst: true,
                acrossDisplays: false, authorized: { !native.isVisible }, read: { native.frame },
                setPosition: { point in native.setFrameOrigin(point); return true },
                setSize: { size in
                    native.setFrame(CGRect(origin: native.frame.origin, size: size), display: false)
                    return true
                }, retryAllowed: { _ in false })
        }, windowNumber: 99)
        let engine = SnapEngine(dragEnabled: { true }, shortcutsEnabled: { true },
            windowAt: { _ in handle }, focusedWindow: { handle }, screens: { [screen] },
            gaps: { 0 }, previewEnabled: { true }, showPreview: { _, _ in XCTFail("Rapid drag must not need preview") },
            hidePreview: {}, schedule: { jobs.append($0) })
        engine.handleMouseDown(point: CGPoint(x: original.midX, y: original.maxY - 10))
        native.setFrameOrigin(CGPoint(x: original.minX - 35, y: original.minY))
        engine.handleMouseUp(point: CGPoint(x: 101, y: 400))
        XCTAssertEqual(jobs.count, 1)
        XCTAssertEqual(writes, 0)
        jobs.forEach { $0() }
        XCTAssertEqual(writes, 1)
        let expected = try XCTUnwrap(WindowCalculation.calculateRect(for: .leftHalf, visibleFrame: screen.visibleFrame))
        XCTAssertTrue(WindowCalculation.matches(native.frame, expected))
        XCTAssertFalse(native.isVisible)
        engine.handleShortcutAction(.restore)
        XCTAssertEqual(writes, 2)
        XCTAssertTrue(WindowCalculation.matches(native.frame, original))
        XCTAssertFalse(native.isVisible)
    }
}
