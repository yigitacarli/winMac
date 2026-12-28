// MIT License
// Copyright (c) 2021-2026 LinearMouse
//
// Vertical line/pixel conversion adapted from SmoothedScrollingTransformer.swift
// (SmoothedScrollEventDelivery.deltaYInPixels) at 984333200f1c868638a72e83ff186bb56b5aa8ec.
// Full notice: LICENSES/LinearMouse-MIT.txt.
//
// Source verification is exclusively the separate CGEvent→IOHIDEvent sender
// adapter. The undocumented field 87 is not read.
import CoreGraphics

struct ScrollEventSnapshot: Sendable {
    static let generatedMarker: Int64 = 0x574D5343524F4C4C
    let verticalDelta: Int64
    let verticalDistance: Double
    let targetProcessID: Int64
    let hasOtherAxes: Bool
    let hasModifiers: Bool
    let hasPhase: Bool
    let hasMomentum: Bool
    let generatedByWinMac: Bool

    init?(_ event: CGEvent) {
        guard event.type == .scrollWheel else { return nil }
        verticalDelta = event.getIntegerValueField(.scrollWheelEventPointDeltaAxis1)
        let line = event.getIntegerValueField(.scrollWheelEventDeltaAxis1)
        let fixed = event.getDoubleValueField(.scrollWheelEventFixedPtDeltaAxis1)
        let point = event.getDoubleValueField(.scrollWheelEventPointDeltaAxis1)
        let continuous = event.getIntegerValueField(.scrollWheelEventIsContinuous) != 0
        let inputLineStepInPoints = 36.0
        if continuous {
            // Quartz's native pixel event may carry a line-equivalent fixed
            // field (e.g. points 20, fixed 2). Prefer actual point distance
            // before falling back to fixed-point, keeping fractional input.
            verticalDistance = point != 0 ? point : (fixed != 0 ? fixed : Double(line) * inputLineStepInPoints)
        } else if line != 0 {
            verticalDistance = Double(line) * inputLineStepInPoints
        } else if point != 0 {
            verticalDistance = point * inputLineStepInPoints
        } else {
            verticalDistance = fixed * inputLineStepInPoints * 10
        }
        targetProcessID = event.getIntegerValueField(.eventTargetUnixProcessID)
        hasOtherAxes = event.getDoubleValueField(.scrollWheelEventPointDeltaAxis2) != 0 ||
                       event.getDoubleValueField(.scrollWheelEventPointDeltaAxis3) != 0 ||
                       event.getIntegerValueField(.scrollWheelEventDeltaAxis2) != 0 ||
                       event.getIntegerValueField(.scrollWheelEventDeltaAxis3) != 0 ||
                       event.getDoubleValueField(.scrollWheelEventFixedPtDeltaAxis2) != 0 ||
                       event.getDoubleValueField(.scrollWheelEventFixedPtDeltaAxis3) != 0
        let modifiers: CGEventFlags = [.maskShift, .maskControl, .maskAlternate, .maskCommand, .maskSecondaryFn]
        hasModifiers = !event.flags.intersection(modifiers).isEmpty
        hasPhase = event.getIntegerValueField(.scrollWheelEventScrollPhase) != 0
        hasMomentum = event.getIntegerValueField(.scrollWheelEventMomentumPhase) != 0
        generatedByWinMac = event.getIntegerValueField(.eventSourceUserData) == Self.generatedMarker
    }
}
