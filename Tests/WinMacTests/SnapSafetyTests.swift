import XCTest
import AppKit
import Carbon
import CoreGraphics
@testable import WinMac

final class SnapSafetyTests: XCTestCase {
    func testDisabledDragDoesNotQueryFocusedWindow() async {
        await MainActor.run {
            var queries = 0
            let engine = SnapEngine(dragEnabled: { false }, windowAt: { _ in
                queries += 1
                return nil
            })
            engine.handleMouseDown(point: .zero)
            XCTAssertEqual(queries, 0)
        }
    }

    func testEnablingDragAllowsWindowQuery() async {
        await MainActor.run {
            var enabled = false
            var queries = 0
            let engine = SnapEngine(dragEnabled: { enabled }, windowAt: { _ in queries += 1; return nil })
            engine.handleMouseDown(point: .zero)
            enabled = true
            engine.handleMouseDown(point: .zero)
            XCTAssertEqual(queries, 1)
        }
    }

    func testExcludedApplicationsAreRecognized() async {
        await MainActor.run {
            XCTAssertTrue(SnapEngine.isExcluded(bundleID: "com.valvesoftware.steam", name: "Steam"))
            XCTAssertTrue(SnapEngine.isExcluded(bundleID: "example.game", name: "League Client"))
            XCTAssertFalse(SnapEngine.isExcluded(bundleID: "example.editor", name: "Editor"))
        }
    }

    @MainActor
    func testRapidDropWithoutAnyPreviewUsesMouseUpScreenAndSameCapturedWindow() {
        let rig = SnapTestRig()
        let original = rig.first.state!.frame
        rig.beginDrag()
        rig.first.state?.frame.origin.x = -80
        let point = CGPoint(x: -1, y: 400)
        rig.engine.handleMouseUp(point: point)
        XCTAssertTrue(rig.previews.isEmpty)
        XCTAssertTrue(rig.first.writes.isEmpty)
        XCTAssertEqual(rig.jobs.count, 1)
        rig.runJobs()
        XCTAssertEqual(rig.first.writes, [CGRect(x: -600, y: -60, width: 600, height: 800)])
        rig.engine.handleShortcutAction(.restore)
        XCTAssertEqual(rig.first.state?.frame, original)
    }

    @MainActor
    func testRapidDropRejectsMissingInitialIdentityResizeFalseClickOrDifferentFocus() {
        for condition in 0..<8 {
            let rig = SnapTestRig()
            if condition == 0 { rig.clicked = nil }
            if condition == 1 { rig.first.windowNumber = nil }
            rig.beginDrag()
            rig.first.state?.frame.origin.x += condition == 2 ? 14 : 25
            if condition == 3 { rig.first.state?.frame.size.width += 2 }
            if condition == 4 { rig.focused = SnapTestWindow(id: 2) }
            if condition == 5 { rig.first.windowNumber = 77 } // same AX identity, different native window
            if condition == 6 { rig.first.state?.isFullScreen = true }
            if condition == 7 { rig.displays.reverse() }
            rig.engine.handleMouseUp(point: .init(x: 1, y: 400))
            rig.runJobs()
            XCTAssertTrue(rig.first.writes.isEmpty, "Condition \(condition)")
            XCTAssertTrue(rig.focused?.writes.isEmpty ?? true)
        }
        // A window moved by another source while the pointer did not
        // actually travel must not be treated as a drag.
        let rig = SnapTestRig()
        rig.engine.handleMouseDown(point: .init(x: 1, y: 400))
        rig.first.state?.frame.origin.x += 25
        rig.engine.handleMouseUp(point: .init(x: 1, y: 400))
        rig.runJobs()
        XCTAssertTrue(rig.first.writes.isEmpty)
    }

