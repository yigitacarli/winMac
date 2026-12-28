import AppKit
import ApplicationServices
import Combine

/// Native process discovery and normal termination adapter. The SwiftQuit
/// behavior and safety checks live in AutoQuitCoordinator; no terminate is
/// requested without both a watched last-window destruction and rechecks.
@MainActor
public final class SwiftQuitEngine: ObservableObject {
    public static let shared = SwiftQuitEngine()

    private var isRunning = false
    @Published private(set) var monitoringActive = false
    @Published private(set) var monitoringLimited = false
    private var generation: UInt64 = 0
    private var pollTimer: Timer?
    private var workspaceObservers: [NSObjectProtocol] = []

    private lazy var monitor: AutoQuitWindowMonitor = AutoQuitWindowMonitor(coverageChanged: { [weak self] limited in
        self?.monitoringLimited = limited
    }) { [weak self] event, identity in
        self?.handleWindowEvent(event, identity: identity)
    }
    private lazy var coordinator: AutoQuitCoordinator = AutoQuitCoordinator(
        ownPID: ProcessInfo.processInfo.processIdentifier,
        configuration: { Self.configuration() },
        applications: { NSWorkspace.shared.runningApplications.compactMap { Self.describe($0) } },
        currentApplication: { pid in NSRunningApplication(processIdentifier: pid).flatMap { Self.describe($0) } },
        inspect: { [unowned self] in monitor.inspect($0) },
        retainObservers: { [unowned self] in monitor.retain($0) },
        removeObserver: { [unowned self] in monitor.remove($0) },
        schedule: { interval, action in
            let work = DispatchWorkItem { Task { @MainActor in action() } }
            DispatchQueue.main.asyncAfter(deadline: .now() + interval, execute: work)
            return { work.cancel() }
        },
        requestNormalQuit: { Self.requestNormalQuit($0) }
    )

    private init() {}

    private func handleWindowEvent(_ event: AutoQuitWindowEvent, identity: AutoQuitProcessIdentity) {
        coordinator.windowEvent(event, for: identity)
    }

    private static func configuration() -> AutoQuitConfiguration {
        let settings = AppSettings.shared
        return .init(enabled: settings.swiftQuitEnabled, trusted: AXIsProcessTrusted(),
                     exclusions: Set(settings.swiftQuitExcludedApps),
                     delay: Double(settings.swiftQuitDelaySeconds), protection: settings.swiftQuitProtection)
    }

    private static func describe(_ app: NSRunningApplication) -> AutoQuitApplication? {
        guard let identity = AutoQuitProcessIdentity.make(pid: app.processIdentifier, launchDate: app.launchDate) else { return nil }
        return .init(identity: identity, bundleID: app.bundleIdentifier,
                     name: app.localizedName ?? "", bundlePath: app.bundleURL?.path,
                     regular: app.activationPolicy == .regular, finishedLaunching: app.isFinishedLaunching,
                     terminated: app.isTerminated, hidden: app.isHidden)
    }

    /// Source SwiftQuit.swift uses normal terminate, a finished application
    /// and own-process/service exclusions. Always resolve the current instance
    /// again, never retain an old NSRunningApplication across the delay.
    private static func requestNormalQuit(_ identity: AutoQuitProcessIdentity) {
        guard FeatureRuntime.shared.isActive,
              let app = NSRunningApplication(processIdentifier: identity.pid),
              let snapshot = describe(app), snapshot.identity == identity,
              AutoQuitSafety.isEligible(snapshot, ownPID: ProcessInfo.processInfo.processIdentifier,
                                        config: configuration(), now: Date())
        else { return }
        _ = app.terminate()
    }

    public func start() {
        guard !isRunning else { return }
        isRunning = true
        coordinator.start()
        preferencesChanged()
    }

    private func registerWorkspaceObservers() {
        guard workspaceObservers.isEmpty else { return }
        let center = NSWorkspace.shared.notificationCenter
        for name in [NSWorkspace.didTerminateApplicationNotification, NSWorkspace.didHideApplicationNotification] {
            workspaceObservers.append(center.addObserver(forName: name, object: nil, queue: .main) { [weak self] notification in
                guard let app = notification.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication,
                      let identity = AutoQuitProcessIdentity.make(pid: app.processIdentifier, launchDate: app.launchDate)
                else { return }
                MainActor.assumeIsolated {
                    self?.coordinator.applicationInvalidated(identity)
                }
            })
        }
        for name in [NSWorkspace.didLaunchApplicationNotification, NSWorkspace.didActivateApplicationNotification,
                     NSWorkspace.didUnhideApplicationNotification] {
            workspaceObservers.append(center.addObserver(forName: name, object: nil, queue: .main) { [weak self] notification in
                guard let app = notification.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication,
                      let identity = AutoQuitProcessIdentity.make(pid: app.processIdentifier, launchDate: app.launchDate)
                else { return }
                MainActor.assumeIsolated {
                    self?.coordinator.applicationAvailable(identity)
                }
            })
        }

    }

    public func stop() {
        guard isRunning else { return }
        isRunning = false
        monitoringActive = false
        generation &+= 1
        pollTimer?.invalidate()
        pollTimer = nil
        coordinator.stop()
        removeWorkspaceObservers()
    }

    private func removeWorkspaceObservers() {
        for observer in workspaceObservers { NSWorkspace.shared.notificationCenter.removeObserver(observer) }
        workspaceObservers.removeAll()
    }

    /// A toggle, an exclusion edit or a delay change immediately invalidates
    /// prior evidence and pending requests, including a temporary edit/revert.
    func preferencesChanged() {
        guard isRunning else { return }
        generation &+= 1
        pollTimer?.invalidate()
        pollTimer = nil
        monitoringActive = false
        coordinator.configurationChanged()
        guard Self.configuration().permitsMonitoring else { removeWorkspaceObservers(); return }
        registerWorkspaceObservers()
        let current = generation
        let timer = Timer(timeInterval: 1, repeats: true) { [weak self] _ in
            // Same main-run-loop ownership as AX notifications; no queued
            // polling Tasks build up while a remote AX query is slow.
            MainActor.assumeIsolated {
                guard let self, self.isRunning, self.generation == current else { return }
                self.coordinator.poll()
            }
        }
        timer.tolerance = 0.25
        RunLoop.main.add(timer, forMode: .common)
        pollTimer = timer
        monitoringActive = true
        // The already-frontmost app might not emit a new activation after
        // the preference is switched on; include it in the first poll's
        // bounded priority slots rather than waiting several seconds.
        if let foreground = NSWorkspace.shared.frontmostApplication,
           let identity = AutoQuitProcessIdentity.make(pid: foreground.processIdentifier, launchDate: foreground.launchDate) {
            coordinator.applicationAvailable(identity, immediate: false)
        }
        coordinator.poll()
    }
}
