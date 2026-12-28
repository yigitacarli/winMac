// MIT License
// Copyright (c) 2021-2026 LinearMouse
//
// Synthetic pixel field order adapted from SmoothedScrollingTransformer.swift
// (SmoothedScrollEventDelivery.setSyntheticVerticalOutput), 984333200f1c868638a72e83ff186bb56b5aa8ec.
// Full notice: LICENSES/LinearMouse-MIT.txt.

import CoreGraphics

/// Creates but never posts events. Delivery belongs to the platform adapter.
enum ScrollEventFactory {
    static func make(verticalDelta: Int) -> CGEvent? {
        guard verticalDelta != 0, (-32767...32767).contains(verticalDelta), let amount = Int32(exactly: verticalDelta),
              let source = CGEventSource(stateID: .privateState),
              let event = CGEvent(scrollWheelEvent2Source: source, units: .pixel,
                                  wheelCount: 1, wheel1: amount, wheel2: 0, wheel3: 0) else { return nil }
        // Match upstream synthetic pixel output fields so AppKit and Quartz
        // consumers see the same vertical movement. Do not create extra
        // gesture/phase events or synthetic input on other axes.
        event.setIntegerValueField(.scrollWheelEventIsContinuous, value: 1)
        // The line setter also rewrites point/fixed fields; write it first,
        // as upstream SmoothedScrollEventDelivery does.
        event.setIntegerValueField(.scrollWheelEventDeltaAxis1, value: Int64(amount) / 12)
        event.setDoubleValueField(.scrollWheelEventPointDeltaAxis1, value: Double(amount))
        event.setDoubleValueField(.scrollWheelEventFixedPtDeltaAxis1, value: Double(amount))
        event.flags = []
        event.setIntegerValueField(.eventSourceUserData, value: ScrollEventSnapshot.generatedMarker)
        return event
    }
}
