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
    /// The first native movement happened before the queued down-handler.
    /// The original click-time seed, not the current window under that old
    /// point, must be the only source of identity and restore geometry.
    func testQueuedDownUsesImmutableSeedAfterWindowHasAlreadyMoved() {
        let native = NSWindow(contentRect:.init(x:180,y:150,width:400,height:240),
                              styleMask:[.titled,.resizable],backing:.buffered,defer:true)
        native.isReleasedWhenClosed=false
        defer { native.close() }
        let initial=native.frame, launch=Date(timeIntervalSince1970:1)
        let seed=SnapDragSeed(pid:123,launch:launch,number:16,frame:initial)
        let down=CGPoint(x:initial.minX+40,y:initial.maxY-12), edge=CGPoint(x:1,y:down.y)
        let screen=SnapScreen(id:1,frame:.init(x:0,y:0,width:1000,height:800),
                              visibleFrame:.init(x:0,y:0,width:1000,height:780))
        let identity=SnapWindowIdentity(pid:123,launchDate:launch,token:"pinned")
        var lookups=0,writes=0
        let handle=SnapWindowHandle(id:identity,read:{ .init(frame:native.frame) },write:{ target in
            writes+=1;native.setFrame(target,display:false);return true
        },windowNumber:16)
        let engine=SnapEngine(dragEnabled:{true},shortcutsEnabled:{true},beginCapture:{ _,_ in
            XCTFail("A delayed click may not discover another window");return (nil,nil)
        },retryCapture:{ _,pinned in
            lookups+=1;XCTAssertEqual(pinned.pid,seed.pid);XCTAssertEqual(pinned.number,seed.number)
            XCTAssertEqual(pinned.launch,seed.launch);XCTAssertEqual(pinned.frame,initial)
            return handle
        },focusedWindow:{handle},screens:{[screen]},gaps:{0},previewEnabled:{false},showPreview:{_,_ in},
        hidePreview:{},schedule:{$0()})
        // Simulate native WindowServer movement before the main queue
        // delivers the original physical down, using a real hidden NSWindow.
        native.setFrameOrigin(.init(x:initial.minX+edge.x-down.x,y:initial.minY))
        engine.handleMouseDown(point:down,eventNumber:999,pinnedSeed:seed,requiresPinnedSeed:true)
        engine.handleMouseDrag(point:edge);engine.handleMouseUp(point:edge)
        XCTAssertEqual(lookups,1);XCTAssertEqual(writes,1)
        XCTAssertEqual(native.frame,CGRect(x:0,y:0,width:500,height:780))
        engine.handleShortcutAction(.restore)
        XCTAssertEqual(native.frame,initial)
        XCTAssertFalse(native.isVisible)
    }

    func testActualOwnedNativeWindowCandidateBehindConfirmedCompositor() {
        let native=NSWindow(contentRect:.init(x:120,y:140,width:420,height:260),
                            styleMask:[.titled,.resizable],backing:.buffered,defer:true)
        native.isReleasedWhenClosed=false
        defer {native.close()}
        let display=CGRect(x:0,y:0,width:1200,height:900)
        let nativeBounds=WindowCalculation.flipped(native.frame,primaryMaxY:display.maxY)
        let click=CGPoint(x:nativeBounds.midX,y:nativeBounds.minY+12)
        let fingerprint=SnapClickCapture.isDockCompositorCover(bounds:display,alpha:1,layer:20,
                       bundleID:"com.apple.dock",bundlePath:"/System/Library/CoreServices/Dock.app",
                       displayBounds:[display])
        let cover=SnapClickCapture.WindowInfo(bounds:display,alpha:1,layer:20,pid:42,number:19,
                                             verifiedDockCompositorCover:fingerprint)
        let own=SnapClickCapture.WindowInfo(bounds:nativeBounds,alpha:1,layer:0,pid:123,number:16)
        XCTAssertEqual(SnapClickCapture.topmost(at:click,windows:[cover,own])?.number,16)
        var unverified=cover;unverified.verifiedDockCompositorCover=false
        XCTAssertNil(SnapClickCapture.topmost(at:click,windows:[unverified,own]))
        XCTAssertFalse(native.isVisible)
    }

    func testCompositorExemptionStillRequiresActualCorrelatedWindowMovement() {
        let f=CGRect(x:300,y:100,width:400,height:300),
            screen=SnapScreen(id:1,frame:.init(x:0,y:0,width:1200,height:900),
                              visibleFrame:.init(x:0,y:0,width:1200,height:880))
        let launch=Date(timeIntervalSince1970:1), point=CGPoint(x:340,y:390)
        let seed=SnapDragSeed(pid:123,launch:launch,number:16,frame:f,requiresCorrelatedMotion:true)
        let id=SnapWindowIdentity(pid:123,launchDate:launch,token:"same")
        for correlated in [false,true] {
            var frame=f,writes=0
            let w=SnapWindowHandle(id:id,read:{.init(frame:frame)},write:{frame=$0;writes+=1;return true},windowNumber:16)
            let e=SnapEngine(dragEnabled:{true},retryCapture:{_,_ in w},focusedWindow:{w},screens:{[screen]},gaps:{0},
                previewEnabled:{false},showPreview:{_,_ in},hidePreview:{},schedule:{$0()})
            e.handleMouseDown(point:point,pinnedSeed:seed,requiresPinnedSeed:true)
            // Same focused window moving in a contrary direction is not
            // evidence of an actual titlebar drag through the compositor.
            frame=f.offsetBy(dx:correlated ? -100:100,dy:0)
            e.handleMouseDrag(point:.init(x:240,y:390))
            frame=f.offsetBy(dx:correlated ? -300:300,dy:0)
            let edge=CGPoint(x:1,y:390)
            e.handleMouseDrag(point:edge);e.handleMouseUp(point:edge)
            XCTAssertEqual(writes,correlated ? 1:0)
        }
    }

    /// Use AppKit's real native frame constraint on the attached display,
    /// but no visible window, desktop capture or global input.
    func testRapidTopDropWithRealNativeMenuBarClamp() throws {
        guard let display=NSScreen.screens.first else {throw XCTSkip("No display for native clamp fixture")}
        let visible=display.visibleFrame
        guard display.frame.maxY-visible.maxY>1 else {throw XCTSkip("No visible upper inset")}
        let native=NSWindow(contentRect:.init(x:visible.midX-200,y:visible.midY-150,width:400,height:250),
                            styleMask:[.titled,.resizable],backing:.buffered,defer:true)
        native.isReleasedWhenClosed=false
        defer{native.close()}
        let size=native.frame.size, screen=SnapScreen(id:1,frame:display.frame,visibleFrame:visible)
        let launch=Date(timeIntervalSince1970:1)
        let identity=SnapWindowIdentity(pid:123,launchDate:launch,token:"top-clamp")
        for headroom:CGFloat in [0,5,10,14,15,40,120] {
            let start=CGRect(x:visible.midX-size.width/2,y:visible.maxY-size.height-headroom,width:size.width,height:size.height)
            let down=CGPoint(x:start.midX,y:start.maxY-12), top=CGPoint(x:start.midX,y:display.frame.maxY)
            let nativeEnd=native.constrainFrameRect(start.offsetBy(dx:0,dy:top.y-down.y),to:display)
            native.setFrame(start,display:false)
            var writes=0
            let window=SnapWindowHandle(id:identity,read:{.init(frame:native.frame)},write:{target in
                writes+=1;native.setFrame(target,display:false);return true
            },windowNumber:16)
            let seed=SnapDragSeed(pid:123,launch:launch,number:16,frame:start,requiresCorrelatedMotion:true)
            let e=SnapEngine(dragEnabled:{true},retryCapture:{_,_ in window},focusedWindow:{window},screens:{[screen]},
                             gaps:{0},previewEnabled:{false},showPreview:{_,_ in},hidePreview:{},schedule:{$0()})
            e.handleMouseDown(point:down,pinnedSeed:seed,requiresPinnedSeed:true)
            native.setFrame(nativeEnd,display:false)
            e.handleMouseUp(point:top) // no intermediate correlation proof
            XCTAssertEqual(writes,headroom>0 ? 1:0,"headroom \(headroom)")
            if headroom>0 {XCTAssertTrue(WindowCalculation.matches(native.frame,visible))}
        }
        XCTAssertFalse(native.isVisible)
    }

    func testTopClampRejectsWrongDirectionSizeScreenAndOffEdge() {
        let screen=SnapScreen(id:1,frame:.init(x:0,y:0,width:1200,height:900),visibleFrame:.init(x:0,y:0,width:1200,height:863))
        let initial=CGRect(x:400,y:553,width:400,height:300),down=CGPoint(x:600,y:841)
        let end=CGRect(x:400,y:563,width:400,height:300),pointer=CGPoint(x:600,y:900)
        func valid(_ f:CGRect,_ p:CGPoint,_ d:CGPoint=down)->Bool {
            WindowCalculation.provesTopClampMotion(initial:initial,down:d,current:f,pointer:p,screens:[screen])
        }
        XCTAssertTrue(valid(end,pointer))
        XCTAssertFalse(valid(initial,pointer)) // stationary
        XCTAssertFalse(valid(end.offsetBy(dx:50,dy:0),pointer))
        XCTAssertFalse(valid(end.offsetBy(dx:0,dy:-20),pointer))
        XCTAssertFalse(valid(.init(x:end.minX,y:end.minY,width:end.width+20,height:end.height),pointer))
        XCTAssertFalse(valid(end,.init(x:600,y:883))) // not physical edge
        XCTAssertFalse(valid(end,.init(x:0,y:900))) // not top center
        XCTAssertFalse(valid(end,pointer,.init(x:600,y:initial.midY))) // not titlebar
    }

    func testTopClampCannotBypassPinnedIdentityFocusOrSizeThroughRetry() {
        let initial=CGRect(x:400,y:553,width:400,height:300),
            final=CGRect(x:400,y:563,width:400,height:300)
        let screen=SnapScreen(id:1,frame:.init(x:0,y:0,width:1200,height:900),
                              visibleFrame:.init(x:0,y:0,width:1200,height:863))
        let launch=Date(timeIntervalSince1970:1),identity=SnapWindowIdentity(pid:123,launchDate:launch,token:"same")
        let seed=SnapDragSeed(pid:123,launch:launch,number:16,frame:initial,requiresCorrelatedMotion:true)
        let down=CGPoint(x:600,y:841),top=CGPoint(x:600,y:900)
        for mode in ["exact","wrongNumber","wrongFocus","wrongPID","wrongSize","resizeAfterRelease"] {
            var frame=initial,writes=0,lookups=0
            let id=mode=="wrongPID" ? SnapWindowIdentity(pid:456,launchDate:launch,token:"other"):identity
            let handle=SnapWindowHandle(id:id,read:{.init(frame:frame)},write:{target in writes+=1;frame=target;return true},
                                        windowNumber:mode=="wrongNumber" ? 17:16)
            let e=SnapEngine(dragEnabled:{true},retryCapture:{_,_ in
                lookups+=1;return lookups==1 ? nil:handle
            },focusedWindow:{mode=="wrongFocus" ? nil:handle},screens:{[screen]},gaps:{0},previewEnabled:{false},
                showPreview:{_,_ in},hidePreview:{},schedule:{ job in
                    if mode=="resizeAfterRelease" {frame.size.width+=20}
                    job()
                })
            e.handleMouseDown(point:down,pinnedSeed:seed,requiresPinnedSeed:true)
            frame=final
            if mode=="wrongSize" {frame.size.width+=20}
            e.handleMouseUp(point:top)
            XCTAssertEqual(writes,mode=="exact" ? 1:0,mode)
        }
    }

    func testMissingPinnedSeedDoesNotAcquireLaterWindow() {
        var attempts=0
        let screen=SnapScreen(id:1,frame:.init(x:0,y:0,width:1000,height:800),
                              visibleFrame:.init(x:0,y:0,width:1000,height:780))
        let engine=SnapEngine(dragEnabled:{true},beginCapture:{ _,_ in attempts+=1;return(nil,nil) },
             retryCapture:{_,_ in attempts+=1;return nil},screens:{[screen]},hidePreview:{})
        engine.handleMouseDown(point:.init(x:200,y:600),pinnedSeed:nil,requiresPinnedSeed:true)
        engine.handleMouseDrag(point:.init(x:1,y:600));engine.handleMouseUp(point:.init(x:1,y:600))
        XCTAssertEqual(attempts,0)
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
