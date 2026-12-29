import Cocoa
import CoreGraphics
import ApplicationServices

struct SnapWindowIdentity: Hashable {
    let pid: pid_t
    let launchDate: Date?
    let token: AnyHashable
}

struct SnapWindowState {
    var frame: CGRect
    var canMove = true
    var canResize = true
    var isFullScreen = false
    var isMinimized = false
    var minimumSize: CGSize? = nil

    var canSnap: Bool {
        WindowCalculation.valid(frame) && canMove && canResize && !isFullScreen && !isMinimized
    }
    func permits(_ rect: CGRect) -> Bool {
        canSnap && WindowCalculation.valid(rect) &&
        (minimumSize.map { rect.width >= $0.width && rect.height >= $0.height } ?? true)
    }
}

/// Injectable boundary: tests use their own window identities, geometry and
/// write sinks. No real AX window is mutated in a test.
struct SnapWindowHandle {
    let id: SnapWindowIdentity
    let read: () -> SnapWindowState?
    let write: (CGRect) -> Bool
    var windowNumber: CGWindowID? = nil
    var writeDuringDrag: ((CGRect) -> Bool)? = nil
}

/// Immutable physical-click candidate. A later retry may resolve only this
/// PID/launch/window number, never the window that happens to be focused.
struct SnapDragSeed {
    let pid: pid_t
    let launch: Date
    let number: CGWindowID
    let frame: CGRect // AppKit global coordinates at mouse-down
    var requiresCorrelatedMotion = false
    func permitsRetry(from down: CGPoint) -> Bool {
        WindowCalculation.valid(frame) && frame.contains(down) && down.y >= frame.maxY - 40
    }
}

@MainActor
public final class SnapEngine: @unchecked Sendable {
    public static let shared = SnapEngine(beginCapture: { point, number in
        var seed: SnapDragSeed?
        let handle = SnapWindowAccess.window(at: point, eventNumber: number, onSeed: { seed = $0 })
        return (handle, seed)
    }, retryCapture: { point, seed in
        SnapWindowAccess.pinnedWindow(seed) ?? SnapWindowAccess.window(at: point, matching: seed)
    })

    private struct Drag {
        let window: SnapWindowHandle
        var original: CGRect
        let downPoint: CGPoint
        let initialFrame: CGRect
        let topology: [SnapScreen]
        var hasProducedPlan = false
        var attemptedUnsnap = false
        var requiresCorrelatedMotion = false
        var hasCorrelatedMotion = false
    }

    private struct PendingDrop {
        let drag: Drag
        let plan: SnapPlan
        let point: CGPoint
        let releaseFrame: CGRect
    }

    private struct PendingUnsnap {
        let drag: Drag
        let point: CGPoint
        let releaseFrame: CGRect
    }

    private struct History {
        let original: CGRect
        let lastApplied: CGRect
        let windowNumber: CGWindowID?
    }

    private struct PendingCapture {
        let seed: SnapDragSeed
        let down: CGPoint
        let topology: [SnapScreen]
        let started: TimeInterval
        var last: TimeInterval?
        var attempts = 0
    }
    private var pendingCapture: PendingCapture?
    private let beginCapture: ((CGPoint, CGWindowID?) -> (SnapWindowHandle?, SnapDragSeed?))?
    private let retryCapture: (CGPoint, SnapDragSeed) -> SnapWindowHandle?
    private let clock: () -> TimeInterval
    private var drag: Drag?
    private var pendingDrop: PendingDrop?
    private var pendingUnsnap: PendingUnsnap?
    private var dragGeneration: UInt64 = 0
    private var currentPlan: SnapPlan?
    var currentDragSnapTarget: SnapAction? { currentPlan?.action }
    private var history = [SnapWindowIdentity: History]()

    private let dragEnabled: () -> Bool
    private let shortcutsEnabled: () -> Bool
    private let windowAt: (CGPoint) -> SnapWindowHandle?
    private let focusedWindow: () -> SnapWindowHandle?
    private let screens: () -> [SnapScreen]
    private let primaryDisplayID: () -> CGDirectDisplayID
    private let gaps: () -> CGFloat
    private let previewEnabled: () -> Bool
    private let showPreview: (CGRect, SnapAction) -> Void
    private let hidePreview: () -> Void
    private let schedule: (@escaping @MainActor @Sendable () -> Void) -> Void

