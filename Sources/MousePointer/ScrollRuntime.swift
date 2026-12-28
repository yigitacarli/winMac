import CoreGraphics
import Foundation

/// One timer and delivery owner. The actual event HID sender must match the
/// latest independently verified external mouse inventory.
final class ScrollRuntime: @unchecked Sendable {
    struct Environment {
        let selection: MouseDeviceSelection
        let targetApplication: String?
        let configuration: ScrollCoordinator.Configuration
        var cursorLocation: CGPoint? = nil
        var revision: UInt64 = 0

        static func configured(selection: MouseDeviceSelection, targetApplication: String?,
                               preferences: ScrollPreferences,
                               featureEnabled: Bool, accessibilityTrusted: Bool, cursorLocation: CGPoint? = nil) -> Self {
            .init(selection: selection, targetApplication: targetApplication,
                  configuration: .init(enabled: featureEnabled && accessibilityTrusted,
                                       speed: preferences.speed, inverted: preferences.inverted,
                                       duration: preferences.duration), cursorLocation: cursorLocation)
        }
    }

    private enum EmissionResult { case success, creationFailed, contextLost }
    private var pipeline: ScrollEventPipeline
    private var timer: Timer?
    private var generation: UInt64 = 0
    private var pendingConfiguration: ScrollCoordinator.Configuration?
    private var pendingTarget: ScrollTarget?
    private var pendingRevision: UInt64?
    private var outputFailureCount = 0
    // Failure is not a permanent latch. Probe the next verified input before
    // consuming it; a persistent failure passes that original event through.
    private var recoveringOutput = false
    private let environment: () -> Environment
    private let targetAt: (CGPoint, String?, TimeInterval) -> ScrollTarget?
    private let windowStillMatches: (CGPoint, ScrollTarget, TimeInterval) -> Bool
    private let clock: () -> TimeInterval
    private let routeClock: () -> TimeInterval
    private let routeBudget: TimeInterval
    private var routeBackoff: (revision: UInt64, until: TimeInterval)?
    private var reportedRouteLimited: (revision: UInt64, limited: Bool)?
    private let onRouteLimited: (Bool) -> Void
    // A late resolver never authorizes delivery. Briefly bypass expensive
    // resolution for subsequent raw input, not by reusing a stale target.
    static let routeBudget: TimeInterval = 0.006
    // Only admit a new notch when resolving its route is inexpensive enough
    // to leave margin for the next moving-cursor output check (two queries).
    static let routeAdmissionBudget: TimeInterval = 0.003
    static let routeRetryDelay: TimeInterval = 0.050
    private let makeEvent: (Int) -> CGEvent?
    private let deliver: (CGEvent) -> Void
    private let prepareHIDReversal: (CGEvent, UInt64) -> (() -> Void)?
    private let prepareHIDScale: (CGEvent, UInt64, Double) -> (() -> Void)?
    private let performCurrent: (UInt64, () -> Void) -> Bool
    // Same cadence as LinearMouse, on the owning scroll run loop.
    static let tickInterval: TimeInterval = 1.0 / 120.0
    private let onOutputFailure: () -> Void
    private let onOutputSuccess: () -> Void
    private let onRestart: () -> Void