    @MainActor
    func testRapidDropRejectsTopologyDisconnectAndExternalMoveAfterRelease() {
        for condition in 0..<4 {
            let rig = SnapTestRig()
            rig.beginDrag()
            rig.first.state?.frame.origin.x = -80
            rig.engine.handleMouseUp(point: .init(x: -1, y: 400))
            XCTAssertEqual(rig.jobs.count, 1)
            switch condition {
            case 0: rig.displays = [rig.primary]
            case 1: rig.first.state?.frame.origin.x += 40
            case 2: rig.dragEnabled = false
            default: rig.focused = SnapTestWindow(id: 2)
            }
            rig.runJobs()
            XCTAssertTrue(rig.first.writes.isEmpty)
        }
    }

    @MainActor
    func testDragAwayRestoresOriginalSizeAtCursorAndNewSnapHistoryUsesRestoredFrame() {
        let rig = SnapTestRig()
        let initial = rig.first.state!.frame
        rig.engine.handleShortcutAction(.maximize)
        rig.engine.handleMouseDown(point: .init(x: 500, y: 820))
        rig.first.state?.frame.origin = .init(x: 50, y: 0)
        let cursor = CGPoint(x: 650, y: 780)
        rig.engine.handleMouseDrag(point: cursor)
        let restored = CGRect(x: 450, y: 500, width: initial.width, height: initial.height)
        XCTAssertEqual(rig.first.state?.frame, restored)
        XCTAssertTrue(restored.contains(cursor))
        XCTAssertNil(rig.engine.currentDragSnapTarget)
        rig.engine.handleMouseDrag(point: cursor)
        XCTAssertEqual(rig.first.writes.count, 2, "Only one restore")
        rig.engine.handleMouseUp(point: cursor)
        rig.runJobs()
        rig.engine.handleShortcutAction(.restore)
        XCTAssertEqual(rig.first.writes.count, 2, "Old snap history was consumed")
        rig.engine.handleShortcutAction(.leftHalf)
        rig.engine.handleShortcutAction(.restore)
        XCTAssertEqual(rig.first.state?.frame, restored)
    }

    @MainActor
    func testRapidDragAwayRestoresOnlyAfterMouseUpAndCancelsOnFocusLoss() {
        for losesFocus in [false, true] {
            let rig = SnapTestRig()
            rig.engine.handleShortcutAction(.maximize)
            rig.engine.handleMouseDown(point: .init(x: 500, y: 820))
            rig.first.state?.frame.origin = .init(x: 50, y: 0)
            rig.engine.handleMouseUp(point: .init(x: 650, y: 780))
            XCTAssertEqual(rig.jobs.count, 1)
            XCTAssertEqual(rig.first.writes.count, 1)
            if losesFocus { rig.focused = SnapTestWindow(id: 2) }
            rig.runJobs()
            XCTAssertEqual(rig.first.writes.count, losesFocus ? 1 : 2)
            if !losesFocus { XCTAssertEqual(rig.first.state?.frame, CGRect(x: 450, y: 500, width: 400, height: 300)) }
        }
    }

    @MainActor
    func testDragAwayWithoutOurHistoryOrWithReusedNativeWindowDoesNotRestore() {
        for hasHistory in [false, true] {
            let rig = SnapTestRig()
            if hasHistory { rig.engine.handleShortcutAction(.maximize); rig.first.windowNumber = 88 }
            else { rig.first.state?.frame = rig.primary.visibleFrame }
            rig.engine.handleMouseDown(point: .init(x: 500, y: 820))
            rig.first.state?.frame.origin = .init(x: 50, y: 0)
            rig.engine.handleMouseDrag(point: .init(x: 650, y: 780))
            XCTAssertEqual(rig.first.writes.count, hasHistory ? 1 : 0)
        }
    }

    @MainActor
    func testDragAwayFailedWriteDoesNotConsumeOriginalHistory() {
        let rig = SnapTestRig()
        let original = rig.first.state!.frame
        rig.engine.handleShortcutAction(.maximize)
        let snapped = rig.first.state!.frame
        rig.engine.handleMouseDown(point: .init(x: 500, y: 820))
        rig.first.state?.frame.origin = .init(x: 50, y: 0)
        rig.first.writeOverride = { _ in false }
        rig.engine.handleMouseDrag(point: .init(x: 650, y: 780))
        XCTAssertNil(rig.engine.currentDragSnapTarget)
        rig.engine.handleMouseUp(point: .init(x: 1, y: 400))
        rig.runJobs()
        rig.first.writeOverride = nil
        rig.first.state?.frame = snapped
        rig.engine.handleShortcutAction(.restore)
        XCTAssertEqual(rig.first.state?.frame, original)
    }