    init(dragEnabled: @escaping () -> Bool = {
            FeatureRuntime.shared.isActive && AXIsProcessTrusted() && FeatureDefaults.windowSnapEnabled(.standard) &&
            (UserDefaults.standard.object(forKey: "dragToSnapEnabled") as? Bool ?? true)
         },
         shortcutsEnabled: @escaping () -> Bool = {
            FeatureRuntime.shared.isActive && AXIsProcessTrusted() && FeatureDefaults.windowSnapEnabled(.standard) &&
            (UserDefaults.standard.object(forKey: "snapShortcutsEnabled") as? Bool ?? true)
         },
         windowAt: @escaping (CGPoint) -> SnapWindowHandle? = { SnapWindowAccess.window(at: $0) },
         beginCapture: ((CGPoint, CGWindowID?) -> (SnapWindowHandle?, SnapDragSeed?))? = nil,
         retryCapture: @escaping (CGPoint, SnapDragSeed) -> SnapWindowHandle? = { _, _ in nil },
         clock: @escaping () -> TimeInterval = { ProcessInfo.processInfo.systemUptime },
         focusedWindow: @escaping () -> SnapWindowHandle? = { SnapWindowAccess.focusedWindow() },
         screens: @escaping () -> [SnapScreen] = { SnapWindowAccess.screens() },
         primaryDisplayID: @escaping () -> CGDirectDisplayID = { CGMainDisplayID() },
         gaps: @escaping () -> CGFloat = { CGFloat(UserDefaults.standard.double(forKey: "snapWindowGaps")) },
         previewEnabled: @escaping () -> Bool = { UserDefaults.standard.object(forKey: "aeroSnapEnabled") as? Bool ?? true },
         showPreview: @escaping (CGRect, SnapAction) -> Void = { SnapOverlayController.shared.showPreview(for: $0, action: $1) },
         hidePreview: @escaping () -> Void = { SnapOverlayController.shared.hidePreview() },
         schedule: @escaping (@escaping @MainActor @Sendable () -> Void) -> Void = {
            job in DispatchQueue.main.asyncAfter(deadline: .now() + 0.02) { job() }
         }) {
        self.dragEnabled = dragEnabled
        self.shortcutsEnabled = shortcutsEnabled
        self.beginCapture = beginCapture
        self.retryCapture = retryCapture
        self.clock = clock
        self.windowAt = windowAt
        self.focusedWindow = focusedWindow
        self.screens = screens
        self.primaryDisplayID = primaryDisplayID
        self.gaps = gaps
        self.previewEnabled = previewEnabled
        self.showPreview = showPreview
        self.hidePreview = hidePreview
        self.schedule = schedule
    }

    static func isExcluded(bundleID: String, name: String) -> Bool {
        let lowerID = bundleID.lowercased()
        let lowerName = name.lowercased()
        return ["riot", "league", "steam", "epicgames", "battle.net", "ea.app"].contains { lowerID.contains($0) } ||
            ["league", "riot", "steam"].contains { lowerName.contains($0) }
    }

    public func handleMouseDown(point: CGPoint, eventNumber: CGWindowID? = nil) {
        handleMouseDown(point: point, eventNumber: eventNumber, pinnedSeed: nil, requiresPinnedSeed: false)
    }

