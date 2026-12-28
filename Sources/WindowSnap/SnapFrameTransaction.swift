// MIT License
// Copyright (c) 2019-2026 Ryan Hanson
// Based on Spectacle, Copyright (c) 2017 Eric Czarny
// Size-position-size and the bounded across-display retry adapt
// Rectangle/AccessibilityElement.swift:setFrame and WindowManager.swift:execute
// d4b2a8780116243c2f6874b4a858268904efb1e2. See NOTICE.
//
// The checkpoint/revalidation/rollback transaction is winMac-specific.
import CoreGraphics

enum SnapFrameTransaction {
    /// All reads/writes concern the captured AX identity. Keeping the
    /// exact last observed frame prevents a retry/rollback from undoing
    /// a later external move. AX provides no atomic multi-attribute write.
    static func apply(before: CGRect, target: CGRect, adjustSizeFirst: Bool,
                      acrossDisplays: Bool, destinationLimit: CGSize? = nil, authorized: () -> Bool,
                      read: () -> CGRect?, setPosition: (CGPoint) -> Bool,
                      setSize: (CGSize) -> Bool,
                      retryAllowed: (CGRect) -> Bool) -> Bool {
        guard WindowCalculation.valid(before), WindowCalculation.valid(target) else { return false }
        var checkpoint = before
        var ownsCheckpoint = true

        // A read immediately after an AX setter is not proof that every
        // observed field was ours. Accept only the requested attribute's
        // bounded change (or a known cross-display size clamp). Anything
        // else is an externally/ambiguously changed frame: don't retry or
        // roll it back.
        func samePoint(_ a: CGPoint, _ b: CGPoint) -> Bool {
            abs(a.x - b.x) <= 1 && abs(a.y - b.y) <= 1
        }
        func between(_ value: CGFloat, _ old: CGFloat, _ requested: CGFloat) -> Bool {
            value >= min(old, requested) - 1 && value <= max(old, requested) + 1
        }
        func step(_ write: () -> Bool, ownsChange: (CGRect, CGRect) -> Bool) -> Bool? {
            guard ownsCheckpoint, authorized(), read() == checkpoint else {
                ownsCheckpoint = false
                return nil
            }
            let previous = checkpoint
            let success = write()
            guard authorized(), let actual = read(), WindowCalculation.valid(actual),
                  ownsChange(previous, actual) else {
                ownsCheckpoint = false
                return nil
            }
            checkpoint = actual
            return success
        }
        func sizeStep(_ requested: CGSize) -> Bool? {
            step({ setSize(requested) }) { old, actual in
                samePoint(actual.origin, old.origin) &&
                between(actual.width, old.width, requested.width) &&
                between(actual.height, old.height, requested.height)
            }
        }
        func positionStep(_ requested: CGPoint) -> Bool? {
            step({ setPosition(requested) }) { old, actual in
                guard samePoint(actual.origin, old.origin) || samePoint(actual.origin, requested) else { return false }
                if WindowCalculation.sameSize(old.size, actual.size) { return true }
                // macOS may clamp dimensions on crossing to a smaller
                // display. Only the verified destination is eligible and
                // the resize may shrink, not arbitrarily grow dimensions.
                guard acrossDisplays, samePoint(actual.origin, requested),
                      let limit = destinationLimit, limit.width > 0, limit.height > 0 else { return false }
                // A screen clamp may reduce size to its visible limits.
                // A tiny or unrelated shrink is ambiguous, even at the
                // requested origin and on the verified display.
                return actual.width <= old.width + 1 && actual.height <= old.height + 1 &&
                    actual.width >= min(old.width, limit.width) - 1 &&
                    actual.height >= min(old.height, limit.height) - 1 && retryAllowed(actual)
            }
        }
        func sequence(_ rect: CGRect, sizeFirst: Bool) -> Bool {
            if sizeFirst, sizeStep(rect.size) == nil { return false }
            guard let moved = positionStep(rect.origin), moved,
                  let sized = sizeStep(rect.size) else { return false }
            return moved && sized && WindowCalculation.matches(checkpoint, rect)
        }

        if sequence(target, sizeFirst: adjustSizeFirst) {
            return authorized() && read() == checkpoint
        }

        // Source macOS constraints may leave the window on the destination
        // with the wrong size. One immediate retry, only on that same
        // verified destination and unchanged owned checkpoint. Rectangle's
        // additional delayed retry is omitted to avoid overwriting a new
        // drag/app change after returning to the event loop.
        if acrossDisplays, ownsCheckpoint, authorized(), read() == checkpoint,
           retryAllowed(checkpoint), sequence(target, sizeFirst: true) {
            return authorized() && read() == checkpoint
        }

        if ownsCheckpoint, authorized(), read() == checkpoint,
           !WindowCalculation.matches(checkpoint, before) {
            // Do not manufacture restore history even if rollback succeeds.
            _ = sequence(before, sizeFirst: true)
        }
        return false
    }
}
