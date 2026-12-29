import XCTest
import Foundation
import ServiceManagement
import Darwin
@testable import WinMac

@MainActor
final class FeatureRuntimeTests: XCTestCase {
    func testEachFeatureAndSharedEventTapTransitions() async {
        var plan = FeatureServicePlan()
        var running = Set<FeatureService>()
        var starts: [FeatureService: Int] = [:]
        var stops: [FeatureService: Int] = [:]
        var dragCancels = 0, scrollCancels = 0
        let runtime = FeatureRuntime(preferences: { plan }, change: { service, enable in
            if enable {
                XCTAssertTrue(running.insert(service).inserted)
                starts[service, default: 0] += 1
            } else {
                XCTAssertNotNil(running.remove(service))
                stops[service, default: 0] += 1
            }
        }, cancelDrag: { dragCancels += 1 }, cancelScroll: { scrollCancels += 1 })
        runtime.setTrusted(true)
        XCTAssertTrue(running.isEmpty)
        plan.autoQuit = true; runtime.refreshPreferences()
        XCTAssertEqual(running, [.autoQuit])
        plan.snapShortcuts = true; runtime.refreshPreferences()
        XCTAssertEqual(running, [.autoQuit,.snapHotKeys])
        plan.snapDrag = true; runtime.refreshPreferences()
        XCTAssertEqual(running, [.autoQuit,.snapHotKeys,.eventTap])
        plan.mouse = true; plan.keyboard = true; runtime.refreshPreferences()
        XCTAssertEqual(running, Set(FeatureService.allCases))
        XCTAssertEqual(starts[.eventTap], 1)
        plan.snapDrag = false; plan.mouse = false; runtime.refreshPreferences()
        XCTAssertEqual(running, [.autoQuit,.snapHotKeys,.eventTap])
        XCTAssertEqual(dragCancels, 1); XCTAssertEqual(scrollCancels, 1)
        plan.keyboard = false; runtime.refreshPreferences()
        XCTAssertEqual(running, [.autoQuit,.snapHotKeys])
        XCTAssertEqual(stops[.eventTap], 1)
        runtime.setPaused(true); XCTAssertTrue(running.isEmpty)
        runtime.setTrusted(false); runtime.setPaused(false); XCTAssertTrue(running.isEmpty)
        runtime.setTrusted(true); XCTAssertEqual(running,[.autoQuit,.snapHotKeys])
        runtime.shutdown(); runtime.shutdown(); runtime.setTrusted(true)
        XCTAssertTrue(running.isEmpty)
        XCTAssertEqual(starts, stops)
        XCTAssertTrue(plan.autoQuit); XCTAssertTrue(plan.snapShortcuts)
    }

    func testSnapWarmupRequestedOnlyWhenDragBecomesActiveBeforeTapStarts() {
        var plan=FeatureServicePlan(keyboard:true)
        var transitions:[String]=[]
        let runtime=FeatureRuntime(preferences:{plan},change:{ service,start in
            if service == .eventTap && start {transitions.append("tap")}
        },prepareDrag:{transitions.append("warm")})
        runtime.setTrusted(true)
        XCTAssertEqual(transitions,["tap"])
        plan.snapDrag=true;runtime.refreshPreferences()
        runtime.refreshPreferences()
        XCTAssertEqual(transitions,["tap","warm"])
        runtime.setPaused(true);runtime.setPaused(false)
        XCTAssertEqual(transitions,["tap","warm","warm","tap"])
    }

    func testMouseOnlyDoesNotStartOrDrainKeyboardDragTap() {
        XCTAssertEqual(FeatureServicePlan(mouse: true).services, [.mouse])
        XCTAssertEqual(FeatureServicePlan(mouse: true, keyboard: true).services, [.mouse, .eventTap])
    }

    func testKeyboardDrainIsBoundedAndStaleCallbackCannotStopNewSession() async {
        var plan = FeatureServicePlan(keyboard: true)
        var pending = true
        var actions: [@MainActor @Sendable () -> Void] = []
        var cancels = 0, resets = 0
        let runtime = FeatureRuntime(preferences: { plan }, change: {_,_ in},
            pendingKeyboardRelease: { pending }, resetKeyboard: { pending = false; resets += 1 },
            scheduleDrain: { delay, action in
                XCTAssertEqual(delay, 3)
                actions.append(action)
                return { cancels += 1 }
            })
        runtime.setTrusted(true)
        plan.keyboard = false; runtime.refreshPreferences()
        XCTAssertEqual(runtime.requestedServices,[.eventTap])
        XCTAssertTrue(runtime.waitingForKeyboardDrain)
        pending = false; runtime.refreshPreferences()
        XCTAssertTrue(runtime.requestedServices.isEmpty); XCTAssertEqual(cancels,1)
        plan.keyboard = true; runtime.refreshPreferences()
        pending = true
        plan.keyboard = false; runtime.refreshPreferences()
        actions[0]()
        XCTAssertTrue(runtime.waitingForKeyboardDrain); XCTAssertEqual(resets,0)
        actions[1]()
        XCTAssertFalse(runtime.waitingForKeyboardDrain); XCTAssertEqual(resets,1)
        XCTAssertTrue(runtime.requestedServices.isEmpty)
        plan.keyboard = true; runtime.refreshPreferences()
        pending = true; plan.keyboard = false; runtime.refreshPreferences()
        runtime.setTrusted(false)
        XCTAssertFalse(runtime.waitingForKeyboardDrain)
        XCTAssertTrue(runtime.requestedServices.isEmpty)
        actions[2]()
        XCTAssertEqual(resets,1)
    }