    func handleMouseDown(point: CGPoint, eventNumber: CGWindowID? = nil,
                         pinnedSeed: SnapDragSeed?, requiresPinnedSeed: Bool) {
        cancelPendingDrag()
        guard dragEnabled() else { SnapRouteDiagnostics.mark(.featureDisabled); return }
        let topology = screens()
        guard !topology.isEmpty else { return }
        let start = clock()
        let expectedGeneration = dragGeneration
        let handle: SnapWindowHandle?
        let seed: SnapDragSeed?
        if requiresPinnedSeed {
            guard let pinnedSeed, !pinnedSeed.requiresCorrelatedMotion || pinnedSeed.permitsRetry(from:point)
            else { SnapRouteDiagnostics.mark(.seedRejected); return }
            seed = pinnedSeed
            handle = retryCapture(point, pinnedSeed)
        } else {
            (handle, seed) = beginCapture?(point, eventNumber) ?? (windowAt(point), nil)
        }
        let state = handle?.read()
        // Remote AX messaging can re-enter the main queue. Never recreate
        // a gesture canceled by a newer down, pause, activation or topology.
        guard expectedGeneration == dragGeneration, dragEnabled(), sameTopology(topology) else {
            SnapRouteDiagnostics.mark(.contextChanged); return
        }
        if let window = handle, let state {
            guard state.canSnap else { SnapRouteDiagnostics.mark(.unsuitableState); return }
            let original: CGRect
            if let seed {
                guard window.id.pid == seed.pid, window.id.launchDate == seed.launch,
                      window.windowNumber == seed.number,
                      WindowCalculation.sameSize(state.frame.size, seed.frame.size) else {
                    SnapRouteDiagnostics.mark(.seedIdentityMismatch); return
                }
                original = seed.frame
            } else { original = state.frame }
            drag = .init(window:window,original:original,downPoint:point,initialFrame:original,topology:topology,
                         requiresCorrelatedMotion:seed?.requiresCorrelatedMotion ?? false)
            SnapRouteDiagnostics.mark(.captureResolved)
        } else if let seed, seed.permitsRetry(from: point) {
            SnapRouteDiagnostics.mark(.seedRetry)
            pendingCapture = .init(seed: seed, down: point, topology: topology, started: start)
        } else { SnapRouteDiagnostics.mark(.stateUnavailable) }
    }

    // Rectangle's bounded retry on dragging, but anchored to the mouse-down
    // identity. No polling, arbitrary focus fallback, or extra event tap.
    private func resolvePending(at point: CGPoint) {
        guard var pending = pendingCapture else { return }
        let now = clock()
        guard now - pending.started <= 1, pending.attempts < 4,
              dragEnabled(), sameTopology(pending.topology) else { pendingCapture = nil; return }
        guard hypot(point.x-pending.down.x,point.y-pending.down.y) >= 15,
              pending.last.map({ now - $0 >= 0.1 }) ?? true else { return }
        pending.attempts += 1; pending.last = now; pendingCapture = pending
        let seed = pending.seed
        let expectedGeneration = dragGeneration
        guard let w = retryCapture(point, seed), w.id.pid == seed.pid, w.id.launchDate == seed.launch,
              w.windowNumber == seed.number, let state = w.read(), state.canSnap,
              WindowCalculation.sameSize(state.frame.size, seed.frame.size),
              sameWindow(w, strict: true),
              expectedGeneration == dragGeneration, dragEnabled(), sameTopology(pending.topology) else {
            SnapRouteDiagnostics.mark(.retryMiss); return
        }
        // Never reinterpret a stationary content drag or unrelated window
        // movement as a titlebar drag. Match at least one moved pointer axis
        // to the window's native translation (the other axis may be clipped).
        let px = point.x-pending.down.x, py = point.y-pending.down.y
        let wx = state.frame.minX-seed.frame.minX, wy = state.frame.minY-seed.frame.minY
        let standardMotion = (abs(px) >= 15 && abs(px-wx) <= 4) || (abs(py) >= 15 && abs(py-wy) <= 4)
        let topClamp = !standardMotion && seed.requiresCorrelatedMotion &&
            WindowCalculation.provesTopClampMotion(initial:seed.frame,down:pending.down,current:state.frame,
                                                   pointer:point,screens:pending.topology)
        guard standardMotion || topClamp else {
            SnapRouteDiagnostics.mark(.retryMotionMismatch); return
        }
        if topClamp { SnapRouteDiagnostics.mark(.topClampMotion) }
        SnapRouteDiagnostics.mark(.retryResolved)
        pendingCapture = nil
        drag = .init(window:w,original:seed.frame,downPoint:pending.down,initialFrame:seed.frame,
                     topology:pending.topology,requiresCorrelatedMotion:seed.requiresCorrelatedMotion,
                     hasCorrelatedMotion:true)
    }