    init(eventSender: @escaping (CGEvent) -> UInt64? = { ScrollHIDSender.senderID(for: $0) },
         environment: @escaping () -> Environment,
         targetAt: @escaping (CGPoint, String?) -> ScrollTarget?,
         windowStillMatches: ((CGPoint, ScrollTarget) -> Bool)? = nil,
         targetAtWithinDeadline: ((CGPoint, String?, TimeInterval) -> ScrollTarget?)? = nil,
         windowStillMatchesWithinDeadline: ((CGPoint, ScrollTarget, TimeInterval) -> Bool)? = nil,
         routeClock: @escaping () -> TimeInterval = { ProcessInfo.processInfo.systemUptime },
         routeBudget: TimeInterval = ScrollRuntime.routeBudget,
         clock: @escaping () -> TimeInterval = { ProcessInfo.processInfo.systemUptime },
         makeEvent: @escaping (Int) -> CGEvent? = { ScrollEventFactory.make(verticalDelta: $0) },
         onOutputFailure: @escaping () -> Void = {},
         onOutputSuccess: @escaping () -> Void = {},
         onRestart: @escaping () -> Void = {},
         onRouteLimited: @escaping (Bool) -> Void = { _ in },
         prepareHIDReversal: @escaping (CGEvent, UInt64) -> (() -> Void)? = {
             ScrollHIDSender.prepareVerticalHIDReversal($0, verifiedSender: $1)
         },
         prepareHIDScale: @escaping (CGEvent, UInt64, Double) -> (() -> Void)? = {
             ScrollHIDSender.prepareVerticalHIDScale($0, verifiedSender: $1, factor: $2)
         },
         performCurrent: @escaping (UInt64, () -> Void) -> Bool = { _, action in action(); return true },
         deliver: @escaping (CGEvent) -> Void) {
        self.pipeline = ScrollEventPipeline(makeEvent: makeEvent, eventSender: eventSender)
        self.environment = environment
        let resolve = targetAtWithinDeadline ?? { point, application, _ in targetAt(point, application) }
        self.targetAt = resolve
        self.windowStillMatches = windowStillMatchesWithinDeadline ?? { point, target, deadline in
            if let windowStillMatches { return windowStillMatches(point, target) }
            return resolve(point, target.application, deadline)?.windowID == target.windowID
        }
        self.clock = clock
        self.routeClock = routeClock
        self.routeBudget = routeBudget.isFinite && routeBudget > 0 ? routeBudget : Self.routeBudget
        self.makeEvent = makeEvent
        self.onOutputFailure = onOutputFailure
        self.onOutputSuccess = onOutputSuccess
        self.onRestart = onRestart
        self.onRouteLimited = onRouteLimited
        self.deliver = deliver
        self.prepareHIDReversal = prepareHIDReversal
        self.prepareHIDScale = prepareHIDScale
        self.performCurrent = performCurrent
    }

    func handle(_ event: CGEvent) -> ScrollCoordinator.Decision {
        // One stricter admission deadline for the entire input (including
        // both target checks), not a fresh budget per query.
        let deadline = routeClock() + min(Self.routeAdmissionBudget, routeBudget / 2)
        let state = environment()
        guard state.configuration.enabled else { stop(); return .passThrough }
        if pipeline.reconcile(selection: state.selection, targetApplication: state.targetApplication) { stop() }
        if let pendingConfiguration, pendingConfiguration != state.configuration || pendingRevision != state.revision { stop() }
        if ScrollEventSnapshot(event)?.generatedByWinMac == true { return .passThrough }
        if state.configuration.duration == 0 {
            stop()
            routeBackoff = nil
            setRouteLimited(false, revision: state.revision)
            if let apply = pipeline.prepareNativeTransform(event, selection: state.selection,
                configuration: state.configuration, prepareHIDReversal: prepareHIDReversal,
                prepareHIDScale: prepareHIDScale) {
                _ = performCurrent(state.revision, apply)
            }
            return .passThrough
        }
        if let backoff = routeBackoff {
            if backoff.revision == state.revision && routeClock() < backoff.until {
                stop()
                return rawFallback(event, original: state)
            }
            routeBackoff = nil
        }
        let now = clock()
        let decision = pipeline.input(event, selection: state.selection, targetApplication: state.targetApplication,
                                      configuration: state.configuration, now: now)
        if decision == .consumed {
            // A swallowed event must belong to the current routing target.
            // Pointer motion itself is harmless, even between capture and
            // handling. Only a different/unknown target invalidates the input.
            guard let cursor = state.cursorLocation,
                  let target = resolvedTarget(at: cursor, state: state, deadline: deadline),
                  event.location == cursor || resolvedTarget(at: event.location, state: state, deadline: deadline) == target else {
                stopForRouteFailure(deadline: deadline, revision: state.revision)
                return rawFallback(event, original: state)
            }
            if let pendingTarget, pendingTarget != target {
                // Discard only the previous target's motion. Keep the new
                // physical input if it is independently verified.
                stop()
                guard pipeline.input(event, selection: state.selection, targetApplication: state.targetApplication,
                                     configuration: state.configuration, now: now) == .consumed else {
                    return rawFallback(event, original: state)
                }
            }
            guard routeClock() < deadline else {
                stopForRouteFailure(deadline: deadline, revision: state.revision)
                return rawFallback(event, original: state)
            }
            if recoveringOutput {
                // Construct only, do not post this probe.
                guard makeEvent(1) != nil else { stop(); return rawFallback(event, original: state) }
                recoveringOutput = false
            }
            // A settings/topology/activation generation may have changed
            // while the remote target was being resolved.
            let current = environment()
            guard current.revision == state.revision,
                  current.configuration == state.configuration,
                  current.selection == state.selection,
                  current.targetApplication == state.targetApplication else {
                stop()
                return .passThrough
            }
            guard routeClock() < deadline else {
                stopForRouteFailure(deadline: deadline, revision: state.revision)
                return rawFallback(event, original: state)
            }
            pendingConfiguration = state.configuration
            pendingRevision = state.revision
            pendingTarget = target

        }
        if pipeline.isActive { startTimerIfNeeded() } else { stopTimer() }
        if decision == .passThrough { return rawFallback(event, original: state) }
        return decision
    }

