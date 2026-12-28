// MIT License
// Copyright (c) 2021-2026 LinearMouse
// Dedicated userInteractive run-loop ownership adapted from
// LinearMouse/EventTap/EventThread.swift, 984333200f1c868638a72e83ff186bb56b5aa8ec.
import CoreGraphics
import Foundation
import ApplicationServices

/// Lock protects only publication and final delivery, never AX/WindowServer
/// work. A→B→A still invalidates the old generation. No worker wait on main.
final class ScrollThreadSnapshot: @unchecked Sendable {
    struct Value: Equatable, Sendable {
        var selection: MouseDeviceSelection = .unavailable
        var application: String?
        var configuration = ScrollCoordinator.Configuration(enabled: false, speed: 1, inverted: false, duration: 0)
        var revision: UInt64 = 0
    }
    private let lock = NSLock()
    private var value = Value()

    func publish(selection: MouseDeviceSelection, application: String?,
                 configuration: ScrollCoordinator.Configuration, force: Bool = false) {
        lock.withLock {
            if force || value.selection != selection || value.application != application ||
                value.configuration != configuration {
                value = Value(selection: selection, application: application, configuration: configuration,
                              revision: value.revision &+ 1)
            }
        }
    }
    func read() -> Value { lock.withLock { value } }
    func invalidate() {
        lock.withLock {
            value.configuration.enabled = false
            value.revision &+= 1
        }
    }
    @discardableResult
    func ifCurrent(_ revision: UInt64, _ action: () -> Void) -> Bool {
        lock.withLock {
            guard value.revision == revision, value.configuration.enabled else { return false }
            action()
            return true
        }
    }
}

/// Main owns start/stop; worker owns its tap, runtime and timer. Dedicated
/// scroll-only tap leaves keyboard and drag routes on their current owner.
final class ScrollEventThread: @unchecked Sendable {
    let snapshot: ScrollThreadSnapshot
    private let installSystemTap: Bool
    private var thread: Thread?
    private var loop: CFRunLoop?
    private var tap: CFMachPort?
    private var source: CFRunLoopSource?
    private var runtime: ScrollRuntime?
    private var callbackRevision: UInt64 = 0
    private let ready = DispatchSemaphore(value: 0)
    private let exited = DispatchSemaphore(value: 0)
    private var installed = false
    private let status: @Sendable (Bool, UInt64) -> Void
    private let failure: @Sendable (Bool, UInt64) -> Void
    private var reportedFailure = false
    private let routeLimited: @Sendable (Bool, UInt64) -> Void
    private var reportedRoute: (limited: Bool, revision: UInt64)?

    init(snapshot: ScrollThreadSnapshot = ScrollThreadSnapshot(), installSystemTap: Bool = true,
         status: @escaping @Sendable (Bool, UInt64) -> Void, failure: @escaping @Sendable (Bool, UInt64) -> Void,
         routeLimited: @escaping @Sendable (Bool, UInt64) -> Void = { _, _ in }) {
        self.snapshot = snapshot
        self.installSystemTap = installSystemTap
        self.status = status
        self.failure = failure
        self.routeLimited = routeLimited
    }

    @MainActor func start() -> Bool {
        guard thread == nil else { return installed }
        let worker = Thread { [self] in
            loop = CFRunLoopGetCurrent()
            RunLoop.current.add(Port(), forMode: .common)
            let resolver = ScrollHIDServiceResolver()
            runtime = ScrollRuntime(eventSender: resolver.senderID, environment: { [self] in
                let state = snapshot.read()
                callbackRevision = state.revision
                var config = state.configuration
                config.enabled = config.enabled && AXIsProcessTrusted()
                return .init(selection: state.selection, targetApplication: state.application,
                             configuration: config, cursorLocation: CGEvent(source: nil)?.location,
                             revision: state.revision)
            }, targetAt: ScrollTargetResolver.resolve,
            windowStillMatches: ScrollTargetResolver.windowStillMatches,
            targetAtWithinDeadline: ScrollTargetResolver.resolve,
            windowStillMatchesWithinDeadline: ScrollTargetResolver.windowStillMatches,
            onOutputFailure: { [self] in
                if !reportedFailure { reportedFailure = true; failure(true, callbackRevision) }
            },
            onRouteLimited: { [self] limited in
                // Recovery is published only after a real post below or a
                // user-selected native duration; never after a rejected post.
                if limited || snapshot.read().configuration.duration == 0 {
                    publishRouteLimited(limited, revision: callbackRevision)
                }
            },
            performCurrent: { [self] revision, action in
                snapshot.ifCurrent(revision) { if AXIsProcessTrusted() { action() } }
            },
            deliver: { [self] event in
                snapshot.ifCurrent(callbackRevision) {
                    if AXIsProcessTrusted() {
                        event.post(tap: .cgSessionEventTap)
                        publishRouteLimited(false, revision: callbackRevision)
                        if reportedFailure {
                            reportedFailure = false
                            failure(false, callbackRevision)
                        }
                    }
                }
            })
            reportedFailure = false
            reportedRoute = nil
            installed = !installSystemTap || installTap()
            ready.signal()
            if installed { CFRunLoopRun() }
            runtime?.stop()
            runtime = nil
            removeTap()
            exited.signal()
        }
        worker.name = "com.winmac.scroll-event-thread"
        worker.qualityOfService = .userInteractive
        thread = worker
        worker.start()
        ready.wait()
        if !installed {
            exited.wait()
            thread = nil
            loop = nil
        }
        return installed
    }

