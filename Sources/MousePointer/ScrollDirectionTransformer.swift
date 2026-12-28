// MIT License
// Copyright (c) 2021-2026 LinearMouse
//
// Vertical component/field order adapted from
// LinearMouse/EventTransformer/ReverseScrollingTransformer.swift and
// LinearMouse/EventView/ScrollWheelEventView.swift (negate/transform),
// at 984333200f1c868638a72e83ff186bb56b5aa8ec.
// Full notice: LICENSES/LinearMouse-MIT.txt.

import CoreGraphics

/// Reversing a verified physical wheel in place does not need a synthetic
/// target. Native Quartz routing/metadata remain intact. This is the
/// raw native field transformation when smoothing cannot prove a destination.
enum ScrollDirectionTransformer {
    @discardableResult
    static func reverseVertical(_ event: CGEvent) -> Bool {
        guard let apply = prepareReversal(event) else { return false }
        apply()
        return true
    }

    static func prepareReversal(_ event: CGEvent) -> (() -> Void)? {
        guard let snapshot = ScrollEventSnapshot(event), !snapshot.generatedByWinMac,
              !snapshot.hasModifiers, !snapshot.hasPhase, !snapshot.hasMomentum,
              !snapshot.hasOtherAxes else { return nil }
        let line = event.getIntegerValueField(.scrollWheelEventDeltaAxis1)
        let point = event.getDoubleValueField(.scrollWheelEventPointDeltaAxis1)
        let fixed = event.getDoubleValueField(.scrollWheelEventFixedPtDeltaAxis1)
        // Quartz stores line as signed Int16, fixed as signed 16.16
        // and point as signed Int32 (verified on synthetic local events).
        // Their most-negative value has no positive counterpart. Never
        // partially mutate, wrap or saturate an unrepresentable input.
        let fixedLimit = Double(Int32.max) / 65_536
        guard (-Int64(Int16.max)...Int64(Int16.max)).contains(line),
              point.isFinite, abs(point) <= Double(Int32.max),
              fixed.isFinite, abs(fixed) <= fixedLimit,
              line != 0 || point != 0 || fixed != 0 else { return nil }
        // Writing line first matters: Quartz can rewrite the other vertical
        // fields as a side effect. Each original component is negated once.
        return {
            event.setIntegerValueField(.scrollWheelEventDeltaAxis1, value: -line)
            event.setDoubleValueField(.scrollWheelEventFixedPtDeltaAxis1, value: -fixed)
            event.setDoubleValueField(.scrollWheelEventPointDeltaAxis1, value: -point)
        }
    }

    /// LinearMouse's ScrollWheelEventView scales the four original
    /// channels independently, with normalized non-zero integral lines.
    /// The smoothing-only pixels-per-notch conversion must never enter
    /// this raw path. Keep the original continuous/discrete Quartz mode.
    static func prepareScale(_ event:CGEvent,factor:Double)->(() -> Void)? {
        guard factor.isFinite,factor != 0,let snapshot=ScrollEventSnapshot(event),
              !snapshot.generatedByWinMac,!snapshot.hasModifiers,!snapshot.hasPhase,
              !snapshot.hasMomentum,!snapshot.hasOtherAxes else { return nil }
        let line=event.getIntegerValueField(.scrollWheelEventDeltaAxis1)
        let point=event.getDoubleValueField(.scrollWheelEventPointDeltaAxis1)
        let fixed=event.getDoubleValueField(.scrollWheelEventFixedPtDeltaAxis1)
        let continuous=event.getIntegerValueField(.scrollWheelEventIsContinuous)
        guard line != 0 || point != 0 || fixed != 0 else { return nil }
        let scaledLine=Double(line)*factor
        let normalizedLine=scaledLine == 0 ? 0 : (scaledLine < 0 ? -1.0:1.0)*max(1,abs(scaledLine).rounded())
        let scaledPoint=point*factor,scaledFixed=fixed*factor
        let fixedMin=Double(Int32.min)/65_536,fixedMax=Double(Int32.max)/65_536
        guard normalizedLine.isFinite,normalizedLine>=Double(Int16.min),normalizedLine<=Double(Int16.max),
              scaledPoint.isFinite,scaledPoint>=Double(Int32.min),scaledPoint<=Double(Int32.max),
              scaledFixed.isFinite,scaledFixed>=fixedMin,scaledFixed<=fixedMax else { return nil }
        return {
            // Line writes can change the fixed/point channels; restore the
            // exact native mode before line and write each original scaled
            // channel once. No synthesized event or routing changes.
            event.setIntegerValueField(.scrollWheelEventIsContinuous,value:continuous)
            event.setIntegerValueField(.scrollWheelEventDeltaAxis1,value:Int64(normalizedLine))
            event.setDoubleValueField(.scrollWheelEventFixedPtDeltaAxis1,value:scaledFixed)
            event.setDoubleValueField(.scrollWheelEventPointDeltaAxis1,value:scaledPoint)
        }
    }
}
