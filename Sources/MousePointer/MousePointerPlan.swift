// MIT License
// Copyright (c) 2021-2026 LinearMouse
//
// Adapted from LinearMouse/Device/DeviceManager.swift, Device.swift,
// LinearMouse/Model/Configuration/Scheme/Pointer.swift and
// Modules/PointerKit/Sources/PointerKit/PointerDevice.swift at
// 984333200f1c868638a72e83ff186bb56b5aa8ec.
// Full notice: LICENSES/LinearMouse-MIT.txt.

import Foundation
import CoreFoundation

/// Source formulas and ranges, independent of HID writes.
enum LinearMousePointerMath {
    static let speedRange = 0.0...1.0
    static let accelerationRange = 0.0...40.0
    private static let pointerSpeedRange = 1.0 / 1200 ... 1.0 / 40

    // Device.pointerSpeed(fromPointerResolution:) and
    // Device.pointerResolution(fromPointerSpeed:), with normalized() expanded.
    static func pointerSpeed(fromPointerResolution resolution: Double) -> Double {
        let inverse = 1 / resolution
        return (inverse - pointerSpeedRange.lowerBound) /
            (pointerSpeedRange.upperBound - pointerSpeedRange.lowerBound)
    }

    static func pointerResolution(fromPointerSpeed speed: Double) -> Double {
        1 / (speed * (pointerSpeedRange.upperBound - pointerSpeedRange.lowerBound)
            + pointerSpeedRange.lowerBound)
    }

    static func clamp(_ value: Double, to range: ClosedRange<Double>) -> Double {
        min(max(range.lowerBound, value), range.upperBound)
    }

    static func fixed(_ value: Double) -> NSNumber {
        // Every caller is within the upstream IOFixed domain.
        NSNumber(value: Int32(value * 65_536))
    }
}

/// Only properties this mode needs to change. Every target must have a readable
/// live baseline. Optional unavailable fields are not guessed or written.
enum MousePointerPlan {
    struct Output {
        let target: [MouseProperty: NSNumber]
        /// PointerDevice rewrites the active acceleration after resolution
        /// changes so macOS applies the new resolution.
        let refreshAcceleration: MouseProperty?
        let mode: Mode
    }

    enum Mode: Equatable {
        case linearTracking, unacceleratedFallback, accelerated
    }

    static func make(original: [MouseProperty: NSNumber], accelerationType: String?,
                     speed: Double, trackingSpeed: Double, acceleration: Double,
                     disableAcceleration: Bool) -> Output? {
        guard speed.isFinite, trackingSpeed.isFinite, acceleration.isFinite else { return nil }
        let accelerationProperty: MouseProperty
        // PointerDevice.pointerAccelerationType falls back to a readable
        // HIDPointerAcceleration, then HIDMouseAcceleration if type is missing.
        switch accelerationType {
        case "HIDMouseAcceleration": accelerationProperty = .mouseAcceleration
        case "HIDPointerAcceleration": accelerationProperty = .pointerAcceleration
        case nil:
            accelerationProperty = isFixed(original[.pointerAcceleration]) ? .pointerAcceleration : .mouseAcceleration
        default: return nil // Do not guess when explicitly reported type is unsupported.
        }
        guard isFixed(original[accelerationProperty]) else { return nil }

        let clamp = LinearMousePointerMath.clamp
        let fixed = LinearMousePointerMath.fixed
        let range = LinearMousePointerMath.accelerationRange
        var target: [MouseProperty: NSNumber] = [:]
        if let linear = original[.linear] {
            guard linear.doubleValue.isFinite,
                  linear.doubleValue == 0 || linear.doubleValue == 1 else { return nil }
            target[.linear] = CFGetTypeID(linear) == CFBooleanGetTypeID()
                ? NSNumber(value: disableAcceleration)
                : NSNumber(value: disableAcceleration ? 1 : 0)
        }

        if disableAcceleration {
            if target[.linear] != nil {
                // macOS Sonoma+: the historical acceleration property actually
                // controls tracking speed (upstream range 0...40).
                target[accelerationProperty] = fixed(clamp(trackingSpeed, range))
                return Output(target: target, refreshAcceleration: accelerationProperty, mode: .linearTracking)
            }
            // Legacy API: -1 disables acceleration AND sensitivity. Never
            // pretend the requested tracking speed was applied.
            target[accelerationProperty] = fixed(-1)
            return Output(target: target, refreshAcceleration: accelerationProperty, mode: .unacceleratedFallback)
        }

        guard isFixed(original[.resolution]), let resolution = original[.resolution],
              resolution.int32Value > 0 else { return nil }
        let normalizedSpeed = clamp(speed, LinearMousePointerMath.speedRange)
        let targetResolution = LinearMousePointerMath.pointerResolution(fromPointerSpeed: normalizedSpeed)
        target[.resolution] = fixed(clamp(targetResolution, 10...1995))
        target[accelerationProperty] = fixed(clamp(acceleration, range))
        return Output(target: target, refreshAcceleration: accelerationProperty, mode: .accelerated)
    }

    private static func isFixed(_ value: NSNumber?) -> Bool {
        guard let value, CFGetTypeID(value) != CFBooleanGetTypeID() else { return false }
        return value.doubleValue == Double(value.int32Value)
    }
}
