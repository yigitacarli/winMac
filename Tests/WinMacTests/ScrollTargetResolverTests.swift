import CoreGraphics
import XCTest
@testable import WinMac

final class ScrollTargetResolverTests: XCTestCase {
    private func window(_ id: CGWindowID, pid: pid_t = 123,
                        bounds: CGRect = .init(x: 0, y: 0, width: 400, height: 400),
                        alpha: Double = 1, layer: Int = 0) -> ScrollTargetResolver.WindowInfo {
        .init(ownerPid: pid, id: id, bounds: bounds, alpha: alpha, layer: layer)
    }

    func testTopmostWindowIdentityNotProcessOrCoordinates() {
        let first = window(10)
        let second = window(11, bounds: .init(x: 200, y: 0, width: 400, height: 400))
        let list = [second, first]
        XCTAssertEqual(ScrollTargetResolver.topmostWindow(at: .init(x: 10, y: 10), in: list)?.id, 10)
        XCTAssertEqual(ScrollTargetResolver.topmostWindow(at: .init(x: 110, y: 100), in: list)?.id, 10)
        XCTAssertEqual(ScrollTargetResolver.topmostWindow(at: .init(x: 250, y: 10), in: list)?.id, 11)
        XCTAssertNil(ScrollTargetResolver.topmostWindow(at: .init(x: 800, y: 10), in: list))
    }

    func testVisibleOverlayBlocksAndInvisibleOverlayDoesNot() {
        let application = window(10)
        let point = CGPoint(x: 100, y: 100)
        XCTAssertNil(ScrollTargetResolver.topmostWindow(at: point, in: [window(21, pid: 222, layer: 25), application]))
        XCTAssertEqual(ScrollTargetResolver.topmostWindow(at: point, in: [window(21, alpha: 0, layer: 25), application])?.id, 10)
        XCTAssertEqual(ScrollTargetResolver.topmostWindow(at: point, in: [window(21, pid: 222), application])?.ownerPid, 222)
    }

    func testNegativeMonitorCoordinatesAndInvalidWindowIdentity() {
        let displayWindow = window(10, bounds: .init(x: -1200, y: -100, width: 1200, height: 800))
        let point = CGPoint(x: -900, y: 0)
        XCTAssertEqual(ScrollTargetResolver.topmostWindow(at: point, in: [displayWindow])?.id, 10)
        XCTAssertNil(ScrollTargetResolver.topmostWindow(at: .zero, in: [window(0)]))
        XCTAssertNil(ScrollTargetResolver.topmostWindow(at: .zero, in: [window(10, pid: 0)]))
    }
}