    func testPendingReleaseRetriesOnPauseAndShutdownWithoutStartingServices() async {
        var mouseRetries = 0, hotKeyRetries = 0
        let runtime = FeatureRuntime(preferences: { FeatureServicePlan() },
            change: {_,_ in XCTFail("No service should start") },
            retryPendingMouseRestore: { mouseRetries += 1 },
            retryPendingHotKeyRelease: { hotKeyRetries += 1 })
        runtime.setTrusted(true)
        runtime.setPaused(true)
        XCTAssertEqual(mouseRetries,1); XCTAssertEqual(hotKeyRetries,1)
        runtime.shutdown(); runtime.shutdown()
        XCTAssertEqual(mouseRetries,2); XCTAssertEqual(hotKeyRetries,2)
        XCTAssertTrue(runtime.requestedServices.isEmpty)
    }

    func testIsolatedLoginPreferenceUsesOnlyInjectedAdapter() async throws {
        let suite = "winmac-y1-login-\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let prefsOnly = AppSettings(defaults: defaults)
        prefsOnly.launchAtLogin = true
        XCTAssertEqual(defaults.bool(forKey: "launchAtLogin"),true)
        XCTAssertNil(prefsOnly.launchAtLoginMessage)
        var requested: [Bool] = []
        var mockStatus: SMAppService.Status = .notRegistered
        let isolated = AppSettings(defaults: defaults, loginItem: LoginItemActions(
            status: { mockStatus }, setEnabled: { value in
                requested.append(value)
                mockStatus = value ? .enabled : .notRegistered
            }))
        isolated.launchAtLogin = true; isolated.launchAtLogin = false
        XCTAssertEqual(requested,[true,false])
        XCTAssertEqual(isolated.launchAtLoginMessage, L10n.text("Sistemde kapalı"))
        XCTAssertFalse(defaults.bool(forKey: "launchAtLogin"))
    }

    func testStaleLoginRegistrationCanBeRemovedWithoutRegisteringOrChangingPreference() async throws {
        let suite = "winmac-y1-login-\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        var state: SMAppService.Status = .enabled
        var requests: [Bool] = []
        let settings = AppSettings(defaults: defaults, loginItem: LoginItemActions(
            status: { state }, setEnabled: { enabled in
                requests.append(enabled)
                state = .notRegistered
            }))
        settings.refreshLoginItemStatus()
        XCTAssertTrue(settings.staleLoginItemRegistered)
        XCTAssertFalse(settings.launchAtLogin)
        settings.removeStaleLoginItem()
        XCTAssertEqual(requests, [false])
        XCTAssertFalse(settings.staleLoginItemRegistered)
        XCTAssertFalse(settings.launchAtLogin)
        XCTAssertNil(defaults.object(forKey: "launchAtLogin"))
        settings.removeStaleLoginItem()
        XCTAssertEqual(requests, [false])
    }

    func testStaleLoginRemovalFailureRetainsRetryAndSuccessfulRetryClearsIt() async throws {
        let suite = "winmac-y1-login-\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        var state: SMAppService.Status = .requiresApproval
        var requests: [Bool] = []
        let settings = AppSettings(defaults: defaults, loginItem: LoginItemActions(
            status: { state }, setEnabled: { enabled in
                requests.append(enabled)
                if requests.count == 1 { throw NSError(domain: "Fixture", code: 1) }
                state = .notRegistered
            }))
        settings.refreshLoginItemStatus()
        XCTAssertTrue(settings.staleLoginItemRegistered)
        settings.removeStaleLoginItem()
        XCTAssertTrue(settings.staleLoginItemRegistered)
        XCTAssertTrue(settings.launchAtLoginMessage?.hasPrefix(L10n.format("Başlangıç kaydı bırakılamadı: %@", "")) == true)
        settings.removeStaleLoginItem()
        XCTAssertEqual(requests, [false,false])
        XCTAssertFalse(settings.staleLoginItemRegistered)
        XCTAssertEqual(settings.launchAtLoginMessage, L10n.text("Sistemde kapalı"))
    }

    func testSyntheticResourceComparisonReportsOnlyCoordinatorCost() async {
        func usage() -> (Double, Int64) {
            var value = rusage()
            getrusage(RUSAGE_SELF, &value)
            let cpu = Double(value.ru_utime.tv_sec + value.ru_stime.tv_sec)
                + Double(value.ru_utime.tv_usec + value.ru_stime.tv_usec) / 1_000_000
            return (cpu, Int64(value.ru_maxrss))
        }
        func run(_ active: Bool) -> (Double,Int64,Int,Int) {
            let start = usage()
            let plan = FeatureServicePlan(mouse:active,snapDrag:active,snapShortcuts:active,
                                          autoQuit:active,keyboard:active)
            var transitions = 0
            let runtime = FeatureRuntime(preferences:{plan},change:{_,_ in transitions += 1})
            runtime.setTrusted(true)
            for _ in 0..<10_000 { runtime.refreshPreferences() }
            let services = runtime.requestedServices.count
            runtime.shutdown()
            let end = usage()
            return (end.0 - start.0,end.1,services,transitions)
        }
        let idle = run(false), active = run(true)
        print("Y1 synthetic coordinator only: 10000 reconciles idle CPU=\(idle.0)s peakRSS=\(idle.1)B services=\(idle.2) transitions=\(idle.3); active CPU=\(active.0)s peakRSS=\(active.1)B services=\(active.2) transitions=\(active.3); no real timers or OS listeners created")
        XCTAssertEqual(idle.2,0); XCTAssertEqual(idle.3,0)
        XCTAssertEqual(active.2,4); XCTAssertEqual(active.3,8)
    }
}