    @MainActor
    func testPreviewPreferenceDoesNotRemoveSnapTarget() {
        let rig = SnapTestRig()
        rig.previewEnabled = false
        rig.beginDrag()
        rig.moveToLeftEdge()
        XCTAssertEqual(rig.engine.currentDragSnapTarget, .leftHalf)
        XCTAssertTrue(rig.previews.isEmpty)
        rig.engine.handleMouseUp(point: .init(x: 1, y: 400))
        rig.runJobs()
        XCTAssertEqual(rig.first.writes, [CGRect(x: 0, y: 40, width: 600, height: 800)])
    }

    @MainActor
    func testNewMouseDownClearsPreviousPreviewWhenNoWindowIsFocused() {
        let rig = SnapTestRig()
        rig.beginDrag()
        rig.moveToLeftEdge()
        let hidden = rig.hidden
        rig.clicked = nil
        rig.engine.handleMouseDown(point: .zero)
        XCTAssertNil(rig.engine.currentDragSnapTarget)
        XCTAssertEqual(rig.hidden, hidden + 1)
    }

    @MainActor
    func testWorkspaceTransitionsInvalidateQueuedDragAndPendingNativeDrop() {
        let workspace = NotificationCenter(), display = NotificationCenter()
        let gate = SnapContextGate()
        for event in SnapContextGate.workspaceEvents + [NSApplication.didChangeScreenParametersNotification] {
            let rig = SnapTestRig()
            gate.start(displayCenter: display, workspaceCenter: workspace) { rig.engine.cancelPendingDrag() }
            rig.beginDrag(); rig.moveToLeftEdge()
            XCTAssertEqual(rig.engine.currentDragSnapTarget, .leftHalf)
            let captured = gate.generation
            let center = event == NSApplication.didChangeScreenParametersNotification ? display : workspace
            center.post(name:event, object:nil)
            XCTAssertFalse(gate.isCurrent(captured))
            XCTAssertNil(rig.engine.currentDragSnapTarget)
            // Previously queued mouse-up has an invalid generation.
            if gate.isCurrent(captured) { rig.engine.handleMouseUp(point:.init(x:1,y:400)) }
            rig.runJobs()
            XCTAssertTrue(rig.first.writes.isEmpty)

            // A fresh drag can queue a native drop; another transition
            // cancels the engine's own delayed job, too.
            rig.beginDrag(); rig.moveToLeftEdge()
            rig.engine.handleMouseUp(point:.init(x:1,y:400))
            XCTAssertFalse(rig.jobs.isEmpty)
            center.post(name:event, object:nil)
            rig.runJobs()
            XCTAssertTrue(rig.first.writes.isEmpty)
            gate.stop()
            let stopped = gate.generation
            center.post(name:event, object:nil)
            XCTAssertTrue(gate.isCurrent(stopped))
        }
    }

