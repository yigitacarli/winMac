import XCTest
import CoreGraphics
import Foundation
@testable import WinMac

final class ScrollRouteDeadlineTests:XCTestCase {
    func testSharedInputDeadlineAndCooldownRevision() {
    func event(_ point:CGPoint)->CGEvent {
        let e=CGEvent(scrollWheelEvent2Source:CGEventSource(stateID:.privateState),units:.line,wheelCount:1,wheel1:1,wheel2:0,wheel3:0)!
        e.flags=[];e.location=point;return e
    }
    func point(_ event:CGEvent)->Double {event.getDoubleValueField(.scrollWheelEventPointDeltaAxis1)}
    let config=ScrollCoordinator.Configuration(enabled:true,speed:1.5,inverted:true,duration:0.2)
    let route=ScrollTarget(application:"fixture",windowID:7,scrollRegion:1)
    func check(_ ok:Bool,_ text:String){XCTAssertTrue(ok,text)}
    // Two input checks share deadline; slow second result passes original
    // exactly once, and repeated inputs during cooldown never resolve.
    do {
      var wall=0.0,motion=0.0,queries=0,revision:UInt64=1,scale=0,outputs=0
      var delays=[0.002,0.002],deadlines=[Double](),cursor=CGPoint(x:1,y:0)
      let rt=ScrollRuntime(eventSender:{_ in 42},environment:{
        .init(selection:.selected(42),targetApplication:"fixture",configuration:config,cursorLocation:cursor,revision:revision)
      },targetAt:{_,_ in fatalError("legacy resolver should not run")},
        targetAtWithinDeadline:{_,_,deadline in
          queries+=1;deadlines.append(deadline);wall += delays.isEmpty ? 0:delays.removeFirst();return route
        },routeClock:{wall},routeBudget:0.006,clock:{motion},
        prepareHIDScale:{_,_,factor in check(factor == -1.5,"factor");return {scale+=1}},
        deliver:{_ in outputs+=1})
      let e=event(.zero)
      check(rt.handle(e) == .passThrough,"late input raw")
      check(queries==2&&deadlines==[0.003,0.003],"input shared absolute deadline")
      check(point(e)==(-15) && scale==1 && outputs==0,"raw scaled once")
      let again=event(.zero);wall+=0.010
      check(rt.handle(again) == .passThrough && point(again)==(-15),"cooldown passes raw")
      check(queries==2&&scale==2&&outputs==0,"cooldown no route queries or duplicate")
      motion=0.1;rt.tick();check(outputs==0,"late input discarded")
      revision=2;cursor = .zero;wall+=0.001
      let recovered=event(cursor)
      check(rt.handle(recovered) == .consumed&&queries==3&&scale==2&&point(recovered)==10,"new revision resumes smoothing")
      rt.stop()
    }
    }

    func testExactDeadlineRejectsFirstResult() {
    func event(_ point:CGPoint)->CGEvent {
        let e=CGEvent(scrollWheelEvent2Source:CGEventSource(stateID:.privateState),units:.line,wheelCount:1,wheel1:1,wheel2:0,wheel3:0)!
        e.flags=[];e.location=point;return e
    }
    func point(_ event:CGEvent)->Double {event.getDoubleValueField(.scrollWheelEventPointDeltaAxis1)}
    let config=ScrollCoordinator.Configuration(enabled:true,speed:1.5,inverted:true,duration:0.2)
    let route=ScrollTarget(application:"fixture",windowID:7,scrollRegion:1)
    func check(_ ok:Bool,_ text:String){XCTAssertTrue(ok,text)}
    // Exact deadline is not a timely result; don't call second resolver.
    do {
      var wall=0.0,queries=0,outputs=0,scale=0
      let rt=ScrollRuntime(eventSender:{_ in 42},environment:{
        .init(selection:.selected(42),targetApplication:"fixture",configuration:config,cursorLocation:CGPoint(x:5,y:0),revision:1)
      },targetAt:{_,_ in fatalError("legacy resolver")},
        targetAtWithinDeadline:{_,_,_ in queries+=1;wall+=0.003;return route},
        routeClock:{wall},clock:{0},prepareHIDScale:{_,_,_ in {scale+=1}},deliver:{_ in outputs+=1})
      let e=event(.zero)
      check(rt.handle(e) == .passThrough&&queries==1&&scale==1&&outputs==0&&point(e)==(-15),"exact deadline rejects first result, no second")
      rt.stop()
    }
    }

