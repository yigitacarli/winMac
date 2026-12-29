import AppKit
import SwiftUI

/// NSControl owns the actual slider role, value, keyboard/AX adjustment and
/// focus. The custom drawing changes presentation only; all input paths share
/// one quantized setter. No event monitor, posting or private API.
struct FilledValueSlider: NSViewRepresentable {
    let label: String
    @Binding var value: Double
    let range: ClosedRange<Double>
    let step: Double
    let format: PanelValueFormat
    let scale: String
    var sliderScale: FilledSliderScale = .linear
    @Environment(\.isEnabled) private var isEnabled
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func makeNSView(context: Context) -> FilledSliderControl {
        let view = FilledSliderControl()
        configure(view)
        return view
    }

    func updateNSView(_ nsView: FilledSliderControl, context: Context) {
        configure(nsView)
    }

    func sizeThatFits(_ proposal: ProposedViewSize, nsView: FilledSliderControl, context: Context) -> CGSize? {
        CGSize(width: proposal.width ?? 220, height: FilledSliderMetrics.hitHeight)
    }

    private func configure(_ view: FilledSliderControl) {
        view.configure(label: label, value: value, range: range, step: step,
                       format: format, scale: scale, enabled: isEnabled, reduceMotion: reduceMotion,
                       sliderScale: sliderScale, didChange: { value = $0 })
    }
}

@MainActor
final class FilledSliderControl: NSSlider {
    private var step: Double = 0.05
    private var format: PanelValueFormat = .number
    private var reduceMotion = false
    private struct Gesture {
        let startX: CGFloat
        let initial: Double
        var moved = false
    }
    private var gesture: Gesture?
    private var committedValue = 0.0
    private var sliderScale: FilledSliderScale = .linear
    private var pointerFocusRequest = false
    private var keyboardFocusCue = false
    private var feedbackGate = SliderFeedbackGate()
    private var didChange: (Double) -> Void = { _ in }
    // Injectable only through the native control boundary. Tests never
    // execute the physical feedback performer.
    var feedback: () -> Void = {
        NSHapticFeedbackManager.defaultPerformer.perform(.levelChange, performanceTime: .now)
    }
    var clock: () -> TimeInterval = { ProcessInfo.processInfo.systemUptime }

    init() {
        super.init(frame: .zero)
        focusRingType = .none
        isContinuous = true
        numberOfTickMarks = 0
        allowsTickMarkValuesOnly = false
        setAccessibilityElement(true)
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) is unsupported") }

    override var intrinsicContentSize: NSSize {
        NSSize(width: NSView.noIntrinsicMetric, height: FilledSliderMetrics.hitHeight)
    }

    func configure(label: String, value: Double, range: ClosedRange<Double>, step: Double,
                   format: PanelValueFormat, scale: String, enabled: Bool, reduceMotion: Bool,
                   sliderScale: FilledSliderScale = .linear,
                   didChange: @escaping (Double) -> Void) {
        let domainChanged = self.step != step || minValue != range.lowerBound ||
            maxValue != range.upperBound || accessibilityLabel() != label || self.sliderScale != sliderScale
        // Changes from outside the gesture, disabling or replacing the
        // control invalidate the preview rather than committing stale input.
        if domainChanged || !enabled || FilledSliderMetrics.changed(value, from: committedValue, step: step) {
            cancelGesture()
        }
        self.sliderScale = sliderScale
        self.step = step
        self.format = format
        self.reduceMotion = reduceMotion
        self.didChange = didChange
        minValue = range.lowerBound
        maxValue = range.upperBound
        committedValue = value
        if gesture == nil { doubleValue = value }
        let enabledChanged = isEnabled != enabled
        isEnabled = enabled
        if enabledChanged { window?.invalidateCursorRects(for:self) }
        if !enabled { keyboardFocusCue = false }
        toolTip = scale
        setAccessibilityLabel(label)
        setAccessibilityHelp(scale)
        needsDisplay = true
    }

    private var range: ClosedRange<Double> { minValue...maxValue }
    var trackRect: NSRect {
        NSRect(x: bounds.minX + FilledSliderMetrics.horizontalInset,
               y: bounds.midY - FilledSliderMetrics.trackHeight / 2,
               width: max(0, bounds.width - 2 * FilledSliderMetrics.horizontalInset -
                   FilledSliderMetrics.valueWidth - FilledSliderMetrics.valueGap),
               height: FilledSliderMetrics.trackHeight)
    }

    var valueRect: NSRect {
        NSRect(x: bounds.maxX - 2 - FilledSliderMetrics.valueWidth,
               y: bounds.minY, width: FilledSliderMetrics.valueWidth, height: bounds.height)
    }

