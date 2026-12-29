import XCTest
import ApplicationServices
import CoreGraphics
@testable import WinMac

final class SnapClickCaptureTests: XCTestCase {
    private struct Rig {
        let point = CGPoint(x: -180, y: 150)
        let bounds = CGRect(x: -300, y: 80, width: 400, height: 300)
        let launchDate = Date(timeIntervalSince1970: 10)
        var candidate: SnapClickCapture.WindowInfo {
            .init(bounds: bounds, alpha: 1, layer: 0, pid: 41, number: 17)
        }
        func resolve(initial: [SnapClickCapture.WindowInfo]? = nil,
                     final: [SnapClickCapture.WindowInfo]? = nil,
                     firstDelay: TimeInterval = 0.001, nodeDelay: TimeInterval = 0.001,
                     differentPID: Bool = false, recycled: Bool = false,
                     cycle: Bool = false, sheet: Bool = false, wrongGeometry: Bool = false,
                     number: SnapClickCapture.NumberEvidence = .known(17),
                     retryable: () -> Void = {}, allowTranslation: Bool = false)
            -> (SnapClickCapture.Capture<Int>?, [TimeInterval], Int, Int) {
            var clock = 0.0, launchCalls = 0, windowCalls = 0, nodeCalls = 0
            var budgets: [TimeInterval] = []
            let result = SnapClickCapture.resolve(point: point, retryable: retryable, allowTranslation: allowTranslation, clock: { clock }, windows: {
                    windowCalls += 1
                    return windowCalls == 1 ? (initial ?? [candidate]) : (final ?? [candidate])
                }, launch: { pid in
                    launchCalls += 1
                    guard pid == 41 else { return nil }
                    return recycled && launchCalls > 1 ? Date(timeIntervalSince1970: 11) : launchDate
                }, hit: { pid, point, budget in
                    XCTAssertEqual(pid, 41); XCTAssertEqual(point, self.point)
                    budgets.append(budget); clock += firstDelay; return 1
                }, pidOf: { element in
                    differentPID && element == 2 ? 42 : 41
                }, node: { element, budget in
                    nodeCalls += 1; budgets.append(budget); clock += nodeDelay
                    if sheet { return .init(role: kAXSheetRole as String, parent: 2) }
                    return cycle ? .init(role: "AXGroup", parent: element == 1 ? 2 : 1)
                        : (element == 1 ? .init(role: "AXGroup", parent: 2)
                            : .init(role: kAXWindowRole as String, parent: nil))
                }, sameElement: { $0 == $1 }, frame: { element, budget in
                    XCTAssertEqual(element, 2); budgets.append(budget); clock += 0.001
                    return wrongGeometry ? bounds.offsetBy(dx: 60, dy: 0) : bounds
                }, number: { element, budget in
                    XCTAssertEqual(element, 2); budgets.append(budget); clock += 0.001
                    return number
                })
            return (result, budgets, windowCalls, nodeCalls)
        }
    }

    func testExactWindowAndAncestorUseDecreasingTotalBudgetAtNegativeOrigin() {
        let rig = Rig()
        let (result, budgets, snapshots, nodes) = rig.resolve()
        XCTAssertEqual(result?.candidate.pid, 41)
        XCTAssertEqual(result?.candidate.number, 17)
        XCTAssertEqual(result?.candidate.bounds, rig.bounds)
        XCTAssertEqual(result?.element, 2)
        XCTAssertEqual(snapshots, 2)
        XCTAssertEqual(nodes, 2)
        XCTAssertEqual(budgets.count, 5)
        XCTAssertEqual(budgets.first ?? 0, SnapClickCapture.budget, accuracy: 0.000001)
        XCTAssertTrue(zip(budgets, budgets.dropFirst()).allSatisfy { $0.0 > $0.1 })
    }

    func testOcclusionNeverFallsThroughAndTransparentOrNonCoveringCanSkip() {
        let rig = Rig()
        let overlay = SnapClickCapture.WindowInfo(bounds: rig.bounds, alpha: 1, layer: 8, pid: 42, number: 19)
        let malformed = SnapClickCapture.WindowInfo(bounds: nil, alpha: 1, layer: nil, pid: nil, number: nil)
        let transparent = SnapClickCapture.WindowInfo(bounds: rig.bounds, alpha: 0, layer: 8, pid: 42, number: 19)
        let away = SnapClickCapture.WindowInfo(bounds: rig.bounds.offsetBy(dx: 800, dy: 0), alpha: 1, layer: 8, pid: 42, number: 19)
        for obstruction in [overlay, malformed] {
            let (result, calls, _, _) = rig.resolve(initial: [obstruction, rig.candidate])
            XCTAssertNil(result); XCTAssertTrue(calls.isEmpty)
        }
        XCTAssertNotNil(rig.resolve(initial: [transparent, away, rig.candidate]).0)
        let missingAlpha = SnapClickCapture.WindowInfo(bounds: rig.bounds, alpha: nil, layer: 0, pid: 42, number: 19)
        XCTAssertNil(rig.resolve(initial: [missingAlpha, rig.candidate]).0)
    }

