import XCTest
@testable import WinMac

@MainActor
final class AutoQuitCoordinatorTests: XCTestCase {
    func testStartupZeroAndZeroWithoutDestroyedEventNeverQuit() {
        let fixture = AutoQuitFixture()
        fixture.poll(.empty)
        fixture.poll(.empty)
        fixture.runAll()
        XCTAssertTrue(fixture.requests.isEmpty)
        fixture.poll(.observed([fixture.firstWindow]))
        fixture.poll(.empty)
        fixture.destroy(fixture.firstWindow)
        fixture.runAll()
        XCTAssertTrue(fixture.requests.isEmpty)
    }

    func testTwoToOneThenLastDestroyedRequiresTwoDefiniteZeroChecks() {
        let fixture = AutoQuitFixture()
        fixture.poll(.observed([fixture.firstWindow, fixture.secondWindow]))
        fixture.destroy(fixture.firstWindow)
        XCTAssertTrue(fixture.jobs.isEmpty)
        fixture.poll(.observed([fixture.secondWindow]))
        fixture.destroy(fixture.secondWindow)
        XCTAssertEqual(fixture.jobs.map(\.delay), [0.05])
        fixture.observation = .empty
        fixture.runNext()
        XCTAssertEqual(fixture.jobs.map(\.delay), [2])
        XCTAssertTrue(fixture.requests.isEmpty)
        fixture.runNext()
        XCTAssertEqual(fixture.requests, [fixture.app.identity])
        fixture.poll(.empty)
        fixture.runAll()
        XCTAssertEqual(fixture.requests.count, 1)
    }

    func testUnknownOrBlockedBeforeZeroNeverArmsAndNoRepeatOnRefusalOrDialog() {
        let fixture = AutoQuitFixture()
        for state in [AutoQuitWindowObservation.unknown, .blocked] {
            fixture.poll(.observed([fixture.firstWindow]))
            fixture.poll(state)
            fixture.observation = .empty
            fixture.destroy(fixture.firstWindow)
            fixture.runAll()
            XCTAssertTrue(fixture.requests.isEmpty)
        }
        fixture.closeLast()
        fixture.runAll() // sink records a normal request, app deliberately stays running
        XCTAssertEqual(fixture.requests.count, 1)
        fixture.poll(.blocked) // save/cancel dialog is not an armable document
        fixture.destroy(fixture.firstWindow)
        fixture.poll(.empty)
        fixture.runAll()
        XCTAssertEqual(fixture.requests.count, 1)
        fixture.closeLast(window: fixture.secondWindow) // new real window can re-arm
        fixture.runAll()
        XCTAssertEqual(fixture.requests.count, 2)
    }

    func testUnknownAndReopenedWindowDuringBothVerificationStagesCancel() {
        for stage in 0..<2 {
            for observation in [AutoQuitWindowObservation.unknown, .blocked, .observed([.init(token: AnyHashable(99))])] {
                let fixture = AutoQuitFixture()
                fixture.closeLast()
                if stage == 1 { fixture.runNext() }
                fixture.observation = observation
                fixture.runAll()
                fixture.poll(.empty)
                fixture.runAll()
                XCTAssertTrue(fixture.requests.isEmpty)
            }
        }
    }

    func testReopenAndMinimizeNotificationsInvalidateEvenIfUndoneBeforePoll() {
        for stage in 0..<2 {
            let fixture = AutoQuitFixture()
            fixture.closeLast()
            if stage == 1 { fixture.runNext() }
            fixture.coordinator.windowEvent(.invalidated, for: fixture.app.identity)
            // A fast reopen/close or minimize/deminimize can leave the AX
            // list empty at execution; the intervening event still invalidates.
            fixture.observation = .empty
            fixture.runAll(includingCancelled: true)
            XCTAssertTrue(fixture.requests.isEmpty)
        }
    }

    func testHideUnhideAndAppInvalidationCancelPendingEvenWithoutPoll() {
        let fixture = AutoQuitFixture()
        fixture.closeLast()
        fixture.runNext()
        fixture.app.hidden = true
        fixture.coordinator.applicationInvalidated(fixture.app.identity)
        fixture.app.hidden = false
        fixture.runAll(includingCancelled: true)
        fixture.poll(.empty)
        XCTAssertTrue(fixture.requests.isEmpty)
    }