    /// Adapted from Rectangle SnappingManager.handle and unsnapRestore,
    /// d4b2a8780116243c2f6874b4a858268904efb1e2 (MIT).
    /// Initial AX identity stays owned by mouseDown, not a later focus hit.
    public func handleMouseDrag(point: CGPoint) {
        resolvePending(at: point)
        guard var drag else { SnapRouteDiagnostics.mark(.noCapturedWindow); return }
        markEdge(point,topology:drag.topology)
        guard dragEnabled(), sameTopology(drag.topology),
              let state = drag.window.read(), state.canSnap,
              WindowCalculation.sameSize(state.frame.size, drag.original.size) else {
            SnapRouteDiagnostics.mark(.dragReadFailure)
            cancelPendingDrag()
            return
        }
        // Focus may lag on a background click. Do not acquire another
        // window; wait until the exact captured AX window becomes focused.
        guard sameWindow(drag.window,strict:drag.requiresCorrelatedMotion && !drag.hasCorrelatedMotion) else {
            SnapRouteDiagnostics.mark(.focusMismatch)
            updateDragPlan(nil)
            return
        }
        guard hasMoved(drag, state: state, point: point) else {
            SnapRouteDiagnostics.mark(.movementNotEstablished)
            updateDragPlan(nil)
            return
        }
        if drag.requiresCorrelatedMotion { drag.hasCorrelatedMotion = true }
        guard let live = restoreDraggedWindowIfNeeded(&drag, state: state, point: point) else {
            cancelPendingDrag()
            return
        }
        let plan = WindowCalculation.dragPlan(at: point, screens: screens(), gaps: gaps())
            .flatMap { candidate in live.permits(candidate.rect) ? candidate : nil }
        if plan != nil { drag.hasProducedPlan = true; SnapRouteDiagnostics.mark(.previewPlan) }
        else { SnapRouteDiagnostics.mark(.edgeAbsent) }
        self.drag = drag
        updateDragPlan(plan)
    }

    private func sameTopology(_ captured: [SnapScreen]) -> Bool {
        let current = screens()
        return captured.first?.id == current.first?.id && captured.count == current.count && captured.allSatisfy { current.contains($0) }
    }

    private func sameWindow(_ captured: SnapWindowHandle, strict: Bool = false) -> Bool {
        guard let focused = focusedWindow(), focused.id == captured.id else { return false }
        if strict {
            guard captured.id.launchDate != nil, let number = captured.windowNumber else { return false }
            return focused.windowNumber == number
        }
        // AX identity is stable even if WindowServer momentarily cannot
        // report geometry during native moves. Conflicting known numbers
        // always reject; strict new fallback/unsnap requires both.
        if let a = captured.windowNumber, let b = focused.windowNumber { return a == b }
        return true
    }

    private func hasMoved(_ drag: Drag, state: SnapWindowState, point: CGPoint) -> Bool {
        guard point.x.isFinite, point.y.isFinite,
              hypot(point.x - drag.downPoint.x, point.y - drag.downPoint.y) >= 15 else { return false }
        let wx=state.frame.minX-drag.initialFrame.minX, wy=state.frame.minY-drag.initialFrame.minY
        let movedEnough=hypot(wx,wy)>=15
        if movedEnough && (!drag.requiresCorrelatedMotion || drag.hasCorrelatedMotion) {return true}
        // A verified compositor is not itself click-through proof. Require
        // native frame and pointer translation to agree on at least one
        // meaningful axis (bounded tolerance for asynchronous AX sampling).
        // Once observed, retain proof during edge clipping.
        func coupled(_ pointer:CGFloat,_ window:CGFloat)->Bool {
            abs(pointer)>=15 && abs(window)>=15 && pointer*window>0 &&
            abs(pointer-window)<=min(32,max(12,abs(pointer)*0.15))
        }
        if movedEnough && (coupled(point.x-drag.downPoint.x,wx) || coupled(point.y-drag.downPoint.y,wy)) {
            return true
        }
        // Only the real same-display top-cap exception may bypass the
        // general displacement/correlation threshold.
        if drag.requiresCorrelatedMotion &&
            WindowCalculation.provesTopClampMotion(initial:drag.initialFrame,down:drag.downPoint,current:state.frame,
                                                   pointer:point,screens:drag.topology) {
            SnapRouteDiagnostics.mark(.topClampMotion)
            return true
        }
        return false
    }

