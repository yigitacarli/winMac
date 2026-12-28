// Swift Quit behavior adapted from Swift Quit/SwiftQuit.swift,
// Created by Johnny Baird on 5/25/22 (GPL-3.0).
// Modified 2026-12-27 for winMac: native AX evidence, exact process
// identity, two verification stages, one-shot cancellation and exclusions.
// See NOTICE and LICENSE for the GPLv3 terms; no Swindler dependency is used.

import Foundation

@MainActor
final class AutoQuitCoordinator {
    private let ownPID: Int32
    private let configuration: () -> AutoQuitConfiguration
    private let applications: () -> [AutoQuitApplication]
    private let currentApplication: (Int32) -> AutoQuitApplication?
    private let inspect: (AutoQuitProcessIdentity) -> AutoQuitWindowObservation
    private let retainObservers: (Set<AutoQuitProcessIdentity>) -> Void
    private let removeObserver: (AutoQuitProcessIdentity) -> Void
    private let schedule: (TimeInterval, @escaping @MainActor @Sendable () -> Void) -> (() -> Void)
    private let requestNormalQuit: (AutoQuitProcessIdentity) -> Void
    private let clock: () -> Date
    private enum Stage: Equatable { case confirm, finish }
    private var session = AutoQuitSession()
    private struct Work {
        let token:UUID
        let stage:Stage
        let attempt:UUID
        let cancel:()->Void
    }
    private struct Deferral {
        let configuration:UInt64
        let events:UInt64
        let retries:Int
    }
    private static let maxBusyDeferrals=4
    private var work = [AutoQuitProcessIdentity:Work]()
    private var scanCursor = AutoQuitScanCursor()
    private var running = false
    private var lastConfiguration: AutoQuitConfiguration?
    private static let maxQueries = 4
    private static let maxImmediateProbes = 4
    private static let maxQueuedPriority = 64
    private var immediateBudget = maxImmediateProbes
    private var priority = [AutoQuitProcessIdentity]()
    private var configurationRevision: UInt64 = 0
    private var eventRevisions = [AutoQuitProcessIdentity: UInt64]()
    private var observing = Set<AutoQuitProcessIdentity>()
    private var polling = false

    init(ownPID: Int32, configuration: @escaping () -> AutoQuitConfiguration,
         applications: @escaping () -> [AutoQuitApplication],
         currentApplication: @escaping (Int32) -> AutoQuitApplication?,
         inspect: @escaping (AutoQuitProcessIdentity) -> AutoQuitWindowObservation,
         retainObservers: @escaping (Set<AutoQuitProcessIdentity>) -> Void = { _ in },
         removeObserver: @escaping (AutoQuitProcessIdentity) -> Void = { _ in },
         schedule: @escaping (TimeInterval, @escaping @MainActor @Sendable () -> Void) -> (() -> Void),
         requestNormalQuit: @escaping (AutoQuitProcessIdentity) -> Void,
         clock: @escaping () -> Date = Date.init) {
        self.ownPID = ownPID
        self.configuration = configuration
        self.applications = applications
        self.currentApplication = currentApplication
        self.inspect = inspect
        self.retainObservers = retainObservers
        self.removeObserver = removeObserver
        self.schedule = schedule
        self.requestNormalQuit = requestNormalQuit
        self.clock = clock
    }

    func start() { guard !running else { return }; running = true; configurationChanged() }
    func stop() { running = false; configurationChanged() }

    func configurationChanged() {
        configurationRevision &+= 1
        eventRevisions.removeAll()
        session.reset()
        work.values.forEach { $0.cancel() }
        work.removeAll()
        scanCursor = AutoQuitScanCursor()
        priority.removeAll()
        immediateBudget = Self.maxImmediateProbes
        lastConfiguration = nil
        retainObservers([])
    }

    private func activeConfiguration() -> AutoQuitConfiguration? {
        guard running else { return nil }
        let current = configuration()
        if current != lastConfiguration {
            configurationChanged()
            lastConfiguration = current
        }
        return current.permitsMonitoring ? current : nil
    }

    private func eligible(_ app: AutoQuitApplication, _ config: AutoQuitConfiguration) -> Bool {
        AutoQuitSafety.isEligible(app, ownPID: ownPID, config: config, now: clock())
    }

    private func current(_ identity: AutoQuitProcessIdentity, _ config: AutoQuitConfiguration) -> Bool {
        guard let app = currentApplication(identity.pid), app.identity == identity else { return false }
        return eligible(app, config)
    }

