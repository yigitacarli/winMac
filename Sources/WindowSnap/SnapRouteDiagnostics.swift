import CoreGraphics
import Foundation
import OSLog

/// Opt-in only, no persistent setting. Fixed vocabulary and bounded in-memory
/// counters; never record user window titles/IDs, pointer coordinates, app
/// names, keys, timing details or per-event traces.
@MainActor
enum SnapRouteDiagnostics {
    enum Stage: String, CaseIterable {
        case staleTicket, staleContext, noScreen, featureDisabled, ownWindow
        case windowListMissing, noTopmostCandidate, candidateIdentityUnavailable, eventIDMismatch, seedIdentityMismatch
        case clickHitUnavailable, ancestorUnavailable, ancestorWrongPID, ancestorBoundary, frameUnavailable
        case nativeIDMismatch, nativeIDUnavailable, finalListUnavailable, finalIdentityMismatch, geometryMismatch, budgetExpired
        case captureResolved, seedRetry, seedRejected, stateUnavailable, unsuitableState, contextChanged
        case retryMiss, retryIdentityMismatch, retryMotionMismatch, retryResolved, noCapturedWindow
        case dragReadFailure, dragResize, focusMismatch, movementNotEstablished, restoreFailed
        case edgeAbsent, targetRejected, previewPlan, dropRejected, dropScheduled, delayedDropRejected
        case topPhysical, topVisibleBand, topCorner, outsideDisplay, topClampMotion
        case releaseNoCapture, releaseContextChanged, releaseReadFailure, releaseSizeMismatch, releaseMovementMissing
        case releasePlanMissing, releasePlanMismatch, releasePreviewCleared, releaseFocusMismatch, releaseTargetRejected
        case postReleaseFocusMismatch, postReleaseReadFailure, postReleaseFrameChanged, postReleasePlanChanged
        case writeUnauthorized, writeAlreadyTarget, writeFailed, writeVerified
    }
    private struct Gesture {
        var down = 0, drag = 0, up = 0, routedDown = 0, routedDrag = 0, routedUp = 0
        var reasons:Set<Stage> = []
    }
    static let isActive = ProcessInfo.processInfo.arguments.contains("--snap-route-diagnostics")
    private static let log = Logger(subsystem: "com.winmac.app", category: "SnapRoute")
    private static var gesture: Gesture?
    private static var sequence: UInt64 = 0
    private static var lastLog: TimeInterval = -1_000
    static func received(_ event: CGEventType) {
        guard isActive else { return }
        switch event {
        case .leftMouseDown:
            finish()
            sequence &+= 1
            gesture = Gesture(down:1)
        case .leftMouseDragged:
            if gesture == nil { sequence &+= 1; gesture = Gesture() }
            let old = gesture?.drag ?? 0
            gesture?.drag = min(10000,old+1)
        case .leftMouseUp:
            guard gesture != nil else { return }
            gesture?.up = 1
            let ticket=sequence
            DispatchQueue.main.asyncAfter(deadline:.now()+0.25) {
                guard ticket == sequence else { return }
                finish()
            }
        default: break
        }
    }
    static func routed(_ event:CGEventType) {
        guard isActive,let g=gesture else { return }
        switch event {
        case .leftMouseDown: gesture?.routedDown = 1
        case .leftMouseDragged: gesture?.routedDrag = min(10000,g.routedDrag+1)
        case .leftMouseUp: gesture?.routedUp = 1
        default: break
        }
    }
    static func mark(_ stage: Stage) {
        guard isActive else { return }
        gesture?.reasons.insert(stage)
    }
    private static func finish() {
        defer { gesture = nil }
        guard let g = gesture, g.drag > 0 else { return } // no ordinary click logging
        let now = ProcessInfo.processInfo.systemUptime
        guard now - lastLog >= 1 else { return }
        lastLog=now
        let reasonText = Stage.allCases.filter { g.reasons.contains($0) }.map(\.rawValue).joined(separator:",")
        log.debug("drag diagnostic down=\(g.down,privacy:.public) drag=\(g.drag,privacy:.public) up=\(g.up,privacy:.public) routed=\(g.routedDown,privacy:.public)/\(g.routedDrag,privacy:.public)/\(g.routedUp,privacy:.public) reasons=\(reasonText,privacy:.public)")
    }
}
