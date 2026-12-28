import XCTest
@testable import WinMac

final class MouseServiceClientCacheTests: XCTestCase {
    func testFailureDiscardsClientAndEmptySuccessRetainsReplacement() {
        var cache = MouseServiceClientCache<Int>()
        var created = 0
        func create() -> Int? { created += 1; return created }
        let failed: [Int]? = cache.query(create: create, list: { _ in nil })
        XCTAssertNil(failed)
        let recovered: [Int]? = cache.query(create: create, list: { [$0] })
        XCTAssertEqual(recovered, [2])
        let empty: [Int]? = cache.query(create: create, list: { _ in [] })
        XCTAssertEqual(empty, [])
        let reused: [Int]? = cache.query(create: create, list: { [$0] })
        XCTAssertEqual(reused, [2])
        XCTAssertEqual(created, 2)
    }
    func testExplicitResetDropsInactiveClient() {
        var cache = MouseServiceClientCache<Int>()
        XCTAssertEqual(cache.query(create:{ 1 },list:{ $0 }),1)
        cache.reset()
        XCTAssertEqual(cache.query(create:{ 2 },list:{ $0 }),2)
    }
}
