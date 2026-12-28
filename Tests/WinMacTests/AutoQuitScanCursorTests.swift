import XCTest
@testable import WinMac

final class AutoQuitScanCursorTests: XCTestCase {
    func testQueriesAreBoundedAndRotateAcrossApplications() {
        var cursor = AutoQuitScanCursor()
        XCTAssertEqual(cursor.next(from: [5, 1, 3, 4, 2], limit: 2), [1, 2])
        XCTAssertEqual(cursor.next(from: [5, 1, 3, 4, 2], limit: 2), [3, 4])
        XCTAssertEqual(cursor.next(from: [5, 1, 3, 4, 2], limit: 2), [5, 1])
        XCTAssertEqual(cursor.next(from: [], limit: 2), [])
        XCTAssertEqual(cursor.next(from: [8, 7], limit: 4), [7, 8])
    }
}