    func testFreshExecutionEligibilityRecheckedAfterDelay() {
        for mutate in [
            { (fixture: AutoQuitFixture) in fixture.app.hidden = true },
            { fixture in fixture.app.terminated = true },
            { fixture in fixture.app.regular = false },
            { fixture in fixture.app.finishedLaunching = false },
            { fixture in fixture.app.bundleID = "com.apple.finder" },
            { fixture in fixture.app.bundlePath = "/System/Library/CoreServices/Helper.app" },
            { fixture in fixture.config.trusted = false },
            { fixture in fixture.config.enabled = false },
            { fixture in fixture.config.exclusions = ["example.editor"] },
            { fixture in fixture.app.identityChanged(to: 99) }
        ] {
            let fixture = AutoQuitFixture()
            fixture.closeLast()
            fixture.runNext()
            mutate(fixture)
            fixture.runAll(includingCancelled: true)
            XCTAssertTrue(fixture.requests.isEmpty)
        }
    }

    func testDelayAndExclusionEditsCancelPriorRequestsIncludingEditRevert() {
        for change in 0..<2 {
            let fixture = AutoQuitFixture()
            fixture.closeLast()
            fixture.runNext()
            let original = fixture.config
            if change == 0 { fixture.config.delay = 4 } else { fixture.config.exclusions = ["example.editor"] }
            fixture.coordinator.configurationChanged()
            fixture.config = original
            fixture.coordinator.configurationChanged()
            XCTAssertTrue(fixture.jobs.allSatisfy(\.cancelled))
            fixture.runAll(includingCancelled: true)
            fixture.poll(.empty)
            XCTAssertTrue(fixture.requests.isEmpty)
        }
    }

    func testPausePermissionLossAndResumeDoNotInheritOldRequest() {
        let fixture = AutoQuitFixture()
        fixture.closeLast()
        fixture.runNext()
        fixture.coordinator.stop()
        fixture.config.trusted = false
        fixture.coordinator.start()
        fixture.coordinator.poll()
        fixture.config.trusted = true
        fixture.poll(.empty)
        fixture.runAll(includingCancelled: true)
        XCTAssertTrue(fixture.requests.isEmpty)
        fixture.closeLast()
        fixture.runAll()
        XCTAssertEqual(fixture.requests.count, 1)
    }

    func testPIDReuseAndLateTerminationOfOldProcessCannotEraseNewEvidence() {
        let fixture = AutoQuitFixture()
        let old = fixture.app.identity
        fixture.closeLast()
        fixture.runNext()
        fixture.app.identityChanged(to: 10)
        fixture.closeLast(window: fixture.secondWindow)
        fixture.coordinator.applicationInvalidated(old)
        fixture.runAll(includingCancelled: true)
        XCTAssertEqual(fixture.requests, [fixture.app.identity])
        XCTAssertNotEqual(fixture.app.identity, old)
    }

    func testProtectedExcludedAndYoungProcessesNeverInspectOrSchedule() {
        let fixture = AutoQuitFixture()
        fixture.app.bundleID = "com.winmac.app"
        fixture.poll(.observed([fixture.firstWindow]))
        fixture.destroy(fixture.firstWindow)
        XCTAssertEqual(fixture.inspections, 0)
        fixture.app.bundleID = "example.editor"
        fixture.config.exclusions = ["EXAMPLE.EDITOR"]
        fixture.poll(.observed([fixture.firstWindow]))
        fixture.destroy(fixture.firstWindow)
        XCTAssertEqual(fixture.inspections, 0)
        fixture.config.exclusions = []
        fixture.app.identityChanged(to: 99)
        fixture.poll(.observed([fixture.firstWindow]))
        fixture.destroy(fixture.firstWindow)
        XCTAssertEqual(fixture.inspections, 0)
        XCTAssertTrue(fixture.jobs.isEmpty)
    }

    func testDuplicateDelayedCallbacksCannotScheduleOrRequestTwice() {
        let fixture = AutoQuitFixture()
        fixture.closeLast()
        let confirm = fixture.jobs[0].action
        fixture.runNext()
        confirm()
        XCTAssertEqual(fixture.jobs.count, 1)
        let finish = fixture.jobs[0].action
        fixture.runNext()
        finish()
        XCTAssertEqual(fixture.requests.count, 1)
    }