    @MainActor
    func testOnlyFourActualCtrlOptionArrowRegistrationsExist() {
        XCTAssertEqual(HotKeyManager.registrationOptions, UInt32(kEventHotKeyExclusive))
        let definitions = HotKeyManager.definitions
        XCTAssertEqual(definitions.map(\.keyCode), [kVK_LeftArrow, kVK_RightArrow, kVK_UpArrow, kVK_DownArrow].map(UInt32.init))
        XCTAssertEqual(definitions.map(\.modifiers), Array(repeating: UInt32(controlKey | optionKey), count: 4))
        XCTAssertEqual(definitions.map(\.action), [.leftHalf, .rightHalf, .maximize, .restore])
        XCTAssertEqual(Set(definitions.map(\.id)).count, 4)
        var registered: [HotKeyManager.Definition] = []
        var released: [UInt32] = []
        let controller = HotKeyRegistrationController<HotKeyManager.Definition, UInt32>(definitions: definitions,
            register: { registered.append($0); return .success($0.id) },
            unregister: { released.append($0); return true })
        XCTAssertNil(controller.sync(preferenceEnabled: true, accessibilityTrusted: true))
        XCTAssertEqual(registered, definitions)
        XCTAssertTrue(controller.isFullyRegistered)
        XCTAssertNil(controller.setEnabled(false))
        XCTAssertEqual(released, definitions.map(\.id))
        XCTAssertFalse(controller.isFullyRegistered)
    }

    @MainActor
    func testRestoreRemembersWindowAcrossRepeatedMaximizeAndHalf() {
        let rig = SnapTestRig()
        let original = rig.first.state!.frame
        rig.engine.handleShortcutAction(.maximize)
        XCTAssertEqual(rig.first.state?.frame, rig.primary.visibleFrame)
        rig.engine.handleShortcutAction(.maximize)
        XCTAssertEqual(rig.first.writes.count, 1)
        rig.engine.handleShortcutAction(.rightHalf)
        rig.engine.handleShortcutAction(.rightHalf)
        XCTAssertEqual(rig.first.writes.count, 2)
        rig.engine.handleShortcutAction(.restore)
        XCTAssertEqual(rig.first.state?.frame, original)
        rig.engine.handleShortcutAction(.restore)
        XCTAssertEqual(rig.first.writes.count, 3)
    }

    @MainActor
    func testRestoreRetainsHistoryAcrossTransientUnknownNativeIDButNotKnownMismatch() {
        for mismatch in [false,true] {
            let rig=SnapTestRig(),original=rig.first.state!.frame
            let number=rig.first.windowNumber
            rig.engine.handleShortcutAction(.maximize)
            rig.first.windowNumber=nil
            rig.engine.handleShortcutAction(.restore)
            rig.engine.handleShortcutAction(.leftHalf)
            XCTAssertEqual(rig.first.writes.count,1)
            rig.first.windowNumber=mismatch ? 88:number
            rig.engine.handleShortcutAction(.restore)
            XCTAssertEqual(rig.first.writes.count,mismatch ? 1:2)
            XCTAssertEqual(rig.first.state?.frame,mismatch ? rig.primary.visibleFrame:original)
            rig.first.windowNumber=number
            rig.engine.handleShortcutAction(.restore)
            XCTAssertEqual(rig.first.writes.count,mismatch ? 1:2)
        }
    }

    @MainActor
    func testExplicitShortcutRecoversVerifiedEntirelyOffscreenWindowNotRestore() {
        let rig=SnapTestRig()
        rig.displays=[rig.primary]
        rig.first.state?.frame=CGRect(x:1400,y:160,width:400,height:300)
        rig.engine.handleShortcutAction(.maximize)
        XCTAssertEqual(rig.first.state?.frame,rig.primary.visibleFrame)
        rig.engine.handleShortcutAction(.restore)
        XCTAssertEqual(rig.first.writes.count,1,"Offscreen original is not restored onto absent display")
        let uncertain=SnapTestRig()
        uncertain.displays=[uncertain.primary]
        uncertain.first.state?.frame=CGRect(x:1400,y:160,width:400,height:300)
        uncertain.first.windowNumber=nil
        uncertain.engine.handleShortcutAction(.maximize)
        XCTAssertTrue(uncertain.first.writes.isEmpty)
    }