    /// Workspace launch/activation/unhide can enroll an app before the
    /// fair periodic scan reaches it. A young/unfinished app is only
    /// queued; the existing launch grace still gates AX registration.
    func applicationAvailable(_ identity: AutoQuitProcessIdentity, immediate: Bool = true) {
        guard let config = activeConfiguration(),
              let app = currentApplication(identity.pid), app.identity == identity,
              AutoQuitSafety.isEnrollmentCandidate(app, ownPID: ownPID, config: config) else {
            invalidate(identity)
            removeObserver(identity)
            priority.removeAll { $0 == identity }
            return
        }
        // A known, watched real window already has event-driven coverage.
        // Do not discard a just-created arm merely because activation arrives
        // in the same burst. A windowless pending close, however, is cancelled
        // by deliberate user reactivation.
        if session.isArmed(identity) { return }
        bumpEvent(identity)
        invalidate(identity)
        if immediate { prioritize(identity, config: config) }
        else { enqueue(identity) }
    }

    private func enqueue(_ identity: AutoQuitProcessIdentity) {
        priority.removeAll { $0.pid == identity.pid && $0 != identity }
        guard !priority.contains(identity), priority.count < Self.maxQueuedPriority else { return }
        priority.append(identity)
    }

    private func prioritize(_ identity: AutoQuitProcessIdentity, config: AutoQuitConfiguration) {
        if current(identity, config), immediateBudget > 0, observing.isEmpty {
            immediateBudget -= 1
            priority.removeAll { $0 == identity }
            probe(identity, config: config)
        } else {
            enqueue(identity)
        }
    }

    private func bumpEvent(_ identity: AutoQuitProcessIdentity) {
        eventRevisions[identity, default: 0] &+= 1
    }

    private func readObservation(_ identity: AutoQuitProcessIdentity) -> AutoQuitWindowObservation {
        guard observing.isEmpty, observing.insert(identity).inserted else { return .unknown }
        defer { observing.remove(identity) }
        return inspect(identity)
    }

    private func probe(_ identity: AutoQuitProcessIdentity, config: AutoQuitConfiguration) {
        guard activeConfiguration() == config, current(identity, config) else {
            invalidate(identity)
            removeObserver(identity)
            return
        }
        guard observing.isEmpty else { enqueue(identity); return }
        let generation = configurationRevision
        let events = eventRevisions[identity, default: 0]
        let observation = readObservation(identity)
        guard activeConfiguration() == config, current(identity, config),
              configurationRevision == generation else {
            invalidate(identity)
            removeObserver(identity)
            return
        }
        // A remote AX call can pump the main run loop. Never overwrite
        // evidence or a pending request with a pre-event observation.
        guard eventRevisions[identity, default: 0] == events else { enqueue(identity); return }
        session.observe(identity, observation)
        cancelStaleWork()
    }

    func poll() {
        // A synchronous AX request can pump the main run loop. Don't stack
        // fair sweeps or nested remote reads across different apps.
        guard !polling, observing.isEmpty, let config = activeConfiguration() else { return }
        polling = true
        defer { polling = false }
        immediateBudget = Self.maxImmediateProbes
        let enrollmentCandidates = applications().filter {
            AutoQuitSafety.isEnrollmentCandidate($0, ownPID: ownPID, config: config)
        }
        let candidates = enrollmentCandidates.filter { eligible($0, config) }
        let identities = Set(candidates.map(\.identity))
        let enrollmentIDs = Set(enrollmentCandidates.map(\.identity))
        priority.removeAll { !enrollmentIDs.contains($0) }
        eventRevisions = eventRevisions.filter { enrollmentIDs.contains($0.key) || observing.contains($0.key) }
        session.retain(identities)
        cancelStaleWork()
        retainObservers(identities)

        // At most half of the fixed per-tick budget goes to queued events;
        // the background cursor remains fair even during event storms.
        let urgent = Array(priority.filter { identities.contains($0) }.prefix(Self.maxQueries / 2))
        let urgentSet = Set(urgent)
        priority.removeAll { urgentSet.contains($0) }
        let other = candidates.filter { !urgentSet.contains($0.identity) }
        let selected = scanCursor.next(from: other.map { $0.identity.pid }, limit: Self.maxQueries - urgent.count)
        for identity in urgent { probe(identity, config: config) }
        for pid in selected {
            guard let app = other.first(where: { $0.identity.pid == pid }) else { continue }
            probe(app.identity, config: config)
        }
    }

    private func invalidate(_ identity: AutoQuitProcessIdentity) {
        session.invalidate(identity)
        work.removeValue(forKey: identity)?.cancel()
    }

