// MIT License
// Copyright (c) 2021-2026 LinearMouse
// Minimal declarations from Utilities/Codable/ImplicitOptional.swift and
// Utilities/Extensions.swift at 984333200f1c868638a72e83ff186bb56b5aa8ec.
import Foundation

enum Scheme { enum Scrolling {} }

protocol ImplicitInitable {
    init()
}

extension Comparable {
    func clamped(to range: ClosedRange<Self>) -> Self {
        min(max(range.lowerBound, self), range.upperBound)
    }
}

extension Decimal {
    var asTruncatedDouble: Double {
        Double(truncating: self as NSNumber)
    }
}