    @MainActor
    func testHistoryIsIndependentPerWindowAndProcessLaunch() {
        let rig = SnapTestRig()
        let original = rig.first.state!.frame
        let second = SnapTestWindow(id: 2, pid: rig.first.id.pid, frame: .init(x: 300, y: 200, width: 500, height: 400))
        let secondOriginal = second.state!.frame
        rig.engine.handleShortcutAction(.maximize)
        rig.focused = second
        rig.engine.handleShortcutAction(.leftHalf)
        rig.focused = rig.first
        rig.engine.handleShortcutAction(.restore)
        XCTAssertEqual(rig.first.state?.frame, original)
        XCTAssertNotEqual(second.state?.frame, secondOriginal)
        rig.focused = second
        rig.engine.handleShortcutAction(.restore)
        XCTAssertEqual(second.state?.frame, secondOriginal)
        rig.focused = rig.first
        rig.engine.handleShortcutAction(.maximize)
        let reused = SnapTestWindow(id: 1, pid: rig.first.id.pid, launch: Date(timeIntervalSince1970: 99), frame: rig.primary.visibleFrame)
        rig.focused = reused
        rig.engine.handleShortcutAction(.restore)
        XCTAssertTrue(reused.writes.isEmpty)
    }

    @MainActor
    func testDragPreviewAndDropUseSameNegativeOriginDisplayEvenWhenWindowCentreIsOnPrimary() {
        let rig = SnapTestRig()
        let original = rig.first.state!.frame
        rig.beginDrag()
        rig.first.state?.frame.origin.x = -80 // centre is still on primary
        let point = CGPoint(x: -1, y: 400)
        rig.engine.handleMouseDrag(point: point)
        XCTAssertEqual(rig.previews.last?.0, CGRect(x: -600, y: -60, width: 600, height: 800))
        XCTAssertEqual(rig.previews.last?.1, .rightHalf)
        rig.engine.handleMouseUp(point: point)
        XCTAssertTrue(rig.first.writes.isEmpty) // deferred until native drag ends
        rig.runJobs()
        XCTAssertEqual(rig.first.writes.last, rig.previews.last?.0)
        rig.engine.handleShortcutAction(.restore)
        XCTAssertEqual(rig.first.state?.frame, original)
    }

    @MainActor
    func testNonMovableNonResizableFullscreenMinimizedAndMinimumSizeDoNotSnap() {
        for configure in [
            { (s: inout SnapWindowState) in s.canMove = false },
            { (s: inout SnapWindowState) in s.canResize = false },
            { (s: inout SnapWindowState) in s.isFullScreen = true },
            { (s: inout SnapWindowState) in s.isMinimized = true },
            { (s: inout SnapWindowState) in s.minimumSize = .init(width: 1000, height: 900) }
        ] {
            let rig = SnapTestRig()
            configure(&rig.first.state!)
            rig.beginDrag()
            rig.moveToLeftEdge()
            rig.engine.handleMouseUp(point: .init(x: 1, y: 400))
            rig.runJobs()
            rig.engine.handleShortcutAction(.leftHalf)
            rig.engine.handleShortcutAction(.maximize)
            XCTAssertTrue(rig.previews.isEmpty)
            XCTAssertTrue(rig.first.writes.isEmpty)
        }
    }

    @MainActor
    func testResizeAndTinyWindowMovementNeverPreview() {
        let rig = SnapTestRig()
        rig.beginDrag()
        rig.first.state?.frame.origin.x += 5
        rig.engine.handleMouseDrag(point: .init(x: 1, y: 400))
        XCTAssertTrue(rig.previews.isEmpty)
        rig.first.state?.frame.origin.x += 30
        rig.first.state?.frame.size.width += 2
        rig.engine.handleMouseDrag(point: .init(x: 1, y: 400))
        XCTAssertNil(rig.engine.currentDragSnapTarget)
        rig.engine.handleMouseUp(point: .init(x: 1, y: 400))
        rig.runJobs()
        XCTAssertTrue(rig.first.writes.isEmpty)
    }