    func testMovingTickDeadlineAndNoReplay() {
    func event(_ point:CGPoint)->CGEvent {
        let e=CGEvent(scrollWheelEvent2Source:CGEventSource(stateID:.privateState),units:.line,wheelCount:1,wheel1:1,wheel2:0,wheel3:0)!
        e.flags=[];e.location=point;return e
    }
    func point(_ event:CGEvent)->Double {event.getDoubleValueField(.scrollWheelEventPointDeltaAxis1)}
    let config=ScrollCoordinator.Configuration(enabled:true,speed:1.5,inverted:true,duration:0.2)
    let route=ScrollTarget(application:"fixture",windowID:7,scrollRegion:1)
    func check(_ ok:Bool,_ text:String){XCTAssertTrue(ok,text)}
    // Timer's two moving-cursor checks consume one budget; late second
    // result cannot deliver accumulated motion or be replayed later.
    do {
      var wall=0.0,motion=0.0,queries=0,scale=0,outputs=0,delays=[Double](),deadlineList=[Double]()
      var cursor=CGPoint.zero,moving=false
      let rt=ScrollRuntime(eventSender:{_ in 42},environment:{
        .init(selection:.selected(42),targetApplication:"fixture",configuration:config,cursorLocation:cursor,revision:1)
      },targetAt:{_,_ in fatalError("legacy")},
        windowStillMatches:{_,_ in fatalError("late query cannot enter window check")},
        targetAtWithinDeadline:{_,_,deadline in queries+=1;deadlineList.append(deadline);wall += delays.isEmpty ? 0:delays.removeFirst();if moving {cursor.x+=1};return route},
        routeClock:{wall},clock:{motion},prepareHIDScale:{_,_,_ in {scale+=1}},deliver:{_ in outputs+=1})
      check(rt.handle(event(.zero)) == .consumed && queries==1,"initial input accepted")
      moving=true;delays=[0.004,0.004];wall=1;motion=0.10;rt.tick()
      check(queries==3&&deadlineList[1]==deadlineList[2]&&deadlineList[1]==1.006,"tick uses same absolute deadline")
      check(outputs==0,"late tick never delivers")
      wall+=0.01;let raw=event(cursor)
      check(rt.handle(raw) == .passThrough&&point(raw)==(-15)&&scale==1&&queries==3,"tick timeout cooldown raw")
      wall+=0.1;motion=1;rt.tick();check(outputs==0,"discarded tail not replayed")
      moving=false;let after=event(cursor)
      check(rt.handle(after) == .consumed&&queries==4,"cooldown expires and fresh input can smooth")
      rt.stop()
    }
    }