    func testEligibleEmptyAppCreationAndDestructionBetweenPolls() {
        let fixture = AutoQuitFixture()
        fixture.observation = .empty
        fixture.coordinator.applicationAvailable(fixture.app.identity)
        XCTAssertEqual(fixture.inspections, 1)
        XCTAssertTrue(fixture.jobs.isEmpty)
        fixture.observation = .observed([fixture.firstWindow])
        fixture.coordinator.windowEvent(.created, for: fixture.app.identity)
        XCTAssertEqual(fixture.inspections, 2, "Created event immediately observes and registers")
        fixture.observation = .empty
        fixture.destroy(fixture.firstWindow)
        fixture.runAll()
        XCTAssertEqual(fixture.requests, [fixture.app.identity])
        fixture.runAll()
        XCTAssertEqual(fixture.requests.count, 1)
    }

    func testCreateAlreadyGoneBeforePositiveRegistrationNeverCloses() {
        let fixture = AutoQuitFixture()
        fixture.observation = .empty
        fixture.coordinator.applicationAvailable(fixture.app.identity)
        fixture.coordinator.windowEvent(.created, for: fixture.app.identity)
        fixture.destroy(fixture.firstWindow)
        fixture.runAll()
        XCTAssertTrue(fixture.requests.isEmpty)
    }

    func testActivationAfterCreatedDoesNotDiscardNewPositiveEvidence() {
        let fixture = AutoQuitFixture()
        fixture.observation = .observed([fixture.firstWindow])
        fixture.coordinator.windowEvent(.created, for: fixture.app.identity)
        let count = fixture.inspections
        fixture.observation = .empty
        fixture.coordinator.applicationAvailable(fixture.app.identity)
        XCTAssertEqual(fixture.inspections, count)
        fixture.destroy(fixture.firstWindow)
        fixture.runAll()
        XCTAssertEqual(fixture.requests.count, 1)
    }

    func testWindowlessUserReactivationCancelsPendingNormalQuit() {
        let fixture = AutoQuitFixture()
        fixture.closeLast()
        fixture.runNext()
        fixture.coordinator.applicationAvailable(fixture.app.identity)
        fixture.runAll(includingCancelled: true)
        XCTAssertTrue(fixture.requests.isEmpty)
    }

    func testLaunchQueuedUntilGraceAndThenPrioritizedWithoutStarvingFairScan() {
        let fixture = AutoQuitFixture()
        fixture.app.identityChanged(to: 99)
        let others = (1...10).map { pid in
            AutoQuitApplication(identity: .init(pid: Int32(pid + 100), launchDate: Date(timeIntervalSince1970: 1)),
                bundleID: "example.app.\(pid)", name: "Application", bundlePath: "/Applications/Example.app")
        }
        fixture.otherApps = [fixture.app] + others
        fixture.coordinator.applicationAvailable(fixture.app.identity)
        XCTAssertEqual(fixture.inspections, 0)
        fixture.coordinator.poll()
        XCTAssertFalse(fixture.inspectedPIDs.contains(fixture.app.identity.pid))
        let previous = fixture.inspections
        fixture.now = Date(timeIntervalSince1970: 104)
        fixture.coordinator.poll()
        XCTAssertEqual(fixture.inspectedPIDs[previous], fixture.app.identity.pid)
        XCTAssertEqual(fixture.inspections - previous, 4)
    }

    func testEventBurstCoalescesAndBackgroundScanRemainsBounded() {
        let fixture = AutoQuitFixture()
        let apps = (1...12).map { pid in
            AutoQuitApplication(identity: .init(pid: Int32(pid + 100), launchDate: Date(timeIntervalSince1970: 1)),
                bundleID: "example.app.\(pid)", name: "Application", bundlePath: "/Applications/Example.app")
        }
        fixture.otherApps = apps
        fixture.observation = .empty
        for app in apps { fixture.coordinator.applicationAvailable(app.identity) }
        XCTAssertEqual(fixture.inspections, 4)
        for _ in 0..<20 { fixture.coordinator.applicationAvailable(apps.last!.identity) }
        XCTAssertEqual(fixture.inspections, 4)
        for _ in 0..<4 {
            let previous = fixture.inspections
            fixture.coordinator.poll()
            XCTAssertEqual(fixture.inspections - previous, 4)
        }
        XCTAssertEqual(Set(fixture.inspectedPIDs), Set(apps.map { $0.identity.pid }))
    }