    @MainActor
    func testDelayedFocusAndOnePointRoundingAllowSameCapturedWindowOnly() {
        let rig = SnapTestRig()
        rig.focused = nil
        rig.beginDrag()
        rig.moveToLeftEdge()
        XCTAssertTrue(rig.previews.isEmpty)
        rig.first.state?.frame.size.width += 1
        rig.focused = SnapTestWindow(id: 2, pid: rig.first.id.pid)
        rig.engine.handleMouseDrag(point: .init(x: 1, y: 400))
        XCTAssertTrue(rig.previews.isEmpty)
        rig.focused = rig.first
        rig.engine.handleMouseDrag(point: .init(x: 1, y: 400))
        XCTAssertEqual(rig.engine.currentDragSnapTarget, .leftHalf)
        rig.engine.handleMouseUp(point: .init(x: 1, y: 400))
        rig.runJobs()
        XCTAssertEqual(rig.first.writes.count, 1)
    }

    @MainActor
    func testRestoreRefusesTinySliverAfterDisplayChangeAndCanRetry() {
        let rig = SnapTestRig()
        let original = CGRect(x: -399, y: 120, width: 400, height: 300)
        rig.first.state?.frame = original
        rig.engine.handleShortcutAction(.maximize)
        let snapped = rig.first.state!.frame
        rig.displays = [rig.primary]
        rig.engine.handleShortcutAction(.restore)
        XCTAssertEqual(rig.first.state?.frame, snapped)
        XCTAssertEqual(rig.first.writes.count, 1)
        rig.displays = [rig.primary, rig.secondary]
        rig.engine.handleShortcutAction(.restore)
        XCTAssertEqual(rig.first.state?.frame, original)
    }

    @MainActor
    func testLeavingEdgeOrMouseUpOutsidePreviewCancels() {
        let rig = SnapTestRig()
        rig.beginDrag()
        rig.moveToLeftEdge()
        rig.engine.handleMouseDrag(point: .init(x: 400, y: 400))
        XCTAssertNil(rig.engine.currentDragSnapTarget)
        rig.engine.handleMouseUp(point: .init(x: 1, y: 400))
        rig.runJobs()
        XCTAssertTrue(rig.first.writes.isEmpty)
        rig.beginDrag()
        rig.moveToLeftEdge()
        rig.engine.handleMouseUp(point: .init(x: 600, y: 400))
        rig.runJobs()
        XCTAssertTrue(rig.first.writes.isEmpty)
    }

    @MainActor
    func testDeferredDropCancelledByDisableNewDragEscapeOrApplicationChange() {
        for reason in 0..<4 {
            let rig = SnapTestRig()
            rig.beginDrag()
            rig.moveToLeftEdge()
            rig.engine.handleMouseUp(point: .init(x: 1, y: 400))
            XCTAssertEqual(rig.jobs.count, 1)
            switch reason {
            case 0: rig.dragEnabled = false
            case 1: rig.engine.handleMouseDown(point: .zero)
            case 2: rig.engine.cancelPendingDrag()
            default: rig.engine.applicationDidChange(to: 999)
            }
            rig.runJobs()
            XCTAssertTrue(rig.first.writes.isEmpty)
        }
    }

    @MainActor
    func testDeferredDropRevalidatesWindowAndScreenGeometry() {
        for reason in 0..<3 {
            let rig = SnapTestRig()
            rig.beginDrag()
            rig.moveToLeftEdge()
            rig.engine.handleMouseUp(point: .init(x: 1, y: 400))
            switch reason {
            case 0:
                rig.focused = SnapTestWindow(id: 2, pid: rig.first.id.pid, frame: rig.first.state!.frame)
            case 1:
                rig.displays = [.init(id: rig.primary.id, frame: rig.primary.frame, visibleFrame: .init(x: 0, y: 60, width: 1200, height: 780))]
            default: rig.first.state?.canResize = false
            }
            rig.runJobs()
            XCTAssertTrue(rig.first.writes.isEmpty)
        }
    }

    @MainActor
    func testFailedOrConstrainedWriteCannotCreateRestoreHistory() {
        for mode in 0..<2 {
            let rig = SnapTestRig()
            rig.first.writeOverride = { rect in
                if mode == 1 { rig.first.state?.frame = rect.insetBy(dx: 20, dy: 20) }
                return mode == 1 // even claimed success must match the requested frame
            }
            rig.engine.handleShortcutAction(.maximize)
            rig.first.writeOverride = nil
            rig.engine.handleShortcutAction(.restore)
            XCTAssertEqual(rig.first.writes.count, 1)
        }
    }