    override func resetCursorRects() {
        super.resetCursorRects()
        if isEnabled {
            addCursorRect(NSRect(x:trackRect.minX,y:bounds.minY,width:trackRect.width,height:bounds.height),cursor:.resizeLeftRight)
        }
    }

    override func draw(_ dirtyRect: NSRect) {
        let track = trackRect
        guard track.width > 0 else { return }
        effectiveAppearance.performAsCurrentDrawingAppearance {
            let outline = NSBezierPath(roundedRect: track, xRadius: FilledSliderMetrics.radius,
                                       yRadius: FilledSliderMetrics.radius)
            let label = NSColor.labelColor
            let accent = WinMacAccentPalette.color(appearance:effectiveAppearance)
            // Neutral system ink for the inactive track; preserve the
            // semantic accent fill, thumb, focus and all interactions.
            let trackColor=NSColor.labelColor.withAlphaComponent(0.23)
            trackColor.setFill(); outline.fill()
            let fraction=sliderScale.fraction(doubleValue,in:range)
            NSGraphicsContext.saveGraphicsState()
            outline.addClip()
            (isEnabled ? accent : NSColor.secondaryLabelColor.withAlphaComponent(0.5)).setFill()
            NSRect(x:track.minX,y:track.minY,width:track.width*fraction,height:track.height).fill()
            NSGraphicsContext.restoreGraphicsState()
            // A small native-style circular thumb is the visible scrub
            // affordance. The NSControl still uses relative preview/commit.
            let d=FilledSliderMetrics.thumbDiameter
            let center=track.minX+track.width*fraction
            let thumb=NSBezierPath(ovalIn:NSRect(x:center-d/2,y:track.midY-d/2,width:d,height:d))
            (isEnabled ? NSColor.white : NSColor.controlBackgroundColor).setFill(); thumb.fill()
            (isEnabled ? WinMacAccentPalette.readableInk(dark:WinMacAccentPalette.dark(effectiveAppearance)).withAlphaComponent(0.65) : NSColor.tertiaryLabelColor).setStroke()
            thumb.lineWidth=0.7; thumb.stroke()
            let text=format.formatted(doubleValue) as NSString
            let attrs:[NSAttributedString.Key:Any] = [
                .font:NSFont.monospacedDigitSystemFont(ofSize:12,weight:.medium),
                .foregroundColor:isEnabled ? label : NSColor.secondaryLabelColor
            ]
            let size=text.size(withAttributes:attrs)
            text.draw(at:NSPoint(x:valueRect.maxX-size.width,y:valueRect.midY-size.height/2),withAttributes:attrs)
            if isEnabled && keyboardFocusCue && window?.firstResponder === self {
                let cue = NSBezierPath(roundedRect: track.insetBy(dx: -7, dy: -6), xRadius: 6, yRadius: 6)
                WinMacAccentPalette.readableInk(dark:WinMacAccentPalette.dark(effectiveAppearance)).setStroke()
                cue.lineWidth = 1.5
                cue.stroke()
            }
        }
    }

    override func becomeFirstResponder() -> Bool {
        let accepted = super.becomeFirstResponder()
        if accepted { keyboardFocusCue = !pointerFocusRequest; needsDisplay = true }
        return accepted
    }

    override func resignFirstResponder() -> Bool {
        let accepted = super.resignFirstResponder()
        if accepted { cancelGesture(); keyboardFocusCue = false; needsDisplay = true }
        return accepted
    }

    override func viewWillMove(toWindow newWindow: NSWindow?) {
        if let window {
            NotificationCenter.default.removeObserver(self, name: NSWindow.didResignKeyNotification, object: window)
            NotificationCenter.default.removeObserver(self, name: NSWindow.willCloseNotification, object: window)
        }
        cancelGesture()
        super.viewWillMove(toWindow: newWindow)
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        guard let window else { cancelGesture(); return }
        // Popovers can retain their hosting view across close/reopen.
        // Cancel pending preview on window deactivation even if this
        // particular first responder and view are retained.
        NotificationCenter.default.addObserver(self, selector: #selector(windowDeactivated(_:)),
            name: NSWindow.didResignKeyNotification, object: window)
        NotificationCenter.default.addObserver(self, selector: #selector(windowDeactivated(_:)),
            name: NSWindow.willCloseNotification, object: window)
    }

    @objc private func windowDeactivated(_ notification: Notification) { cancelGesture() }

    override func mouseDown(with event: NSEvent) {
        let x = convert(event.locationInWindow, from:nil).x
        guard isEnabled, x >= trackRect.minX-FilledSliderMetrics.thumbDiameter/2, x <= trackRect.maxX+FilledSliderMetrics.thumbDiameter/2 else { return }
        pointerFocusRequest = true
        window?.makeFirstResponder(self)
        pointerFocusRequest = false
        keyboardFocusCue = false
        cancelGesture()
        gesture = Gesture(startX: convert(event.locationInWindow, from: nil).x, initial: committedValue)
        feedbackGate.beginPointerGesture()
        needsDisplay = true
        // No absolute jump and no live HID work while holding the pointer.
    }

