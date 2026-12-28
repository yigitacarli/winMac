import XCTest
import AppKit
@testable import WinMac

@MainActor final class SnapPinnedRetryTests: XCTestCase {
    func testMissThenExactMovingPinnedNativeWindowSnapsButNeverOtherWindow() {
        for mode in ["exact", "otherID", "differentLaunch", "stationary", "contentDown", "contextChange", "differentPID", "expired", "focusMismatch"] {
            let fixture = NSWindow(contentRect:.init(x:100,y:150,width:400,height:230),styleMask:[.titled,.resizable],backing:.buffered,defer:true)
            fixture.isReleasedWhenClosed = false
            defer { fixture.close() }
            XCTAssertFalse(fixture.isVisible)
            let frame=fixture.frame, launch=Date(timeIntervalSince1970:1)
            let seed=SnapDragSeed(pid:123,launch:launch,number:16,frame:frame)
            let down=CGPoint(x:frame.minX+10,y:frame.maxY-(mode=="contentDown" ? 110:12))
            let edge=CGPoint(x:1,y:down.y)
            let screen=SnapScreen(id:1,frame:CGRect(x:0,y:0,width:1000,height:800),visibleFrame:CGRect(x:0,y:0,width:1000,height:780))
            var queries=0, writes=0, elapsed=0.0
            let id=SnapWindowIdentity(pid:mode=="differentPID" ? 22:123,launchDate:mode=="differentLaunch" ? Date():launch,token:"same")
            let handle=SnapWindowHandle(id:id,read:{ .init(frame:fixture.frame) },write:{ target in
                writes+=1;fixture.setFrame(target,display:false);return true
            },windowNumber:mode=="otherID" ? 9:16)
            let engine=SnapEngine(dragEnabled:{ true },beginCapture:{ _,_ in (nil,seed) },
                 retryCapture:{ _,_ in queries+=1;return handle },clock:{elapsed},focusedWindow:{ mode=="focusMismatch" ? nil:handle },screens:{[screen]},
                 gaps:{0},previewEnabled:{false},showPreview:{ _,_ in },hidePreview:{},schedule:{$0()})
            engine.handleMouseDown(point:down)
            if mode=="contextChange" { engine.applicationDidChange(to:22) }
            if mode != "stationary" { fixture.setFrameOrigin(CGPoint(x:frame.minX+edge.x-down.x,y:frame.minY)) }
            elapsed=mode=="expired" ? 1.1:0.15
            engine.handleMouseDrag(point:edge);engine.handleMouseUp(point:edge)
            XCTAssertEqual(writes,mode=="exact" ? 1:0,mode)
            XCTAssertLessThanOrEqual(queries,1,mode);XCTAssertFalse(fixture.isVisible)
        }
    }
    func testUnresolvedPinnedCandidateDoesNotRetryEveryEventOrAfterRelease() {
        let f=CGRect(x:100,y:100,width:400,height:300),s=SnapScreen(id:1,frame:CGRect(x:0,y:0,width:1000,height:800),visibleFrame:CGRect(x:0,y:0,width:1000,height:780))
        var queries=0,now=0.0
        let engine=SnapEngine(dragEnabled:{true},beginCapture:{ _,_ in (nil,.init(pid:42,launch:Date(),number:17,frame:f)) },
          retryCapture:{ _,_ in queries+=1;return nil },clock:{now},screens:{[s]},hidePreview:{})
        engine.handleMouseDown(point:CGPoint(x:130,y:390))
        for i in 0..<70 { now=Double(i)/100;engine.handleMouseDrag(point:CGPoint(x:20,y:390)) }
        XCTAssertEqual(queries,4)
        engine.handleMouseUp(point:CGPoint(x:1,y:390))
        now=1;engine.handleMouseDrag(point:CGPoint(x:1,y:390));XCTAssertEqual(queries,4)
    }

    func testRecoveryCannotResurrectReentrantCanceledGestureOrUnsafeWindow() {
        let frame=CGRect(x:100,y:100,width:400,height:300)
        let screen=SnapScreen(id:1,frame:CGRect(x:0,y:0,width:1000,height:800),visibleFrame:CGRect(x:0,y:0,width:1000,height:780))
        let launch=Date(timeIntervalSince1970:1), seed=SnapDragSeed(pid:42,launch:launch,number:17,frame:frame)
        let down=CGPoint(x:130,y:390), edge=CGPoint(x:1,y:390)
        let id=SnapWindowIdentity(pid:42,launchDate:launch,token:"pinned")
        for mode in ["cancelDown","cancelRetry","missingState","unsafeState"] {
            var engine: SnapEngine?
            var time=0.0, reads=0, retries=0, writes=0
            let startHandle=SnapWindowHandle(id:id,read:{
                reads += 1
                if mode == "unsafeState" { return .init(frame:frame, isFullScreen:true) }
                return nil
            },write:{ _ in XCTFail("Initial unresolved handle cannot write"); return false },windowNumber:17)
            let moved=frame.offsetBy(dx:edge.x-down.x,dy:0)
            var liveFrame=moved
            let handle=SnapWindowHandle(id:id,read:{ .init(frame:liveFrame) },write:{ rect in
                writes += 1; liveFrame=rect; return true
            },windowNumber:17)
            engine=SnapEngine(dragEnabled:{true},beginCapture:{ _,_ in
                if mode=="cancelDown" { engine?.cancelPendingDrag() }
                return (mode=="missingState" || mode=="unsafeState" ? startHandle:nil,seed)
            },retryCapture:{ _,_ in
                retries += 1
                if mode=="cancelRetry" {engine?.cancelPendingDrag()}
                return handle
            },clock:{time},focusedWindow:{handle},screens:{[screen]},gaps:{0},
              previewEnabled:{false},showPreview:{_,_ in},hidePreview:{},schedule:{$0()})
            engine?.handleMouseDown(point:down);time=0.15
            engine?.handleMouseDrag(point:edge);engine?.handleMouseUp(point:edge)
            XCTAssertEqual(writes,mode=="missingState" ? 1:0,mode)
            if mode=="missingState" || mode=="unsafeState" {XCTAssertEqual(reads,1)}
            if mode=="cancelDown" || mode=="unsafeState" {XCTAssertEqual(retries,0)}
            engine=nil
        }
    }
}