    private func cancelStaleWork() {
        for identity in Array(work.keys) {
            if let token = work[identity]?.token, !session.isPending(identity, token: token) {
                work.removeValue(forKey: identity)?.cancel()
            }
        }
    }

    private func scheduleWork(_ identity:AutoQuitProcessIdentity,token:UUID,stage:Stage,delay:TimeInterval,
                              deferral:Deferral? = nil) {
        let attempt=UUID()
        let cancel=schedule(delay) { [weak self] in
            self?.runWork(identity,token:token,stage:stage,attempt:attempt,deferral:deferral)
        }
        work[identity] = .init(token:token,stage:stage,attempt:attempt,cancel:cancel)
    }

    private func runWork(_ identity:AutoQuitProcessIdentity,token:UUID,stage:Stage,attempt:UUID,deferral:Deferral?) {
        guard let scheduled=work[identity],scheduled.token==token,scheduled.stage==stage,
              scheduled.attempt==attempt else { return }
        guard let config=activeConfiguration(), session.isPending(identity,token:token),current(identity,config),
              work[identity]?.attempt==attempt else {
            if session.isPending(identity,token:token) { invalidate(identity) }
            return
        }
        if let deferral, (deferral.configuration != configurationRevision ||
                         deferral.events != eventRevisions[identity,default:0]) {
            invalidate(identity);return
        }
        if !observing.isEmpty {
            // Busy is not a negative/unknown observation. Retry only this
            // exact pending stage, in a bounded window, before consuming it.
            let tries=(deferral?.retries ?? 0)+1
            guard tries<=Self.maxBusyDeferrals else { invalidate(identity);return }
            let fresh=Deferral(configuration:configurationRevision,
                events:eventRevisions[identity,default:0],retries:tries)
            scheduleWork(identity,token:token,stage:stage,delay:0.05,deferral:fresh)
            return
        }
        // Claim the actual scheduled attempt, not any old cancelled callback
        // for the same stage/token. Genuine unknown still fails closed.
        work.removeValue(forKey:identity)
        guard confirmedEmpty(identity,token:token,config:config) else {
            if session.isPending(identity,token:token) { invalidate(identity) }
            return
        }
        if stage == .confirm {
            scheduleWork(identity,token:token,stage:.finish,delay:config.confirmationDelay)
        } else if session.claim(identity,token:token) {
            requestNormalQuit(identity)
        }
    }

    func applicationInvalidated(_ identity: AutoQuitProcessIdentity) {
        bumpEvent(identity)
        invalidate(identity)
        priority.removeAll { $0 == identity }
        removeObserver(identity)
    }

    func windowEvent(_ event: AutoQuitWindowEvent, for identity: AutoQuitProcessIdentity) {
        guard let config = activeConfiguration(), current(identity, config) else {
            invalidate(identity)
            removeObserver(identity)
            priority.removeAll { $0 == identity }
            return
        }
        bumpEvent(identity)
        switch event {
        case .created, .restored:
            // Created/visible again is an opportunity to enrol a new real
            // window immediately, not simply wait until the next poll.
            invalidate(identity)
            prioritize(identity, config: config)
        case .invalidated:
            // Miniaturization, sheet or resizing invalidates immediately.
            // Periodic recheck confirms a stable new positive inventory.
            invalidate(identity)
            enqueue(identity)
        case .destroyed(let window):
            // SwiftQuit uses WindowDestroyedEvent followed by knownWindows.isEmpty.
            // Give the native AX list a short time to reflect the destruction;
            // neither the notification nor a zero poll alone can authorize quit.
            guard let token = session.destroyed(identity, window: window) else { return }
            scheduleWork(identity,token:token,stage:.confirm,delay:0.05)
        }
    }

    /// Both delayed stages must reject even an unexpected/duplicate
    /// notification that reenters during a remote AX read, not only events
    /// that happened to clear the one-shot token.
    private func confirmedEmpty(_ identity: AutoQuitProcessIdentity, token: UUID,
                                config: AutoQuitConfiguration) -> Bool {
        let generation = configurationRevision
        let events = eventRevisions[identity, default: 0]
        guard session.isPending(identity, token: token), current(identity, config),
              AutoQuitSafety.mayTerminate(readObservation(identity)),
              activeConfiguration() == config, current(identity, config),
              session.isPending(identity, token: token),
              configurationRevision == generation,
              eventRevisions[identity, default: 0] == events else { return false }
        return true
    }

}