    func testDestroyOrConfigResetDuringRemoteReadCannotArmStalePositiveSnapshot() {
        for reset in [false, true] {
            let fixture = AutoQuitFixture()
            fixture.observation = .observed([fixture.firstWindow])
            fixture.onInspect = {
                fixture.onInspect = nil
                fixture.observation = .empty
                if reset { fixture.coordinator.configurationChanged() }
                else { fixture.destroy(fixture.firstWindow) }
            }
            fixture.coordinator.applicationAvailable(fixture.app.identity)
            fixture.destroy(fixture.firstWindow)
            fixture.runAll(includingCancelled: true)
            XCTAssertTrue(fixture.requests.isEmpty)
        }
    }

    func testReentrantOtherAppEventAndPollDoNotStackRemoteReads() {
        let fixture = AutoQuitFixture()
        let other = AutoQuitApplication(identity: .init(pid: 77, launchDate: Date(timeIntervalSince1970: 1)),
            bundleID: "example.other", name: "Other", bundlePath: "/Applications/Other.app")
        fixture.otherApps = [fixture.app, other]
        fixture.observation = .empty
        fixture.onInspect = {
            fixture.onInspect = nil
            fixture.coordinator.applicationAvailable(other.identity)
            fixture.coordinator.poll()
            XCTAssertEqual(fixture.inspections, 1, "Remote AX queries must not nest")
        }
        fixture.coordinator.applicationAvailable(fixture.app.identity)
        XCTAssertEqual(fixture.inspections, 1)
        fixture.coordinator.poll()
        XCTAssertEqual(fixture.inspectedPIDs[1], other.identity.pid)
        XCTAssertEqual(fixture.inspections, 3)
    }

    func testUnexpectedDestroyReentrantDuringEitherZeroCheckCannotAuthorizeQuit() {
        for stage in 0..<2 {
            let fixture = AutoQuitFixture()
            fixture.closeLast()
            if stage == 1 { fixture.runNext() }
            fixture.onInspect = {
                fixture.onInspect = nil
                // Untracked destruction does not clear the token itself,
                // but it invalidates the in-flight read's event revision.
                fixture.destroy(fixture.secondWindow)
            }
            fixture.runAll(includingCancelled: true)
            XCTAssertTrue(fixture.requests.isEmpty)
        }
    }

    func testNewCreatedEventDuringDelayedCloseCancelsOldTokenAndTracksAnotherWindow() {
        let fixture = AutoQuitFixture()
        fixture.closeLast()
        fixture.runNext()
        fixture.observation = .observed([fixture.secondWindow])
        fixture.coordinator.windowEvent(.created, for: fixture.app.identity)
        fixture.observation = .empty
        fixture.destroy(fixture.secondWindow)
        fixture.runAll(includingCancelled: true)
        XCTAssertEqual(fixture.requests, [fixture.app.identity])
    }

