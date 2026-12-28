import XCTest
@testable import WinMac

final class ScrollSelectionCacheTests: XCTestCase {
    func testNewTopologyInvalidatesOldResultEvenIfServiceIDReturns() {
        var cache = ScrollSelectionCache()
        let first = cache.invalidate()
        XCTAssertTrue(cache.update(.selected(42), for: first))
        XCTAssertEqual(cache.selection, .selected(42))
        let oldRefresh = cache.invalidate()
        XCTAssertEqual(cache.selection, .unavailable)
        let latest = cache.invalidate()
        XCTAssertFalse(cache.update(.selected(42), for: oldRefresh))
        XCTAssertEqual(cache.selection, .unavailable)
        XCTAssertTrue(cache.update(.selected(42), for: latest))
        XCTAssertEqual(cache.selection, .selected(42))
    }

    func testMissingMonitoringKeepsSelectionUnavailable() {
        var cache = ScrollSelectionCache()
        let ticket = cache.invalidate()
        var queries = 0
        if cache.canRefresh(for: ticket, monitoringAvailable: false) { queries += 1 }
        XCTAssertEqual(queries, 0)
        XCTAssertEqual(cache.selection, .unavailable)
        if cache.canRefresh(for: ticket, monitoringAvailable: true) {
            queries += 1
            _ = cache.update(.ambiguous, for: ticket)
        }
        XCTAssertEqual(queries, 1)
        XCTAssertEqual(cache.selection, .ambiguous)
    }
}
