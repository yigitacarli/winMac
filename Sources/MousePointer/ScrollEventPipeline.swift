import CoreGraphics
import Foundation

/// Source verification is performed at each event through its actual HID
/// sender, never via the undocumented CGEvent diagnostic field.
struct ScrollEventPipeline {
    private var coordinator = ScrollCoordinator()
    private(set) var outputCreationFailed = false
    private var failedDelta: Int?
    private let makeEvent: (Int) -> CGEvent?
    private let eventSender: (CGEvent) -> UInt64?

    init(makeEvent: @escaping (Int) -> CGEvent? = { ScrollEventFactory.make(verticalDelta: $0) },
         eventSender: @escaping (CGEvent) -> UInt64? = { ScrollHIDSender.senderID(for: $0) }) {
        self.makeEvent = makeEvent
        self.eventSender = eventSender
    }

    var isActive: Bool { coordinator.isActive || failedDelta != nil }

    private func currentContext(selection: MouseDeviceSelection, targetApplication: String?) -> ScrollCoordinator.Context? {
        guard let id = coordinator.context?.serviceID, selection.contains(id),
              let targetApplication, !targetApplication.isEmpty else { return nil }
        return .init(serviceID: id, targetApplication: targetApplication)
    }

    mutating func reconcile(selection: MouseDeviceSelection, targetApplication: String?) -> Bool {
        let changed = coordinator.reconcile(context: currentContext(selection: selection, targetApplication: targetApplication))
        if changed { failedDelta = nil }
        return changed
    }

    mutating func input(_ event: CGEvent, selection: MouseDeviceSelection,
                        targetApplication: String?, configuration: ScrollCoordinator.Configuration,
                        now: TimeInterval) -> ScrollCoordinator.Decision {
        guard let snapshot = ScrollEventSnapshot(event) else { return .passThrough }
        if snapshot.generatedByWinMac { return .passThrough }
        failedDelta = nil
        if let targetApplication, targetApplication.hasPrefix("pid:"),
           let expected = Int64(targetApplication.dropFirst(4)),
           snapshot.targetProcessID > 0, snapshot.targetProcessID != expected {
            // Do not swallow an event explicitly addressed to another app.
            coordinator.cancel()
            return .passThrough
        }
        let sender = eventSender(event).flatMap { selection.contains($0) ? $0 : nil }
        let eligibility = ScrollEligibility(sourceServiceID: sender, selection: selection,
            hasModifiers: snapshot.hasModifiers, hasPhase: snapshot.hasPhase,
            hasMomentum: snapshot.hasMomentum, generatedByWinMac: snapshot.generatedByWinMac,
            hasOtherAxes: snapshot.hasOtherAxes)
        let context: ScrollCoordinator.Context?
        if let sender, let targetApplication {
            context = .init(serviceID: sender, targetApplication: targetApplication)
        } else { context = nil }
        return coordinator.input(delta: snapshot.verticalDistance, eligibility: eligibility, context: context,
                                 configuration: configuration, now: now)
    }

    /// Raw fallback is allowed only for the same independently verified
    /// external wheel and same per-event eligibility gates. No target is
    /// needed because the original event retains its native delivery route.
    @discardableResult
    func reverseRawIfEligible(_ event: CGEvent, selection: MouseDeviceSelection,
                              configuration: ScrollCoordinator.Configuration,
                              prepareHIDReversal: (CGEvent, UInt64) -> (() -> Void)?) -> Bool {
        guard let apply = prepareRawReversal(event, selection: selection, configuration: configuration,
                                             prepareHIDReversal: prepareHIDReversal) else { return false }
        apply()
        return true
    }

    func prepareRawReversal(_ event: CGEvent, selection: MouseDeviceSelection,
                            configuration: ScrollCoordinator.Configuration,
                            prepareHIDReversal: (CGEvent, UInt64) -> (() -> Void)?) -> (() -> Void)? {
        guard configuration.enabled, configuration.inverted,
              let snapshot = ScrollEventSnapshot(event), !snapshot.generatedByWinMac,
              let sender = eventSender(event), selection.contains(sender),
              ScrollEligibility(sourceServiceID: sender, selection: selection,
                hasModifiers: snapshot.hasModifiers, hasPhase: snapshot.hasPhase,
                hasMomentum: snapshot.hasMomentum, generatedByWinMac: false,
                hasOtherAxes: snapshot.hasOtherAxes).mayTransform,
              let applyQuartz = ScrollDirectionTransformer.prepareReversal(event) else { return nil }
        let reverseHID = prepareHIDReversal(event, sender)
        return { applyQuartz(); reverseHID?() }
    }

    /// With smoothing off, retain native routing and never resolve an AX
    /// destination or manufacture a separate event. Prepare read-only before
    /// taking the short publication lock for final in-flight mutations.
    func prepareNativeTransform(_ event: CGEvent, selection: MouseDeviceSelection,
                                configuration: ScrollCoordinator.Configuration,
                                prepareHIDReversal: (CGEvent, UInt64) -> (() -> Void)?,
                                prepareHIDScale: (CGEvent, UInt64, Double) -> (() -> Void)?) -> (() -> Void)? {
        guard configuration.enabled, configuration.duration == 0,
              configuration.speed.isFinite, (0.25...3).contains(configuration.speed),
              let snapshot = ScrollEventSnapshot(event), !snapshot.generatedByWinMac,
              let sender = eventSender(event), selection.contains(sender),
              ScrollEligibility(sourceServiceID: sender, selection: selection,
                hasModifiers: snapshot.hasModifiers, hasPhase: snapshot.hasPhase,
                hasMomentum: snapshot.hasMomentum, generatedByWinMac: false,
                hasOtherAxes: snapshot.hasOtherAxes).mayTransform else { return nil }
        if configuration.speed == 1 {
            return prepareRawReversal(event, selection: selection, configuration: configuration,
                                      prepareHIDReversal: prepareHIDReversal)
        }
        let factor = configuration.speed * (configuration.inverted ? -1 : 1)
        guard let applyQuartz=ScrollDirectionTransformer.prepareScale(event,factor:factor) else {
            // Unrepresentable inputs remain native (or a separately safe
            // exact reversal), never saturated or converted into pixels.
            return prepareRawReversal(event,selection:selection,configuration:configuration,
                                      prepareHIDReversal:prepareHIDReversal)
        }
        let applyHID=prepareHIDScale(event,sender,factor)
        return { applyQuartz();applyHID?() }
    }

    mutating func advance(now: TimeInterval, selection: MouseDeviceSelection, targetApplication: String?,
                          enabled: Bool) -> CGEvent? {
        outputCreationFailed = false
        let context = currentContext(selection: selection, targetApplication: targetApplication)
        guard enabled, let context, context == coordinator.context else { cancel(); return nil }
        let delta = failedDelta ?? coordinator.advance(now: now, context: context, enabled: enabled)
        guard delta != 0 else { return nil }
        guard let event = makeEvent(delta) else {
            failedDelta = delta
            outputCreationFailed = true
            return nil
        }
        failedDelta = nil
        return event
    }

    mutating func cancel() { coordinator.cancel(); failedDelta = nil; outputCreationFailed = false }
}