    // Rectangle restores the remembered size at the currently dragged
    // position, not the old absolute location. Only our own proven history
    // can trigger this; native/other-app tiling is not treated as ours.
    private func restoreDraggedWindowIfNeeded(_ drag: inout Drag,
                                              state: SnapWindowState, point: CGPoint) -> SnapWindowState? {
        guard !drag.attemptedUnsnap else { return state }
        guard let saved = history[drag.window.id],
              let number = drag.window.windowNumber, saved.windowNumber == number,
              WindowCalculation.matches(drag.original, saved.lastApplied),
              sameWindow(drag.window, strict: true),
              let target = WindowCalculation.unsnapFrame(current: state.frame,
                                                          original: saved.original, cursor: point),
              state.permits(target), WindowCalculation.canRestore(target, on: screens()) else { return state }
        drag.attemptedUnsnap = true
        let write = drag.window.writeDuringDrag ?? drag.window.write
        guard write(target), let after = drag.window.read(),
              WindowCalculation.matches(after.frame, target) else { return nil }
        history.removeValue(forKey: drag.window.id)
        // The new pre-snap frame has its restored size. Subsequent snap may
        // record it; the original genuine movement proof stays in this drag.
        drag.original = after.frame
        return after
    }

    /// Fixed diagnostic vocabulary only; never emit pointer or frame
    /// values, titles, app identifiers or individual event data.
    private func markEdge(_ point:CGPoint,topology:[SnapScreen]) {
        guard SnapRouteDiagnostics.isActive else { return }
        let plan=WindowCalculation.dragPlan(at:point,screens:topology,gaps:0)
        if plan?.action == .maximize { SnapRouteDiagnostics.mark(.topPhysical); return }
        if plan?.action == .topLeftQuarter || plan?.action == .topRightQuarter {
            SnapRouteDiagnostics.mark(.topCorner); return
        }
        let inclusive=topology.filter { screen in
            point.x>=screen.frame.minX && point.x<=screen.frame.maxX &&
            point.y>=screen.frame.minY && point.y<=screen.frame.maxY
        }
        if inclusive.isEmpty {SnapRouteDiagnostics.mark(.outsideDisplay)}
        else if inclusive.contains(where:{ point.y >= $0.visibleFrame.maxY-5 }) {
            SnapRouteDiagnostics.mark(.topVisibleBand)
        }
    }

    private func updateDragPlan(_ plan: SnapPlan?) {
        let changed = currentPlan != plan
        currentPlan = plan
        if let plan, previewEnabled() {
            if changed { showPreview(plan.rect, plan.action) }
        } else if changed {
            hidePreview()
        }
    }