    override func mouseDragged(with event: NSEvent) {
        guard gesture != nil, isEnabled else { return }
        updatePreview(at: convert(event.locationInWindow, from: nil).x)
    }

    override func mouseUp(with event: NSEvent) {
        guard let active = gesture, isEnabled else { cancelGesture(); return }
        let x = convert(event.locationInWindow, from: nil).x
        updatePreview(at: x)
        if gesture?.moved == false, trackRect.width > 0 {
            // A simple click advances at most one quantized step toward the
            // clicked side, after release. Clicking at the fill boundary is
            // a no-op, not a sensitivity reconfiguration.
            let fillX = trackRect.minX + trackRect.width * sliderScale.fraction(active.initial, in: range)
            if abs(x - fillX) >= 3 { preview(active.initial + (x > fillX ? step : -step)) }
        }
        let next = doubleValue
        gesture = nil
        _ = commit(next)
    }

    private func updatePreview(at x: CGFloat) {
        guard var active = gesture, trackRect.width > 0 else { return }
        let dx = Double(x - active.startX)
        guard active.moved || abs(dx) >= 3 else { return }
        active.moved = true
        gesture = active
        // The first three points are the activation threshold, not a jump.
        let travel = dx.sign == .minus ? min(0, dx + 3) : max(0, dx - 3)
        preview(active.initial + sliderScale.scrubDelta(points: travel, width: Double(trackRect.width),
                                                       range: range, step: step))
    }

    private func preview(_ raw: Double) {
        guard isEnabled, raw.isFinite else { return }
        let next = PanelSliderValue.quantized(raw, range: range, step: step)
        guard FilledSliderMetrics.changed(next, from: doubleValue, step: step) else { return }
        doubleValue = next
        needsDisplay = true
        if feedbackGate.shouldPlay(pointer: true, changed: true, enabled: isEnabled,
                                   reduceMotion: reduceMotion, now: clock(), value: next,
                                   range: range, step: step) {
            feedback()
        }
    }

    private func cancelGesture() {
        guard gesture != nil else { return }
        gesture = nil
        doubleValue = committedValue
        needsDisplay = true
    }

    override func keyDown(with event: NSEvent) {
        // Only unmodified arrows affect a slider. Forward all other keys
        // instead of NSSlider's default handling, which could mutate its
        // local value independently of the binding (Home/End/Page keys).
        let semanticModifiers: NSEvent.ModifierFlags = [.command, .control, .option, .shift]
        guard isEnabled, event.modifierFlags.intersection(semanticModifiers).isEmpty else {
            nextResponder?.keyDown(with: event)
            return
        }
        let direction: Double
        switch event.keyCode {
        case 123, 125: direction = -1 // left/down
        case 124, 126: direction = 1 // right/up
        default:
            if event.keyCode == 53 { cancelGesture() }
            nextResponder?.keyDown(with: event)
            return
        }
        keyboardFocusCue = true
        needsDisplay = true
        _ = adjust(direction)
    }

    private func adjust(_ direction: Double) -> Bool {
        cancelGesture()
        return commit(committedValue + direction * step)
    }

    @discardableResult
    private func commit(_ raw: Double) -> Bool {
        guard isEnabled, raw.isFinite else { return false }
        let next = PanelSliderValue.quantized(raw, range: range, step: step)
        guard FilledSliderMetrics.changed(next, from: committedValue, step: step) else {
            doubleValue = committedValue
            return false
        }
        committedValue = next
        doubleValue = next
        needsDisplay = true
        didChange(next)
        NSAccessibility.post(element: self, notification: .valueChanged)
        return true
    }

    override func accessibilityRole() -> NSAccessibility.Role? { .slider }
    // NSSlider's default thumb accessibility child is not present in this
    // filled-bar presentation. The slider itself owns label/value/actions.
    override func accessibilityChildren() -> [Any]? { [] }
    override func accessibilityValue() -> Any? { NSNumber(value: doubleValue) }
    override func accessibilityValueDescription() -> String? { format.accessibilityValue(doubleValue) }
    override func accessibilityMinValue() -> Any? { NSNumber(value: minValue) }
    override func accessibilityMaxValue() -> Any? { NSNumber(value: maxValue) }
    override func isAccessibilityEnabled() -> Bool { isEnabled }
    override func setAccessibilityValue(_ accessibilityValue: Any?) {
        guard let number = accessibilityValue as? NSNumber else { return }
        cancelGesture()
        _ = commit(number.doubleValue)
    }
    override func accessibilityPerformIncrement() -> Bool { adjust(1) }
    override func accessibilityPerformDecrement() -> Bool { adjust(-1) }
}