    private func rawFallback(_ event: CGEvent, original: Environment) -> ScrollCoordinator.Decision {
        // Unlike synthesized motion, the raw event itself knows its routing.
        // Fail closed on a changed feature/preference/source or unknown wheel.
        let current = environment()
        guard current.selection == original.selection,
              current.configuration == original.configuration, current.revision == original.revision else { return .passThrough }
        // A background/unknown AX route is not authority to synthesize a
        // new event, but the verified original wheel retains native routing.
        // Keep both speed and direction in that safe native path.
        var native = current.configuration
        native.duration = 0
        if let apply = pipeline.prepareNativeTransform(event, selection: current.selection,
            configuration: native, prepareHIDReversal: prepareHIDReversal, prepareHIDScale: prepareHIDScale) {
            _ = performCurrent(current.revision, apply)
        }
        return .passThrough
    }

    func tick() {
        let deadline = routeClock() + routeBudget
        let state = environment()
        guard state.configuration.enabled,
              pendingConfiguration == state.configuration, pendingRevision == state.revision else { stop(); return }
        switch emit(now: clock(), state: state, deadline: deadline) {
        case .contextLost: return
        case .creationFailed:
            outputFailureCount += 1
            if outputFailureCount >= 3 {
                stop()
                recoveringOutput = true
                onOutputFailure()
            }
            return
        case .success: break
        }
        if !pipeline.isActive { outputFailureCount = 0; stopTimer() }
    }