    public func handleMouseUp(point: CGPoint) {
        resolvePending(at: point)
        let candidate: PendingDrop? = {
            guard let drag else {SnapRouteDiagnostics.mark(.releaseNoCapture); return nil}
            markEdge(point,topology:drag.topology)
            guard dragEnabled(),sameTopology(drag.topology) else {
                SnapRouteDiagnostics.mark(.releaseContextChanged);return nil
            }
            guard let state=drag.window.read(),state.canSnap else {
                SnapRouteDiagnostics.mark(.releaseReadFailure);return nil
            }
            guard WindowCalculation.sameSize(state.frame.size,drag.original.size) else {
                SnapRouteDiagnostics.mark(.releaseSizeMismatch);return nil
            }
            guard hasMoved(drag,state:state,point:point) else {
                SnapRouteDiagnostics.mark(.releaseMovementMissing);return nil
            }
            guard let final=WindowCalculation.dragPlan(at:point,screens:screens(),gaps:gaps()) else {
                SnapRouteDiagnostics.mark(.releasePlanMissing);return nil
            }
            guard state.permits(final.rect) else {SnapRouteDiagnostics.mark(.releaseTargetRejected);return nil}
            if let plan=currentPlan {
                guard plan==final else {SnapRouteDiagnostics.mark(.releasePlanMismatch);return nil}
                guard sameWindow(drag.window,strict:drag.requiresCorrelatedMotion) else {
                    SnapRouteDiagnostics.mark(.releaseFocusMismatch);return nil
                }
            } else {
                // Rectangle rapid-drop fallback, but do not resurrect a
                // cleared preview or act on a new focus.
                guard !drag.hasProducedPlan else {SnapRouteDiagnostics.mark(.releasePreviewCleared);return nil}
                guard sameWindow(drag.window,strict:true) else {
                    SnapRouteDiagnostics.mark(.releaseFocusMismatch);return nil
                }
            }
            return PendingDrop(drag: drag, plan: final, point: point, releaseFrame: state.frame)
        }()
        // A very quick drag-away with no interim moving callback can still
        // restore size, after native mouse-up, but only for our own history.
        let away: PendingUnsnap? = {
            guard candidate == nil, let drag, !drag.attemptedUnsnap, !drag.hasProducedPlan,
                  dragEnabled(), sameTopology(drag.topology), sameWindow(drag.window, strict: true),
                  WindowCalculation.dragPlan(at: point, screens: screens(), gaps: gaps()) == nil,
                  let state = drag.window.read(), state.canSnap,
                  WindowCalculation.sameSize(state.frame.size, drag.original.size),
                  hasMoved(drag, state: state, point: point),
                  let saved = history[drag.window.id], let number = drag.window.windowNumber,
                  saved.windowNumber == number, WindowCalculation.matches(drag.original, saved.lastApplied),
                  WindowCalculation.unsnapFrame(current: state.frame, original: saved.original, cursor: point) != nil
            else { return nil }
            return .init(drag: drag, point: point, releaseFrame: state.frame)
        }()
        cancelPendingDrag()
        let generation = dragGeneration
        if let candidate, dropIsValid(candidate) {
            SnapRouteDiagnostics.mark(.dropScheduled)
            pendingDrop = candidate
            schedule { [weak self] in self?.finishDrop(generation: generation) }
        } else if let away {
            pendingUnsnap = away
            schedule { [weak self] in self?.finishUnsnap(generation: generation) }
        } else { SnapRouteDiagnostics.mark(.dropRejected) }
    }

    private func dropIsValid(_ drop: PendingDrop) -> Bool {
        guard dragEnabled(),sameTopology(drop.drag.topology) else {
            SnapRouteDiagnostics.mark(.releaseContextChanged);return false
        }
        guard sameWindow(drop.drag.window,strict:!drop.drag.hasProducedPlan || drop.drag.requiresCorrelatedMotion) else {
            SnapRouteDiagnostics.mark(.postReleaseFocusMismatch);return false
        }
        guard let state=drop.drag.window.read(),state.permits(drop.plan.rect) else {
            SnapRouteDiagnostics.mark(.postReleaseReadFailure);return false
        }
        guard WindowCalculation.matches(state.frame,drop.releaseFrame) else {
            SnapRouteDiagnostics.mark(.postReleaseFrameChanged);return false
        }
        guard WindowCalculation.sameSize(state.frame.size,drop.drag.original.size),
              hasMoved(drop.drag,state:state,point:drop.point),
              WindowCalculation.dragPlan(at:drop.point,screens:screens(),gaps:gaps())==drop.plan else {
            SnapRouteDiagnostics.mark(.postReleasePlanChanged);return false
        }
        return true
    }

    private func finishDrop(generation: UInt64) {
        guard dragGeneration == generation, let drop = pendingDrop else { return }
        pendingDrop = nil
        guard dropIsValid(drop) else { SnapRouteDiagnostics.mark(.delayedDropRejected); return }
        apply(window: drop.drag.window, target: drop.plan.rect, original: drop.drag.original)
    }

    private func finishUnsnap(generation: UInt64) {
        guard dragGeneration == generation, let pending = pendingUnsnap else { return }
        pendingUnsnap = nil
        var drag = pending.drag
        guard dragEnabled(), sameTopology(drag.topology), sameWindow(drag.window, strict: true),
              let state = drag.window.read(), state.canSnap, WindowCalculation.matches(state.frame, pending.releaseFrame),
              hasMoved(drag, state: state, point: pending.point),
              WindowCalculation.dragPlan(at: pending.point, screens: screens(), gaps: gaps()) == nil else { return }
        _ = restoreDraggedWindowIfNeeded(&drag, state: state, point: pending.point)
    }