    func testPollingBoundedFairAndDisabledDoesNotInspect() {
        let fixture = AutoQuitFixture()
        let apps = (1...10).map { pid in
            AutoQuitApplication(identity: .init(pid: Int32(pid + 100), launchDate: Date(timeIntervalSince1970: 1)),
                bundleID: "example.app.\(pid)", name: "Application", bundlePath: "/Applications/Example.app")
        }
        fixture.otherApps = apps
        fixture.coordinator.poll()
        XCTAssertEqual(fixture.inspectedPIDs.count, 4)
        fixture.coordinator.poll()
        XCTAssertEqual(fixture.inspectedPIDs.count, 8)
        fixture.coordinator.poll()
        XCTAssertEqual(Set(fixture.inspectedPIDs), Set(apps.map { $0.identity.pid }))
        fixture.config.enabled = false
        let previous = fixture.inspections
        fixture.coordinator.poll()
        XCTAssertEqual(fixture.inspections, previous)
    }
    @MainActor func testExplicitOverrideNeverArmsCurrentLaunchAndNewWindowMustBeObserved() {
        let fixture=AutoQuitFixture()
        fixture.config.exclusions=["example.editor"]
        fixture.poll(.observed([fixture.firstWindow]))
        XCTAssertTrue(fixture.inspectedPIDs.isEmpty)
        let old=fixture.app.identity
        fixture.config.exclusions=[]
        XCTAssertTrue(fixture.config.protection.removeProtection(bundleID:"example.editor",at:fixture.now,running:[old]))
        fixture.coordinator.configurationChanged()
        fixture.poll(.observed([fixture.firstWindow]))
        fixture.observation = .empty
        fixture.destroy(fixture.firstWindow);fixture.runAll(includingCancelled:true)
        XCTAssertTrue(fixture.requests.isEmpty)
        fixture.app = .init(identity:.init(pid:old.pid,launchDate:fixture.now.addingTimeInterval(1)),bundleID:"example.editor",name:"Editor",bundlePath:"/Applications/Editor.app")
        fixture.now=fixture.now.addingTimeInterval(10)
        fixture.poll(.empty);fixture.destroy(fixture.firstWindow);fixture.runAll()
        XCTAssertTrue(fixture.requests.isEmpty)
        fixture.closeLast();fixture.runAll()
        XCTAssertEqual(fixture.requests,[fixture.app.identity])
    }

    @MainActor
    func testDueConfirmOrFinishDuringUnrelatedAXReadDefersWithoutNestedQuery() {
        for stage in 0..<2 {
            let f=AutoQuitFixture()
            let b=AutoQuitApplication(identity:.init(pid:77,launchDate:Date(timeIntervalSince1970:1)),
                bundleID:"example.other",name:"Other",bundlePath:"/Applications/Other.app")
            f.closeLast();f.otherApps=[f.app,b]
            if stage==1 { f.runNext() }
            f.observation = .empty
            let before=f.inspections
            f.onInspect={
                f.onInspect=nil;f.runNext()
                XCTAssertEqual(f.inspections,before+1,"No nested AX read")
            }
            f.coordinator.applicationAvailable(b.identity)
            XCTAssertNil(f.onInspect,"Unrelated B must really inspect and invoke due callback")
            XCTAssertTrue(f.requests.isEmpty)
            f.runAll()
            XCTAssertEqual(f.requests,[f.app.identity])
        }
    }

    @MainActor
    func testDeferredQuitInvalidatedOnConfigurationOrNewWindow() {
        for stage in 0..<2 { for configChange in [false,true] {
            let f=AutoQuitFixture()
            let b=AutoQuitApplication(identity:.init(pid:77,launchDate:Date(timeIntervalSince1970:1)),
                bundleID:"example.other",name:"Other",bundlePath:"/Applications/Other.app")
            f.closeLast();f.otherApps=[f.app,b]
            if stage==1 {f.runNext()}
            f.observation = .empty
            f.onInspect={f.onInspect=nil;f.runNext()}
            f.coordinator.applicationAvailable(b.identity)
            XCTAssertNil(f.onInspect)
            if configChange {f.coordinator.configurationChanged()}
            else {f.observation = .observed([f.secondWindow]);f.coordinator.windowEvent(.created,for:f.app.identity)}
            f.runAll(includingCancelled:true)
            XCTAssertTrue(f.requests.isEmpty)
        }}
    }


    @MainActor
    func testBusyDeferralExhaustionNeverQuitsAndDuplicateAttemptIgnored() {
        for stage in 0..<2 {
            let f=AutoQuitFixture()
            let b=AutoQuitApplication(identity:.init(pid:77,launchDate:Date(timeIntervalSince1970:1)),
                bundleID:"example.other",name:"Other",bundlePath:"/Applications/Other.app")
            f.closeLast();f.otherApps=[f.app,b]
            if stage==1 {f.runNext()}
            let original=try? XCTUnwrap(f.jobs.first)
            f.onInspect={
                f.onInspect=nil
                f.runNext()
                let after=f.jobs.count
                original?.action() // already consumed attempt must not enqueue again
                XCTAssertEqual(f.jobs.count,after)
                for _ in 0..<6 {f.runNext()}
            }
            f.coordinator.applicationAvailable(b.identity)
            XCTAssertNil(f.onInspect)
            f.runAll(includingCancelled:true)
            XCTAssertTrue(f.jobs.isEmpty)
            XCTAssertTrue(f.requests.isEmpty)
        }
    }