    @MainActor
    func testFailedRestoreCanRetryAndExternalMoveBecomesNewRestoreFrame() {
        let rig = SnapTestRig()
        let original = rig.first.state!.frame
        rig.engine.handleShortcutAction(.maximize)
        rig.first.writeOverride = { _ in false }
        rig.engine.handleShortcutAction(.restore)
        rig.first.writeOverride = nil
        rig.engine.handleShortcutAction(.restore)
        XCTAssertEqual(rig.first.state?.frame, original)
        rig.engine.handleShortcutAction(.leftHalf)
        let external = CGRect(x: 200, y: 120, width: 400, height: 300)
        rig.first.state?.frame = external
        rig.engine.handleShortcutAction(.restore)
        XCTAssertEqual(rig.first.state?.frame, external)
        rig.engine.handleShortcutAction(.maximize)
        rig.engine.handleShortcutAction(.restore)
        XCTAssertEqual(rig.first.state?.frame, external)
    }

    @MainActor
    func testDragDisableDoesNotDisableKeyboardAndNativeTilingReadDoesNotWrite() throws {
        let rig = SnapTestRig()
        rig.dragEnabled = false
        rig.beginDrag()
        rig.moveToLeftEdge()
        XCTAssertTrue(rig.previews.isEmpty)
        rig.engine.handleShortcutAction(.leftHalf)
        XCTAssertEqual(rig.first.writes.count, 1)
        let suite = "winMac.p1.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let keys = ["EnableTilingByEdgeDrag", "EnableTilingOptionAccelerator", "EnableTopTilingByEdgeDrag"]
        XCTAssertTrue(NativeTilingConflict.enabled(in: defaults))
        XCTAssertTrue((defaults.persistentDomain(forName: suite) ?? [:]).isEmpty)
        for key in keys { defaults.set(false, forKey: key) }
        XCTAssertFalse(NativeTilingConflict.enabled(in: defaults))
        defaults.set(true, forKey: keys[1])
        let before = defaults.persistentDomain(forName: suite)! as NSDictionary
        XCTAssertTrue(NativeTilingConflict.enabled(in: defaults))
        XCTAssertEqual(defaults.persistentDomain(forName: suite)! as NSDictionary, before)
    }

    func testShortcutDisableReleasesAllAndReenableRegisters() {
        var registered: [Int] = []
        var released: [Int] = []
        let control = HotKeyRegistrationController<Int, Int>(definitions: [1, 2], register: { id in
            registered.append(id)
            return .success(id)
        }, unregister: { id in released.append(id); return true })
        XCTAssertNil(control.setEnabled(false))
        XCTAssertTrue(registered.isEmpty)
        XCTAssertNil(control.setEnabled(true))
        XCTAssertEqual(registered, [1, 2])
        XCTAssertNil(control.setEnabled(false))
        XCTAssertEqual(released, [1, 2])
        XCTAssertNil(control.setEnabled(true))
        XCTAssertEqual(registered, [1, 2, 1, 2])
    }

    func testRegistrationFailureReleasesPartialRegistration() {
        var released: [Int] = []
        let control = HotKeyRegistrationController<Int, Int>(definitions: [1, 2], register: { id in
            id == 2 ? .failure(.registration(-9878)) : .success(id)
        }, unregister: { id in released.append(id); return true })
        XCTAssertEqual(control.setEnabled(true), .registration(-9878))
        XCTAssertEqual(released, [1])
    }

    func testReleaseFailureIsReportedAndCanBeRetried() {
        var canRelease = false
        let control = HotKeyRegistrationController<Int, Int>(definitions: [1], register: { .success($0) }, unregister: { _ in canRelease })
        XCTAssertNil(control.setEnabled(true))
        XCTAssertEqual(control.setEnabled(false), .release)
        canRelease = true
        XCTAssertNil(control.setEnabled(false))
        XCTAssertNil(control.setEnabled(true))
    }