    @MainActor func stop() {
        snapshot.invalidate()
        guard let loop, thread != nil else { return }
        requestStop(on: loop)
        exited.wait()
        thread = nil
        self.loop = nil
        installed = false
    }

    // The closure is constructed outside a MainActor method: Swift 6
    // otherwise inserts a main-executor assertion in the CFRunLoop block.
    private func requestStop(on loop: CFRunLoop) {
        CFRunLoopPerformBlock(loop, CFRunLoopMode.commonModes.rawValue) { [self] in
            runtime?.stop()
            removeTap()
            CFRunLoopStop(loop)
        }
        CFRunLoopWakeUp(loop)
    }

    /// Used by isolated owner/run-loop tests; no system tap is installed
    /// when constructed in fixture mode. Main never waits on a worker that
    /// also synchronously calls the main queue.
    @MainActor func performOnOwner(_ action: @escaping @Sendable () -> Void) -> Bool {
        guard let loop, thread != nil else { return false }
        CFRunLoopPerformBlock(loop, CFRunLoopMode.commonModes.rawValue, action)
        CFRunLoopWakeUp(loop)
        return true
    }

    // Worker-owned; callbacks are revision-tagged and the UI discards stale
    // queued publications. Do not read the snapshot recursively under its lock.
    private func publishRouteLimited(_ limited: Bool, revision: UInt64) {
        if let reportedRoute, reportedRoute.limited == limited, reportedRoute.revision == revision { return }
        reportedRoute = (limited, revision)
        routeLimited(limited, revision)
    }

    private func installTap() -> Bool {
        let callback: CGEventTapCallBack = { _, type, event, info in
            guard let info else { return Unmanaged.passUnretained(event) }
            let owner = Unmanaged<ScrollEventThread>.fromOpaque(info).takeUnretainedValue()
            return owner.handle(type: type, event: event)
        }
        let mask = CGEventMask(1) << CGEventType.scrollWheel.rawValue
        let info = Unmanaged.passUnretained(self).toOpaque()
        guard let newTap = CGEvent.tapCreate(tap: .cghidEventTap, place: .headInsertEventTap, options: .defaultTap,
                    eventsOfInterest: mask, callback: callback, userInfo: info)
            ?? CGEvent.tapCreate(tap: .cgSessionEventTap, place: .headInsertEventTap, options: .defaultTap,
                    eventsOfInterest: mask, callback: callback, userInfo: info) else { return false }
        guard let newSource = CFMachPortCreateRunLoopSource(kCFAllocatorDefault, newTap, 0) else {
            CFMachPortInvalidate(newTap); return false
        }
        tap = newTap
        source = newSource
        CFRunLoopAddSource(CFRunLoopGetCurrent(), newSource, .commonModes)
        CGEvent.tapEnable(tap: newTap, enable: true)
        return CGEvent.tapIsEnabled(tap: newTap)
    }

    private func removeTap() {
        if let tap { CGEvent.tapEnable(tap: tap, enable: false); CFMachPortInvalidate(tap) }
        if let source {
            CFRunLoopRemoveSource(CFRunLoopGetCurrent(), source, .commonModes)
            CFRunLoopSourceInvalidate(source)
        }
        tap = nil
        source = nil
    }

    private func handle(type: CGEventType, event: CGEvent) -> Unmanaged<CGEvent>? {
        if type == .tapDisabledByTimeout || type == .tapDisabledByUserInput {
            runtime?.stop()
            if let tap { CGEvent.tapEnable(tap: tap, enable: true); status(CGEvent.tapIsEnabled(tap: tap), snapshot.read().revision) }
            return Unmanaged.passUnretained(event)
        }
        guard type == .scrollWheel else { return Unmanaged.passUnretained(event) }
        let revision = snapshot.read().revision
        let decision = runtime?.handle(event)
        if revision != snapshot.read().revision {
            runtime?.stop()
            return Unmanaged.passUnretained(event)
        }
        return decision == .consumed ? nil : Unmanaged.passUnretained(event)
    }
}