    private func emit(now: TimeInterval, state: Environment, deadline: TimeInterval) -> EmissionResult {
        guard routeClock() < deadline else {
            stopForRouteFailure(deadline: deadline, revision: state.revision)
            return .contextLost
        }
        let output = pipeline.advance(now: now, selection: state.selection,
                                      targetApplication: state.targetApplication,
                                      enabled: state.configuration.enabled)
        // Recheck even on a no-output tick so a newly observed target
        // change also discards pending fractions and not-yet-emitted motion.
        let current = environment()
        guard current.configuration == state.configuration, current.revision == state.revision,
              current.selection == state.selection,
              current.targetApplication == state.targetApplication,
              let location = current.cursorLocation,
              let pendingTarget,
              resolvedTarget(at: location, state: current, deadline: deadline) == pendingTarget else {
            stopForRouteFailure(deadline: deadline, revision: state.revision)
            return .contextLost
        }
        let refreshed = environment()
        guard refreshed.configuration == current.configuration, refreshed.revision == current.revision,
              refreshed.selection == current.selection, refreshed.targetApplication == current.targetApplication,
              let freshLocation = refreshed.cursorLocation else {
            stop()
            return .contextLost
        }
        if freshLocation != location {
            guard resolvedTarget(at: freshLocation, state: refreshed, deadline: deadline) == pendingTarget else {
                stopForRouteFailure(deadline: deadline, revision: state.revision)
                return .contextLost
            }
            let final = environment()
            guard final.revision == refreshed.revision, final.configuration == refreshed.configuration,
                  final.selection == refreshed.selection, final.targetApplication == refreshed.targetApplication,
                  let finalLocation = final.cursorLocation else { stop(); return .contextLost }
            // A moving cursor is not itself a route change. The second
            // point was fully verified, so emit there, not at an unverified
            // later coordinate. If the pointer continued moving, also verify
            // that the current topmost window still belongs to the route.
            if finalLocation != freshLocation {
                guard routeClock() < deadline,
                      windowStillMatches(finalLocation, pendingTarget, deadline),
                      routeClock() < deadline else {
                    stopForRouteFailure(deadline: deadline, revision: state.revision)
                    return .contextLost
                }
            }
        }
        guard routeClock() < deadline else {
            stopForRouteFailure(deadline: deadline, revision: state.revision)
            return .contextLost
        }
        if pipeline.outputCreationFailed { return .creationFailed }
        if let output {
            outputFailureCount = 0
            // LinearMouse posts fresh, unanchored events. Use the current
            // verified route rather than dragging output back to an old point.
            output.location = freshLocation
            deliver(output)
            onOutputSuccess()
            // A timed, fully verified synthetic delivery is recovery. Do
            // not clear route-limited status on a raw or a zero-output tick.
            let current = environment()
            if current.revision == state.revision && current.configuration == state.configuration &&
                current.selection == state.selection && current.targetApplication == state.targetApplication {
                setRouteLimited(false, revision: state.revision)
            }
        }
        return .success
    }

    private func resolvedTarget(at point: CGPoint, state: Environment, deadline: TimeInterval) -> ScrollTarget? {
        guard routeClock() < deadline, let application = state.targetApplication,
              let target = targetAt(point, application, deadline),
              routeClock() < deadline,
              target.application == application else { return nil }
        return target
    }

    private func stopForRouteFailure(deadline: TimeInterval, revision: UInt64) {
        // An inconclusive result passes raw but can be retried immediately.
        // A late result additionally opens a short raw-only circuit breaker.
        // It is scoped to this generation and stores no routing identity.
        let now = routeClock()
        if now >= deadline {
            routeBackoff = (revision, now + Self.routeRetryDelay)
            // Refresh the publication generation before sending the status.
            // A rejected old revision must never label the new target.
            let current = environment()
            if current.revision == revision && current.configuration.enabled && current.configuration.duration > 0 {
                setRouteLimited(true, revision: revision)
            }
        }
        stop()
    }

    private func setRouteLimited(_ limited: Bool, revision: UInt64) {
        if let reportedRouteLimited, reportedRouteLimited.revision == revision &&
            reportedRouteLimited.limited == limited { return }
        reportedRouteLimited = (revision, limited)
        onRouteLimited(limited)
    }

    func stop() {
        pipeline.cancel(); pendingConfiguration = nil; pendingTarget = nil; pendingRevision = nil
        outputFailureCount = 0; stopTimer()
    }
    func restart() {
        stop()
        routeBackoff = nil
        recoveringOutput = false
        setRouteLimited(false, revision: environment().revision)
        onRestart()
    }

    private func startTimerIfNeeded() {
        guard timer == nil else { return }
        let expected = generation
        let newTimer = Timer(timeInterval: Self.tickInterval, repeats: true) { [weak self] _ in
            // Only the owning run loop changes the engine. No queued Tasks.
            guard let self, self.generation == expected else { return }
            self.tick()
        }
        timer = newTimer
        RunLoop.current.add(newTimer, forMode: .common)
    }

    private func stopTimer() {
        generation &+= 1
        timer?.invalidate()
        timer = nil
    }
}