    func testFinalWindowCheckSharesTickBudget() {
    func event(_ point:CGPoint)->CGEvent {
        let e=CGEvent(scrollWheelEvent2Source:CGEventSource(stateID:.privateState),units:.line,wheelCount:1,wheel1:1,wheel2:0,wheel3:0)!
        e.flags=[];e.location=point;return e
    }
    func point(_ event:CGEvent)->Double {event.getDoubleValueField(.scrollWheelEventPointDeltaAxis1)}
    let config=ScrollCoordinator.Configuration(enabled:true,speed:1.5,inverted:true,duration:0.2)
    let route=ScrollTarget(application:"fixture",windowID:7,scrollRegion:1)
    func check(_ ok:Bool,_ text:String){XCTAssertTrue(ok,text)}
    // Final window check consumes the same tick budget; late match cannot
    // authorize delivery. Timely second query and final check are allowed.
    for finalDelay in [0.001,0.003] {
      var wall=0.0,motion=0.0,cursor=CGPoint.zero,moving=false,outputs=0,queries=0,windows=0,deadlines=[Double]()
      let rt=ScrollRuntime(eventSender:{_ in 42},environment:{
        .init(selection:.selected(42),targetApplication:"fixture",configuration:config,cursorLocation:cursor,revision:1)
      },targetAt:{_,_ in fatalError("legacy")},
        targetAtWithinDeadline:{_,_,d in queries+=1;deadlines.append(d);if moving {wall+=0.002;cursor.x+=1};return route},
        windowStillMatchesWithinDeadline:{_,_,d in windows+=1;deadlines.append(d);wall+=finalDelay;return true},
        routeClock:{wall},clock:{motion},deliver:{e in outputs+=1;if moving {check(e.location.x==1,"post at verified second coordinate")}})
      check(rt.handle(event(.zero)) == .consumed,"window test accepted")
      for frame in 1...6 {motion=Double(frame)/120;rt.tick()}
      let previous=outputs, previousQueries=queries, previousDeadlines=deadlines.count
      check(previous>0,"window test warmup delivers")
      moving=true;motion=7.0/120;wall=1;rt.tick()
      check(queries==previousQueries+2&&windows==1&&Set(deadlines.dropFirst(previousDeadlines)).count==1,"final window same deadline")
      check(finalDelay<=0.001 ? outputs==previous+1:outputs==previous,"only timely final window check delivers")
      rt.stop()
    }
    }

    func testZeroOutputRegionChangeAndImmediateRetry() {
    func event(_ point:CGPoint)->CGEvent {
        let e=CGEvent(scrollWheelEvent2Source:CGEventSource(stateID:.privateState),units:.line,wheelCount:1,wheel1:1,wheel2:0,wheel3:0)!
        e.flags=[];e.location=point;return e
    }
    func point(_ event:CGEvent)->Double {event.getDoubleValueField(.scrollWheelEventPointDeltaAxis1)}
    let config=ScrollCoordinator.Configuration(enabled:true,speed:1.5,inverted:true,duration:0.2)
    let route=ScrollTarget(application:"fixture",windowID:7,scrollRegion:1)
    func check(_ ok:Bool,_ text:String){XCTAssertTrue(ok,text)}
    // A genuine region change still cancels prior output, even when
    // neither resolving nor output construction exceeds deadline.
    do {
      var motion=0.0,wall=0.0,cursor=CGPoint.zero,queries=0,outputs=0
      let rt=ScrollRuntime(eventSender:{_ in 42},environment:{
        .init(selection:.selected(42),targetApplication:"fixture",configuration:config,cursorLocation:cursor,revision:1)
      },targetAt:{_,_ in fatalError("legacy")},targetAtWithinDeadline:{point,_,_ in
        queries+=1;wall+=0.001;return .init(application:"fixture",windowID:7,scrollRegion:point.x<100 ? 1:2)
      },routeClock:{wall},clock:{motion},deliver:{_ in outputs+=1})
      check(rt.handle(event(.zero)) == .consumed,"region test accepted")
      cursor.x=150;motion=0.001;rt.tick();cursor.x=0;motion=0.1;rt.tick()
      check(outputs==0&&queries==2,"zero-output tick observes region change; no tail replay")
      check(rt.handle(event(.zero)) == .consumed&&queries==3,"non-timeout mismatch retries immediately")
      rt.stop()
    }
    }