    @MainActor
    func testUnexpectedDestroyDuringDeferredStageInvalidatesRevision() {
        for stage in 0..<2 {
            let f=AutoQuitFixture()
            let b=AutoQuitApplication(identity:.init(pid:77,launchDate:Date(timeIntervalSince1970:1)),
                bundleID:"example.other",name:"Other",bundlePath:"/Applications/Other.app")
            f.closeLast();f.otherApps=[f.app,b]
            if stage==1 {f.runNext()}
            f.onInspect={f.onInspect=nil;f.runNext()}
            f.coordinator.applicationAvailable(b.identity)
            XCTAssertNil(f.onInspect)
            f.coordinator.windowEvent(.destroyed(f.secondWindow),for:f.app.identity)
            f.runAll(includingCancelled:true)
            XCTAssertTrue(f.requests.isEmpty)
        }
    }

}

private extension AutoQuitApplication {
    mutating func identityChanged(to launchTime: TimeInterval) {
        self = .init(identity: .init(pid: identity.pid, launchDate: Date(timeIntervalSince1970: launchTime)),
                     bundleID: bundleID, name: name, bundlePath: bundlePath, regular: regular,
                     finishedLaunching: finishedLaunching, terminated: terminated, hidden: hidden)
    }


}

@MainActor
private final class AutoQuitFixture {
    final class Job {
        let delay: TimeInterval
        let action: @MainActor @Sendable () -> Void
        var cancelled = false
        init(delay: TimeInterval, action: @escaping @MainActor @Sendable () -> Void) {
            self.delay = delay; self.action = action
        }
    }
    var config = AutoQuitConfiguration(enabled: true, trusted: true, exclusions: [], delay: 2)
    var app = AutoQuitApplication(identity: .init(pid: 42, launchDate: Date(timeIntervalSince1970: 1)),
        bundleID: "example.editor", name: "Editor", bundlePath: "/Applications/Editor.app")
    let firstWindow = AutoQuitWindowID(token: AnyHashable(1))
    let secondWindow = AutoQuitWindowID(token: AnyHashable(2))
    var observation: AutoQuitWindowObservation = .unknown
    var now = Date(timeIntervalSince1970: 100)
    var onInspect: (() -> Void)?
    var removedObservers = [AutoQuitProcessIdentity]()
    var requests = [AutoQuitProcessIdentity]()
    var jobs = [Job]()
    var inspectedPIDs = [Int32]()
    var inspections: Int { inspectedPIDs.count }
    var otherApps: [AutoQuitApplication]?

    lazy var coordinator = AutoQuitCoordinator(
        ownPID: 3, configuration: { [unowned self] in config },
        applications: { [unowned self] in otherApps ?? [app] },
        currentApplication: { [unowned self] pid in (otherApps ?? [app]).first { $0.identity.pid == pid } },
        inspect: { [unowned self] identity in
            inspectedPIDs.append(identity.pid)
            let result = observation
            onInspect?()
            return result
        },
        removeObserver: { [unowned self] in removedObservers.append($0) },
        schedule: { [unowned self] interval, action in
            let job = Job(delay: interval, action: action)
            jobs.append(job)
            return { job.cancelled = true }
        },
        requestNormalQuit: { [unowned self] in requests.append($0) },
        clock: { [unowned self] in now }
    )

    init() { coordinator.start() }
    func poll(_ value: AutoQuitWindowObservation) { observation = value; coordinator.poll() }
    func destroy(_ window: AutoQuitWindowID) { coordinator.windowEvent(.destroyed(window), for: app.identity) }
    func closeLast(window: AutoQuitWindowID? = nil) {
        let id = window ?? firstWindow
        poll(.observed([id]))
        observation = .empty
        destroy(id)
    }
    func runNext(includingCancelled: Bool = false) {
        guard !jobs.isEmpty else { return }
        let job = jobs.removeFirst()
        if !job.cancelled || includingCancelled { job.action() }
    }
    func runAll(includingCancelled: Bool = false) {
        for _ in 0..<20 where !jobs.isEmpty { runNext(includingCancelled: includingCancelled) }
    }
}