    func testOnlyCanonicalFullDisplayDockCompositorMayBeSkipped() {
        let r=Rig()
        let display=CGRect(x:-1200,y:0,width:1200,height:900)
        let bundle="com.apple.dock", path="/System/Library/CoreServices/Dock.app"
        func isCover(_ frame:CGRect?,_ alpha:Double?,_ layer:Int?,_ id:String?,_ location:String?) -> Bool {
            SnapClickCapture.isDockCompositorCover(bounds:frame,alpha:alpha,layer:layer,bundleID:id,
                                                    bundlePath:location,displayBounds:[display])
        }
        XCTAssertTrue(isCover(display,1,20,bundle,path))
        XCTAssertFalse(isCover(display,1,20,bundle,"/tmp/Dock.app"))
        XCTAssertFalse(isCover(display,1,20,"example.overlay",path))
        XCTAssertFalse(isCover(display,0.5,20,bundle,path))
        XCTAssertFalse(isCover(display,1,25,bundle,path))
        XCTAssertFalse(isCover(nil,1,20,bundle,path))
        let dockStrip=CGRect(x:display.minX,y:display.maxY-70,width:display.width,height:70)
        XCTAssertFalse(isCover(dockStrip,1,20,bundle,path))
        XCTAssertFalse(isCover(display.insetBy(dx:2,dy:2),1,20,bundle,path))
        let verified=SnapClickCapture.WindowInfo(bounds:display,alpha:1,layer:20,pid:42,number:19,
                                                 verifiedDockCompositorCover:true)
        let unverified=SnapClickCapture.WindowInfo(bounds:display,alpha:1,layer:20,pid:42,number:19)
        let overlay=SnapClickCapture.WindowInfo(bounds:r.bounds,alpha:1,layer:8,pid:43,number:20)
        XCTAssertEqual(SnapClickCapture.topmost(at:r.point,windows:[verified,r.candidate])?.number,17)
        XCTAssertEqual(SnapClickCapture.topmost(at:r.point,windows:[verified,r.candidate])?.skippedVerifiedDockCover,true)
        XCTAssertNil(SnapClickCapture.topmost(at:r.point,windows:[unverified,r.candidate]))
        XCTAssertNil(SnapClickCapture.topmost(at:r.point,windows:[verified,overlay,r.candidate]))
        // Even the verified compositor cannot override a real conflicting
        // target hint: no synthetic authorization to manipulate what's below.
        let candidate=SnapClickCapture.Candidate(bounds:r.bounds,pid:41,number:17)
        XCTAssertFalse(SnapClickCapture.acceptsEventMetadata(candidate:candidate,point:r.point,
                                                            windows:[verified,r.candidate],eventNumber:19,eventTarget:0))
        XCTAssertFalse(SnapClickCapture.acceptsEventMetadata(candidate:candidate,point:r.point,
                                                            windows:[verified,r.candidate],eventNumber:17,eventTarget:42))
    }

    func testOptionalPreDispatchMetadataNeverOverridesTopmostOrConflictingRecipient() {
        let r=Rig(), c=SnapClickCapture.Candidate(bounds:r.bounds,pid:41,number:17)
        let away=SnapClickCapture.WindowInfo(bounds:r.bounds.offsetBy(dx:800,dy:0),alpha:1,layer:0,pid:42,number:19)
        let covering=SnapClickCapture.WindowInfo(bounds:r.bounds,alpha:1,layer:0,pid:42,number:20)
        let windows=[r.candidate,away,covering]
        for accepted in [Optional<CGWindowID>.none,17,19,99] {
            XCTAssertTrue(SnapClickCapture.acceptsEventMetadata(candidate:c,point:r.point,windows:windows,
                                                               eventNumber:accepted,eventTarget:41))
        }
        XCTAssertFalse(SnapClickCapture.acceptsEventMetadata(candidate:c,point:r.point,windows:windows,
                                                            eventNumber:20,eventTarget:0))
        XCTAssertFalse(SnapClickCapture.acceptsEventMetadata(candidate:c,point:r.point,windows:windows,
                                                            eventNumber:17,eventTarget:42))
    }

