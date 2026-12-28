/// Conservative filtering after a source has been independently identified.
struct ScrollEligibility {
    let sourceServiceID: UInt64?
    let selection: MouseDeviceSelection
    let hasModifiers: Bool
    let hasPhase: Bool
    let hasMomentum: Bool
    let generatedByWinMac: Bool
    var hasOtherAxes: Bool = false

    var mayTransform: Bool {
        guard !hasModifiers, !hasPhase, !hasMomentum, !generatedByWinMac, !hasOtherAxes,
              let sourceServiceID else { return false }
        return selection.contains(sourceServiceID)
    }
}