    func testPermissionTransitionsReleaseAndRestoreOnlyOnce() {
        var registered = 0
        var released = 0
        let control = HotKeyRegistrationController<Int, Int>(definitions: [1], register: { id in
            registered += 1
            return .success(id)
        }, unregister: { _ in released += 1; return true })
        XCTAssertNil(control.sync(preferenceEnabled: true, accessibilityTrusted: false))
        XCTAssertEqual(registered, 0)
        XCTAssertNil(control.sync(preferenceEnabled: true, accessibilityTrusted: true))
        XCTAssertNil(control.sync(preferenceEnabled: true, accessibilityTrusted: true))
        XCTAssertEqual(registered, 1)
        XCTAssertNil(control.sync(preferenceEnabled: true, accessibilityTrusted: false))
        XCTAssertEqual(released, 1)
        XCTAssertNil(control.sync(preferenceEnabled: true, accessibilityTrusted: true))
        XCTAssertEqual(registered, 2)
    }
}


@MainActor
final class SnapTestWindow {
    let id: SnapWindowIdentity
    var state: SnapWindowState?
    var writes = [CGRect]()
    var writeOverride: ((CGRect) -> Bool)?
    var windowNumber: CGWindowID?

    init(id: Int = 1, pid: pid_t = 123, launch: Date = Date(timeIntervalSince1970: 1),
         frame: CGRect = .init(x: 100, y: 120, width: 400, height: 300)) {
        self.id = .init(pid: pid, launchDate: launch, token: AnyHashable(id))
        self.windowNumber = CGWindowID(id)
        self.state = .init(frame: frame)
    }

    var handle: SnapWindowHandle {
        .init(id: id, read: { [unowned self] in self.state }, write: { [unowned self] target in
            self.writes.append(target)
            if let override = self.writeOverride { return override(target) }
            self.state?.frame = target
            return self.state != nil
        }, windowNumber: windowNumber)
    }
}

@MainActor
final class SnapTestRig {
    let first = SnapTestWindow()
    let primary = SnapScreen(id: 1, frame: .init(x: 0, y: 0, width: 1200, height: 860),
                            visibleFrame: .init(x: 0, y: 40, width: 1200, height: 800))
    let secondary = SnapScreen(id: 2, frame: .init(x: -1200, y: -100, width: 1200, height: 860),
                              visibleFrame: .init(x: -1200, y: -60, width: 1200, height: 800))
    var displays: [SnapScreen] = []
    var focused: SnapTestWindow?
    var clicked: SnapTestWindow?
    var dragEnabled = true
    var shortcutsEnabled = true
    var previewEnabled = true
    var gap: CGFloat = 0
    var previews = [(CGRect, SnapAction)]()
    var hidden = 0
    var jobs = [@MainActor @Sendable () -> Void]()

    init() {
        displays = [primary, secondary]
        focused = first
        clicked = first
    }

    lazy var engine = SnapEngine(
        dragEnabled: { [unowned self] in dragEnabled },
        shortcutsEnabled: { [unowned self] in shortcutsEnabled },
        windowAt: { [unowned self] _ in clicked?.handle },
        focusedWindow: { [unowned self] in focused?.handle },
        screens: { [unowned self] in displays },
        gaps: { [unowned self] in gap },
        previewEnabled: { [unowned self] in previewEnabled },
        showPreview: { [unowned self] in previews.append(($0, $1)) },
        hidePreview: { [unowned self] in hidden += 1 },
        schedule: { [unowned self] in jobs.append($0) }
    )

    func beginDrag() { engine.handleMouseDown(point: .init(x: 140, y: 200)) }
    func moveToLeftEdge() {
        first.state?.frame.origin.x += 25
        engine.handleMouseDrag(point: .init(x: 1, y: 400))
    }
    func runJobs() {
        let work = jobs
        jobs.removeAll()
        work.forEach { $0() }
    }
}