    func testBudgetExpiresAcrossHitTraversalAndBoundedCycleNoFurtherAX() {
        let rig = Rig()
        let (expiredHit, hitCalls, _, hitNodes) = rig.resolve(firstDelay: 0.051)
        XCTAssertNil(expiredHit); XCTAssertEqual(hitCalls.count, 1); XCTAssertEqual(hitNodes, 0)
        let (expiredTraversal, nodeCalls, _, nodes) = rig.resolve(firstDelay: 0.034, nodeDelay: 0.020)
        XCTAssertNil(expiredTraversal); XCTAssertEqual(nodeCalls.count, 2); XCTAssertEqual(nodes, 1)
        let (cycle, _, _, cycleNodes) = rig.resolve(firstDelay: 0, nodeDelay: 0, cycle: true)
        XCTAssertNil(cycle); XCTAssertEqual(cycleNodes, SnapClickCapture.maximumAncestors)
    }

    func testExactIdentityAndFrameRevalidationRejectsDrift() {
        let rig = Rig()
        let changed = SnapClickCapture.WindowInfo(bounds: rig.bounds, alpha: 1, layer: 0, pid: 41, number: 18)
        let overlay = SnapClickCapture.WindowInfo(bounds: rig.bounds, alpha: 1, layer: 8, pid: 42, number: 19)
        let moved = SnapClickCapture.WindowInfo(bounds: rig.bounds.offsetBy(dx: 2, dy: 0), alpha: 1, layer: 0, pid: 41, number: 17)
        XCTAssertNil(rig.resolve(final: [changed]).0)
        XCTAssertNil(rig.resolve(final: [overlay, rig.candidate]).0)
        XCTAssertNil(rig.resolve(final: [moved]).0)
        XCTAssertNil(rig.resolve(differentPID: true).0)
        XCTAssertNil(rig.resolve(recycled: true).0)
        XCTAssertNil(rig.resolve(sheet: true).0)
        XCTAssertNil(rig.resolve(wrongGeometry: true).0)
        XCTAssertNil(rig.resolve(number: .known(18)).0)
        XCTAssertNil(rig.resolve(number: .invalid).0)
    }

    func testOnlyPinnedTranslationOrTransientBudgetCanOfferRetry() {
        let r=Rig(), c=r.candidate
        var count=0
        let moved=SnapClickCapture.WindowInfo(bounds:r.bounds.offsetBy(dx:2,dy:0),alpha:1,layer:0,pid:41,number:17)
        let far=SnapClickCapture.WindowInfo(bounds:r.bounds.offsetBy(dx:600,dy:0),alpha:1,layer:0,pid:41,number:17)
        XCTAssertNil(r.resolve(final:[moved],retryable:{count+=1}).0)
        XCTAssertNil(r.resolve(final:[far],retryable:{count+=1}).0)
        XCTAssertNotNil(r.resolve(final:[moved],allowTranslation:true).0)
        XCTAssertNil(r.resolve(firstDelay:0.051,retryable:{count+=1}).0)
        XCTAssertEqual(count,3)
        for denied in [
            SnapClickCapture.WindowInfo(bounds:r.bounds,alpha:1,layer:8,pid:41,number:19),
            SnapClickCapture.WindowInfo(bounds:r.bounds,alpha:1,layer:0,pid:42,number:18)] {
            XCTAssertNil(r.resolve(final:[denied,c],retryable:{count+=1}).0)
        }
        XCTAssertNil(r.resolve(sheet:true,retryable:{count+=1}).0)
        XCTAssertNil(r.resolve(recycled:true,retryable:{count+=1}).0)
        XCTAssertNil(r.resolve(final:[moved],number:.unavailable,retryable:{count+=1},allowTranslation:true).0)
        XCTAssertEqual(count,3)
    }

    func testUnavailablePrivateNumberRequiresUnambiguousSameExactWindowGeometry() {
        let rig = Rig()
        let other = SnapClickCapture.WindowInfo(bounds: rig.bounds, alpha: 1, layer: 0, pid: 41, number: 18)
        let malformed = SnapClickCapture.WindowInfo(bounds: rig.bounds, alpha: 1, layer: nil, pid: nil, number: nil)
        XCTAssertEqual(rig.resolve(number: .unavailable).0?.candidate.number, 17)
        XCTAssertNil(rig.resolve(final: [rig.candidate, other], number: .unavailable).0)
        XCTAssertNil(rig.resolve(final: [rig.candidate, malformed], number: .unavailable).0)
        // Known native ID does not require geometry uniqueness behind it.
        XCTAssertEqual(rig.resolve(final: [rig.candidate, other]).0?.candidate.number, 17)
    }
}