    func testChangedGenerationRejectsRawMutation() {
    func event(_ point:CGPoint)->CGEvent {
        let e=CGEvent(scrollWheelEvent2Source:CGEventSource(stateID:.privateState),units:.line,wheelCount:1,wheel1:1,wheel2:0,wheel3:0)!
        e.flags=[];e.location=point;return e
    }
    func point(_ event:CGEvent)->Double {event.getDoubleValueField(.scrollWheelEventPointDeltaAxis1)}
    let config=ScrollCoordinator.Configuration(enabled:true,speed:1.5,inverted:true,duration:0.2)
    let route=ScrollTarget(application:"fixture",windowID:7,scrollRegion:1)
    func check(_ ok:Bool,_ text:String){XCTAssertTrue(ok,text)}
    // Revision changes mid-query invalidate the original event and old
    // motion: raw scaling must not use a stale configuration.
    do {
      var wall=0.0,revision:UInt64=1,scale=0,outputs=0
      let rt=ScrollRuntime(eventSender:{_ in 42},environment:{
        .init(selection:.selected(42),targetApplication:"fixture",configuration:config,cursorLocation:.zero,revision:revision)
      },targetAt:{_,_ in fatalError("legacy")},targetAtWithinDeadline:{_,_,_ in revision=2;wall+=0.008;return route},
        routeClock:{wall},clock:{0},prepareHIDScale:{_,_,_ in {scale+=1}},deliver:{_ in outputs+=1})
      let e=event(.zero)
      check(rt.handle(e) == .passThrough && point(e)==10&&scale==0&&outputs==0,"changed revision rejects late input without mutation")
      rt.stop()
    }
    }
    func testBorderlineMovingInputUsesNativeAndRecoversOnlyOnDelivery() {
        func event(_ point: CGPoint) -> CGEvent {
            let event = CGEvent(scrollWheelEvent2Source: CGEventSource(stateID: .privateState),
                                units: .line, wheelCount: 1, wheel1: 1, wheel2: 0, wheel3: 0)!
            event.flags = []; event.location = point
            return event
        }
        func point(_ event: CGEvent) -> Double { event.getDoubleValueField(.scrollWheelEventPointDeltaAxis1) }
        let config = ScrollCoordinator.Configuration(enabled: true, speed: 1.5, inverted: true, duration: 0.2)
        let route = ScrollTarget(application: "fixture", windowID: 7, scrollRegion: 1)
        func check(_ value: Bool, _ message: String) { XCTAssertTrue(value, message) }
    // Borderline moving route is individually cheap but two input checks
    // exceed 3ms. Reject before consuming and signal limited exactly once.
    do {
      var wall=0.0,motion=0.0,cursor=CGPoint(x:1,y:0),revision:UInt64=4,outputs=0,queries=0,scaled=0
      var moving=true,delay=0.002,status=[Bool](),deadlines=[Double]()
      var cfg=config
      let runtime=ScrollRuntime(eventSender:{_ in 42},environment:{
        .init(selection:.selected(42),targetApplication:"fixture",configuration:cfg,cursorLocation:cursor,revision:revision)
      },targetAt:{_,_ in fatalError("legacy")},
      targetAtWithinDeadline:{_,_,deadline in
        queries+=1;deadlines.append(deadline);wall+=delay;if moving{cursor.x+=1};return route
      },routeClock:{wall},clock:{motion},onRouteLimited:{status.append($0)},
      prepareHIDScale:{_,_,_ in {scaled+=1}},deliver:{_ in outputs+=1})
      let raw=event(.zero)
      check(runtime.handle(raw) == .passThrough,"borderline two 2ms input checks not consumed")
      check(queries==2&&deadlines==[0.003,0.003]&&scaled==1&&point(raw)==(-15)&&outputs==0,"borderline raw exactly once, shared 3ms")
      check(status==[true],"route limited once")
      for _ in 1...3 {
        wall+=0.005;motion+=0.005;let next=event(cursor)
        check(runtime.handle(next) == .passThrough && point(next)==(-15),"cooldown raw")
        runtime.tick()
      }
      check(status==[true]&&queries==2&&scaled==4&&outputs==0,"zero outputs/raw fallback do not clear limited")
      wall+=0.06;delay=0.0;moving=false;let verified=event(cursor)
      check(runtime.handle(verified) == .consumed&&status==[true],"timely admission alone does not clear status")
      for _ in 1...10{motion+=1.0/120;runtime.tick()}
      check(outputs>0&&status==[true,false],"timely delivery clears limited once")
      // A new slow input after recovery reports a new limited transition.
      wall+=0.06;delay=0.004
      check(runtime.handle(event(cursor)) == .passThrough&&status==[true,false,true],"new slow route limits again")
      // One explicit zero smoothing transition resets status.
      cfg.duration=0;revision+=1
      check(runtime.handle(event(cursor)) == .passThrough&&status==[true,false,true,false],"duration zero clears route limitation")
      runtime.stop()
      _=moving
    }
    }
}