    func applicationDidChange(to pid: pid_t?) {
        if let capture = pendingCapture, capture.seed.pid != pid { cancelPendingDrag(); return }
        if let active = drag?.window.id ?? pendingDrop?.drag.window.id ?? pendingUnsnap?.drag.window.id, active.pid != pid {
            cancelPendingDrag()
        }
    }

    func cancelPendingDrag() {
        dragGeneration &+= 1
        pendingCapture = nil
        drag = nil
        pendingDrop = nil
        pendingUnsnap = nil
        currentPlan = nil
        hidePreview()
    }

    public func handleShortcutAction(_ action: SnapAction) {
        guard shortcutsEnabled(), [.leftHalf, .rightHalf, .maximize, .restore].contains(action),
              let window = focusedWindow(), let state = window.read(), state.canSnap else { return }
        cancelPendingDrag()
        if action == .restore {
            restore(window: window, current: state)
            return
        }
        let topology=screens()
        let destination:SnapScreen?
        if let containing=WindowCalculation.screenContaining(state.frame,screens:topology) {
            destination=containing
        } else {
            // Explicit non-restore shortcut can recover a verified window
            // left entirely beyond a disconnected monitor. No drag/restore
            // fallback, and no guessed window identity.
            guard sameWindow(window,strict:true) else { return }
            let primary=topology.filter { $0.id == primaryDisplayID() }
            destination=primary.count == 1 ? primary.first : (topology.count == 1 ? topology.first:nil)
        }
        guard let screen=destination,
              let rect=WindowCalculation.calculateRect(for:action,visibleFrame:screen.visibleFrame,gaps:gaps()),
              sameTopology(topology) else { return }
        apply(window:window,target:rect,original:state.frame)
    }

    private func apply(window: SnapWindowHandle, target: CGRect, original: CGRect) {
        guard sameWindow(window), let before = window.read(), before.permits(target) else {
            SnapRouteDiagnostics.mark(.writeUnauthorized); return
        }
        let previous = history[window.id]
        // A transient missing native ID for the exact previously snapped
        // frame does not authorize a new mutation or discard its history.
        if let previous, previous.windowNumber != nil, window.windowNumber == nil,
           WindowCalculation.matches(original,previous.lastApplied) { return }
        let restoreFrame = previous.flatMap {
            ($0.windowNumber == window.windowNumber && WindowCalculation.matches(original, $0.lastApplied)) ? $0.original : nil
        } ?? original
        // Idempotent repeated shortcuts must not overwrite the true original.
        if WindowCalculation.matches(before.frame, target) { SnapRouteDiagnostics.mark(.writeAlreadyTarget); return }
        guard window.write(target), let after = window.read(), WindowCalculation.matches(after.frame, target) else {
            SnapRouteDiagnostics.mark(.writeFailed); return
        }
        SnapRouteDiagnostics.mark(.writeVerified)
        if history.count >= 64, history[window.id] == nil, let old = history.keys.first {
            history.removeValue(forKey: old)
        }
        history[window.id] = .init(original: restoreFrame, lastApplied: after.frame, windowNumber: window.windowNumber)
    }

    private func restore(window: SnapWindowHandle, current: SnapWindowState) {
        guard sameWindow(window), let saved = history[window.id] else { return }
        guard WindowCalculation.matches(current.frame,saved.lastApplied) else {
            history.removeValue(forKey:window.id);return
        }
        if saved.windowNumber != nil && window.windowNumber == nil {
            // A transient unavailable native ID cannot prove identity, but
            // does not disprove the saved history. Retry only after it returns.
            return
        }
        guard saved.windowNumber == window.windowNumber else {
            history.removeValue(forKey:window.id);return
        }
        guard current.permits(saved.original),
              WindowCalculation.canRestore(saved.original, on: screens()),
              window.write(saved.original), let after = window.read(),
              WindowCalculation.matches(after.frame, saved.original) else { return }
        history.removeValue(forKey: window.id)
    }
}
