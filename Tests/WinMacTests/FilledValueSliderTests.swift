import AppKit
import SwiftUI
import XCTest
@testable import WinMac

final class FilledValueSliderTests: XCTestCase {
    func testRailUsesEqualHitLanesAndBoundedSinglePlate() {
        let offsets = PanelTab.allCases.map(PanelRailMetrics.plateOffset)
        XCTAssertEqual(offsets, [15.5, 75.5, 135.5, 195.5, 255.5, 315.5])
        XCTAssertEqual(PanelRailMetrics.laneWidth * 6, 360)
        XCTAssertLessThanOrEqual(offsets.last! + PanelRailMetrics.plateWidth, 360)
        XCTAssertEqual(PanelRailMetrics.width, 388)
        XCTAssertEqual(PanelRailMetrics.selectionDuration, 0.19)
        XCTAssertGreaterThanOrEqual(FilledSliderMetrics.hitHeight, 26)
        XCTAssertEqual(FilledSliderMetrics.trackHeight, 6)
    }

    @MainActor
    func testSelectionColorKeepsAccentButMeetsLabelContrastAgainstPanelSurface() {
        let accents = [
            NSColor(srgbRed: 0.04, green: 0.38, blue: 1, alpha: 1),
            NSColor(srgbRed: 0.9, green: 0.8, blue: 0.2, alpha: 1),
            NSColor(srgbRed: 0.2, green: 0.3, blue: 0.3, alpha: 1)
        ]
        for dark in [false, true] {
            let plate = NSColor(white:dark ? 0.192:0.94,alpha:1)
            let primary = dark ? NSColor.white : .black
            for accent in accents {
                let color = PanelRailPalette.readableAccent(accent, primary: primary, dark: dark)
                XCTAssertGreaterThanOrEqual(PanelRailPalette.contrast(color, plate), 4.5)
            }
            XCTAssertGreaterThanOrEqual(PanelRailPalette.contrast(
                PanelRailPalette.selectedIcon(dark: dark, highContrast: false), plate), 3.0)
        }
    }

    @MainActor func testLemonAccentSeparatesBrightFillFromReadableInk() {
        let expected=[242.0,227.0,60.0]
        for dark in [false,true] {
            let accent=WinMacAccentPalette.color(dark:dark).usingColorSpace(.sRGB)!
            for (actual,target) in zip([accent.redComponent,accent.greenComponent,accent.blueComponent],expected) {
                XCTAssertEqual(Double(actual)*255,target,accuracy:0.01)
            }
            let neutral=NSColor(white:dark ? 0.192:0.94,alpha:1)
            let ink=WinMacAccentPalette.readableInk(dark:dark)
            XCTAssertGreaterThanOrEqual(PanelRailPalette.contrast(ink,neutral),4.5)
            XCTAssertGreaterThanOrEqual(PanelRailPalette.contrast(accent,WinMacAccentPalette.prominentInk(dark:dark)),4.5)
            XCTAssertGreaterThanOrEqual(PanelRailPalette.contrast(WinMacAccentPalette.prominentColor(dark:dark),
                                                                WinMacAccentPalette.prominentInk(dark:dark)),4.5)
            let selected=PanelRailPalette.selectedIcon(dark:dark,highContrast:false).usingColorSpace(.sRGB)!
            XCTAssertGreaterThanOrEqual(PanelRailPalette.contrast(selected,neutral),4.5)
            if !dark { XCTAssertGreaterThanOrEqual(PanelRailPalette.contrast(accent,ink),4.5) }
        }
    }

    func testRailFocusSeparatesPointerReopenAndKeyboardFocus() {
        XCTAssertTrue(PanelInputOrigin.isPointer(.leftMouseUp))
        XCTAssertFalse(PanelInputOrigin.isPointer(.keyDown))
        XCTAssertFalse(PanelInputOrigin.isPointer(nil))
        var focus = PanelRailFocus()
        focus.quietFocus(.mouse)
        focus.focusChanged(to: .mouse)
        XCTAssertFalse(focus.keyboardCue, "Opening selects focus without pointer decoration")
        focus.focusChanged(to: .snap)
        XCTAssertTrue(focus.keyboardCue, "Tab focus is visible")
        focus.quietFocus(.keyboard)
        focus.focusChanged(to: .keyboard)
        XCTAssertFalse(focus.keyboardCue, "Pointer or AX selection has no extra outline")
        focus.keyboardInteraction()
        XCTAssertTrue(focus.keyboardCue, "Arrow or Space/Return displays one focus indication")
        focus.focusChanged(to: .general)
        XCTAssertTrue(focus.keyboardCue)
        focus.focusChanged(to: nil)
        XCTAssertFalse(focus.keyboardCue)
        // Pointer action on an already-focused button may be followed by
        // SwiftUI's delayed onChange for the same focus target.
        focus.quietFocus(.general)
        focus.focusChanged(to: .general)
        XCTAssertFalse(focus.keyboardCue)
        focus.quietFocus(.general) // no onChange when focus didn't move
        focus.focusChanged(to: .mouse)
        XCTAssertTrue(focus.keyboardCue)
    }

    /// Hidden window object only: no ordering, showing or global UI input.
    /// Verify the one native layer animates x and retargets without y motion.
    @MainActor
    func testSelectionLayerRetargetsOneHorizontalAnimationAndReduceMotion() throws {
        let view = SlidingSelectionView()
        let frame = NSRect(x: 0, y: 0, width: 360, height: 62)
        let window = NSWindow(contentRect: frame, styleMask: .borderless, backing: .buffered, defer: true)
        window.contentView = view
        view.frame = frame
        XCTAssertFalse(window.isVisible)
        XCTAssertNil(view.hitTest(NSPoint(x: 36, y: 31)))
        XCTAssertFalse(view.isAccessibilityElement())
        view.configure(tab: .mouse, reduceMotion: false)
        XCTAssertEqual(view.plateCenter.x, 30)
        XCTAssertEqual(view.plateCenter.y, 1.5)
        XCTAssertNil(view.horizontalAnimation)
        view.configure(tab: .snap, reduceMotion: false)
        let first = try XCTUnwrap(view.horizontalAnimation)
        XCTAssertEqual(first.keyPath, "position.x")
        XCTAssertEqual((first.fromValue as? NSNumber)?.doubleValue, 30)
        XCTAssertEqual((first.toValue as? NSNumber)?.doubleValue, 90)
        XCTAssertEqual(first.duration, 0.19)
        view.configure(tab: .mouse, reduceMotion: false)
        if let returning = view.horizontalAnimation {
            XCTAssertEqual((returning.toValue as? NSNumber)?.doubleValue, 30)
        }
        XCTAssertEqual(view.plateCenter.x, 30)
        view.configure(tab: .general, reduceMotion: false)
        let second = try XCTUnwrap(view.horizontalAnimation)
        XCTAssertEqual(second.keyPath, "position.x")
        XCTAssertEqual((second.toValue as? NSNumber)?.doubleValue, 330)
        XCTAssertEqual(view.plateCenter.y, 1.5)
        XCTAssertEqual(view.plateCenter.x, 330)
        // A resize cannot change x target or introduce a vertical animation.
        view.frame.size.height = 80
        view.layoutSubtreeIfNeeded()
        XCTAssertEqual(view.plateCenter.x, 330)
        XCTAssertEqual(view.horizontalAnimation?.keyPath, "position.x")
        view.configure(tab: .keyboard, reduceMotion: true)
        XCTAssertNil(view.horizontalAnimation)
        XCTAssertEqual(view.plateCenter.x, 210)
        XCTAssertFalse(window.isVisible)
        window.contentView = nil
    }

    func testDomainFillAndRoundedInputKeepRealRanges() {
        XCTAssertEqual(FilledSliderMetrics.fraction(0, in: 0...40), 0)
        XCTAssertEqual(FilledSliderMetrics.fraction(20, in: 0...40), 0.5)
        XCTAssertEqual(FilledSliderMetrics.fraction(40, in: 0...40), 1)
        XCTAssertEqual(FilledSliderMetrics.fraction(0.25, in: 0.25...3), 0)
        XCTAssertEqual(FilledSliderMetrics.fraction(3, in: 0.25...3), 1)
        XCTAssertEqual(FilledSliderMetrics.value(at: -1, in: 0.25...3, step: 0.05), 0.25)
        XCTAssertEqual(FilledSliderMetrics.value(at: 0.5, in: 0...40, step: 0.05), 20)
        XCTAssertEqual(FilledSliderMetrics.value(at: 1.1, in: 0...1, step: 0.01), 1)
        XCTAssertFalse(FilledSliderMetrics.changed(0.30000000000000004, from: 0.3, step: 0.05))
        XCTAssertTrue(FilledSliderMetrics.changed(0.35, from: 0.3, step: 0.05))
    }

    func testHapticGateOnlyDistinctEnabledPointerInputAndRateLimit() {
        var gate = SliderFeedbackGate()
        func play(_ value: Double, _ time: Double, pointer: Bool = true, changed: Bool = true,
                  enabled: Bool = true, reduceMotion: Bool = false) -> Bool {
            gate.shouldPlay(pointer: pointer, changed: changed, enabled: enabled,
                            reduceMotion: reduceMotion, now: time, value: value, range: 0...40, step: 0.05)
        }
        XCTAssertFalse(play(1, 1, pointer: false))
        XCTAssertFalse(play(1, 1, changed: false))
        XCTAssertFalse(play(1, 1, enabled: false))
        XCTAssertFalse(play(1, 1, reduceMotion: true))
        XCTAssertTrue(play(1, 1))
        XCTAssertFalse(play(2, 1.04))
        XCTAssertFalse(play(1.01, 1.08), "Sub-step changes are quiet")
        XCTAssertTrue(play(1.05, 1.08))
        XCTAssertTrue(play(0, 1.16), "Endpoint is a meaningful detent")
        gate.beginPointerGesture()
        XCTAssertFalse(play(0.05, 1.17), "Rapid repeated clicks still respect the time limit")
        XCTAssertTrue(play(0.1, 1.24), "New user gesture can start a feedback sequence")
    }

    @MainActor
    func testNativeSliderSemanticValueAndAXStepsDoNotPlayFeedback() throws {
        let slider = FilledSliderControl()
        var writes = [Double]()
        var played = 0
        slider.feedback = { played += 1 }
        slider.configure(label: "Kaydırma hızı", value: 1, range: 0.25...3, step: 0.05,
                         format: .multiplier, scale: "0,25 kat yavaş, 3 kat hızlı", enabled: true,
                         reduceMotion: false, didChange: { writes.append($0) })
        XCTAssertEqual(slider.accessibilityRole(), .slider)
        XCTAssertTrue(slider.isAccessibilityElement())
        XCTAssertEqual(slider.accessibilityLabel(), "Kaydırma hızı")
        XCTAssertEqual(slider.accessibilityValue() as? Double, 1)
        XCTAssertEqual(slider.accessibilityMinValue() as? Double, 0.25)
        XCTAssertEqual(slider.accessibilityMaxValue() as? Double, 3)
        XCTAssertEqual(slider.accessibilityValueDescription(), PanelValueFormat.multiplier.accessibilityValue(1))
        XCTAssertEqual(slider.accessibilityHelp(), "0,25 kat yavaş, 3 kat hızlı")
        XCTAssertTrue(slider.isAccessibilityEnabled())
        XCTAssertTrue(slider.acceptsFirstResponder)
        XCTAssertTrue(slider.accessibilityChildren()?.isEmpty ?? true)
        XCTAssertTrue(slider.accessibilityPerformIncrement())
        XCTAssertEqual(slider.doubleValue, 1.05, accuracy: 0.000001)
        XCTAssertTrue(slider.accessibilityPerformDecrement())
        XCTAssertEqual(slider.doubleValue, 1, accuracy: 0.000001)
        slider.setAccessibilityValue(NSNumber(value: 2.03))
        XCTAssertEqual(slider.doubleValue, 2.05, accuracy: 0.000001)
        XCTAssertEqual(writes.count, 3)
        XCTAssertEqual(played, 0)
        slider.setAccessibilityValue(NSNumber(value: Double.nan))
        XCTAssertEqual(writes.count, 3)
        slider.configure(label: "Kaydırma hızı", value: 2, range: 0.25...3, step: 0.05,
                         format: .multiplier, scale: "0,25 kat yavaş, 3 kat hızlı", enabled: false,
                         reduceMotion: false, didChange: { writes.append($0) })
        XCTAssertFalse(slider.isAccessibilityEnabled())
        XCTAssertFalse(slider.accessibilityPerformIncrement())
        XCTAssertFalse(slider.accessibilityPerformDecrement())
        slider.setAccessibilityValue(NSNumber(value: 3))
        XCTAssertEqual(slider.doubleValue, 2)
        XCTAssertEqual(writes.count, 3, "Programmatic sync and disabled AX must not write")
        XCTAssertEqual(played, 0)
    }

    @MainActor
    func testNativePointerAndArrowShareOneQuantizedSetter() throws {
        final class KeyReceiver: NSResponder {
            var forwarded: [UInt16] = []
            override func keyDown(with event: NSEvent) { forwarded.append(event.keyCode) }
        }
        let slider = FilledSliderControl()
        let receiver = KeyReceiver()
        slider.nextResponder = receiver
        slider.frame = NSRect(x: 0, y: 0, width: 204, height: 29)
        var writes = [Double]()
        var played = 0
        var time = 1.0
        slider.feedback = { played += 1 }
        slider.clock = { time }
        func configure(value: Double, enabled: Bool = true, reduceMotion: Bool = false) {
            slider.configure(label: "İmleç hızı", value: value, range: 0...40, step: 0.05,
                             format: .number, scale: "0 yavaş, 40 hızlı", enabled: enabled,
                             reduceMotion: reduceMotion, didChange: { writes.append($0) })
        }
        func pointer(_ type: NSEvent.EventType, fraction: Double) throws -> NSEvent {
            try XCTUnwrap(NSEvent.mouseEvent(with: type,
                location: NSPoint(x: slider.trackRect.minX + fraction * slider.trackRect.width, y: slider.bounds.midY),
                modifierFlags: [], timestamp: time, windowNumber: 0, context: nil,
                eventNumber: 1, clickCount: 1, pressure: 0.5))
        }
        func arrow(_ code: UInt16, modifiers: NSEvent.ModifierFlags = [], repeatKey: Bool = false) throws -> NSEvent {
            try XCTUnwrap(NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: modifiers,
                timestamp: time, windowNumber: 0, context: nil, characters: "", charactersIgnoringModifiers: "",
                isARepeat: repeatKey, keyCode: code))
        }
        // A midpoint click when speed is 1.15 can no longer become 20.
        configure(value: 1.15)
        slider.mouseDown(with: try pointer(.leftMouseDown, fraction: 0.5))
        XCTAssertEqual(slider.doubleValue, 1.15, accuracy: 0.000001)
        XCTAssertTrue(writes.isEmpty)
        XCTAssertEqual(played, 0)
        slider.mouseUp(with: try pointer(.leftMouseUp, fraction: 0.5))
        XCTAssertEqual(slider.doubleValue, 1.20, accuracy: 0.000001)
        XCTAssertEqual(writes.count, 1)
        XCTAssertEqual(played, 1)

        // A linear slider previews a relative drag, then commits exactly once.
        time = 1.1
        configure(value: 20)
        slider.mouseDown(with: try pointer(.leftMouseDown, fraction: 0.5))
        slider.mouseDragged(with: try pointer(.leftMouseDragged, fraction: 0.505))
        XCTAssertEqual(slider.doubleValue, 20, accuracy: 0.000001)
        slider.mouseDragged(with: try pointer(.leftMouseDragged, fraction: 0.75))
        XCTAssertEqual(slider.doubleValue, 29.05, accuracy: 0.000001)
        XCTAssertEqual(writes.count, 1)
        time = 1.2
        slider.mouseDragged(with: try pointer(.leftMouseDragged, fraction: 1.2))
        XCTAssertEqual(slider.doubleValue, 40)
        XCTAssertEqual(writes.count, 1)
        slider.mouseUp(with: try pointer(.leftMouseUp, fraction: 1.2))
        XCTAssertEqual(writes.count, 2)
        XCTAssertEqual(played, 3)
        slider.keyDown(with: try arrow(123))
        XCTAssertEqual(slider.doubleValue, 39.95, accuracy: 0.000001)
        slider.keyDown(with: try arrow(124))
        XCTAssertEqual(slider.doubleValue, 40, accuracy: 0.000001)
        slider.keyDown(with: try arrow(126, repeatKey: true))
        XCTAssertEqual(writes.count, 4)
        for modifiers: NSEvent.ModifierFlags in [.command, .control, .option, .shift] {
            slider.keyDown(with: try arrow(123, modifiers: modifiers))
        }
        for code: UInt16 in [115, 116, 119, 121] {
            slider.keyDown(with: try arrow(code))
        }
        XCTAssertEqual(slider.doubleValue, 40)
        XCTAssertEqual(writes.count, 4)
        XCTAssertEqual(receiver.forwarded, [123, 123, 123, 123, 115, 116, 119, 121])
        XCTAssertEqual(played, 3)
        configure(value: 20, reduceMotion: true)
        time = 2
        slider.mouseDown(with: try pointer(.leftMouseDown, fraction: 0.25))
        slider.mouseUp(with: try pointer(.leftMouseUp, fraction: 0.25))
        XCTAssertEqual(slider.doubleValue, 19.95, accuracy: 0.000001)
        XCTAssertEqual(played, 3)
        configure(value: 20, enabled: false)
        slider.mouseDown(with: try pointer(.leftMouseDown, fraction: 0.7))
        slider.mouseDragged(with: try pointer(.leftMouseDragged, fraction: 0.8))
        slider.mouseUp(with: try pointer(.leftMouseUp, fraction: 0.8))
        XCTAssertEqual(slider.doubleValue, 20, accuracy: 0.000001)
        XCTAssertEqual(writes.count, 5)
        XCTAssertEqual(played, 3)
    }

    @MainActor
    func testFineTrackingUsesRelativePreviewAndOneCommitWithoutLosingHighValues() throws {
        let slider = FilledSliderControl()
        slider.frame = NSRect(x: 0, y: 0, width: 204, height: 29)
        var writes = [Double]()
        var time = 1.0
        var pulses = 0
        slider.feedback = { pulses += 1 }
        slider.clock = { time }
        func configure(_ value: Double, enabled: Bool = true) {
            slider.configure(label: "İmleç hızı", value: value, range: 0...40, step: 0.05,
                format: .number, scale: "0–40, hassas", enabled: enabled, reduceMotion: false,
                sliderScale: .fineTracking, didChange: { writes.append($0) })
        }
        func pointer(_ type: NSEvent.EventType, _ x: CGFloat) throws -> NSEvent {
            try XCTUnwrap(NSEvent.mouseEvent(with: type, location: NSPoint(x: x, y: 14),
                modifierFlags: [], timestamp: time, windowNumber: 0, context: nil,
                eventNumber: 1, clickCount: 1, pressure: 0.5))
        }
        XCTAssertEqual(FilledSliderScale.fineTracking.fraction(1.5, in: 0...40), 0.4, accuracy: 0.000001)
        XCTAssertEqual(FilledSliderScale.fineTracking.fraction(3, in: 0...40), 0.8, accuracy: 0.000001)
        XCTAssertEqual(FilledSliderScale.fineTracking.fraction(40, in: 0...40), 1)
        configure(1.15)
        slider.mouseDown(with: try pointer(.leftMouseDown, 100))
        XCTAssertEqual(slider.doubleValue, 1.15)
        slider.mouseDragged(with: try pointer(.leftMouseDragged, 103))
        XCTAssertEqual(slider.doubleValue, 1.15)
        slider.mouseDragged(with: try pointer(.leftMouseDragged, 119))
        XCTAssertEqual(slider.doubleValue, 1.35, accuracy: 0.000001)
        // Observable status re-render with unchanged saved value preserves preview.
        configure(1.15)
        XCTAssertEqual(slider.doubleValue, 1.35, accuracy: 0.000001)
        time = 1.08
        slider.mouseDragged(with: try pointer(.leftMouseDragged, 135))
        XCTAssertEqual(slider.doubleValue, 1.55, accuracy: 0.000001)
        XCTAssertTrue(writes.isEmpty)
        XCTAssertEqual(pulses, 2)
        slider.mouseUp(with: try pointer(.leftMouseUp, 135))
        XCTAssertEqual(writes.count, 1)
        XCTAssertEqual(writes[0], 1.55, accuracy: 0.000001)

        // Reversing within the gesture, then returning to the original
        // detent, causes no HID/preference write.
        time = 1.2
        configure(1.55)
        slider.mouseDown(with: try pointer(.leftMouseDown, 100))
        slider.mouseDragged(with: try pointer(.leftMouseDragged, 80))
        slider.mouseDragged(with: try pointer(.leftMouseDragged, 100))
        slider.mouseUp(with: try pointer(.leftMouseUp, 100))
        XCTAssertEqual(writes.count, 1)
        // An external change or disabled state cancels the in-flight preview.
        slider.mouseDown(with: try pointer(.leftMouseDown, 100))
        slider.mouseDragged(with: try pointer(.leftMouseDragged, 130))
        configure(1.55, enabled: false)
        slider.mouseUp(with: try pointer(.leftMouseUp, 130))
        XCTAssertEqual(slider.doubleValue, 1.55, accuracy: 0.000001)
        XCTAssertEqual(writes.count, 1)
        // Existing out-of-low-range saved values are untouched, the native
        // AX full range remains available (no silent clamping/migration).
        configure(37)
        XCTAssertEqual(slider.doubleValue, 37)
        XCTAssertEqual(slider.accessibilityMaxValue() as? Double, 40)
        slider.setAccessibilityValue(NSNumber(value: 40))
        XCTAssertEqual(slider.doubleValue, 40)
        XCTAssertEqual(writes.count, 2)
    }

    @MainActor
    func testRetainedPopoverResponderCancelsPreviewOnWindowDeactivation() throws {
        let slider = FilledSliderControl()
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 204, height: 29),
                              styleMask: .borderless, backing: .buffered, defer: true)
        window.contentView = slider
        slider.frame = NSRect(x: 0, y: 0, width: 204, height: 29)
        var writes = 0
        slider.feedback = {}
        func pointer(_ type: NSEvent.EventType, _ x: CGFloat) throws -> NSEvent {
            try XCTUnwrap(NSEvent.mouseEvent(with: type, location: NSPoint(x: x, y: 14),
                modifierFlags: [], timestamp: 1, windowNumber: window.windowNumber, context: nil,
                eventNumber: 1, clickCount: 1, pressure: 0.5))
        }
        func start() throws {
            slider.configure(label: "İmleç hızı", value: 1.15, range: 0...40, step: 0.05,
                format: .number, scale: "0–40", enabled: true, reduceMotion: false,
                sliderScale: .fineTracking, didChange: { _ in writes += 1 })
            slider.mouseDown(with: try pointer(.leftMouseDown, 100))
            slider.mouseDragged(with: try pointer(.leftMouseDragged, 135))
            XCTAssertEqual(slider.doubleValue, 1.55, accuracy: 0.000001)
        }
        for name in [NSWindow.didResignKeyNotification, NSWindow.willCloseNotification] {
            try start()
            NotificationCenter.default.post(name: name, object: window)
            XCTAssertEqual(slider.doubleValue, 1.15, accuracy: 0.000001)
            slider.mouseUp(with: try pointer(.leftMouseUp, 135))
            XCTAssertEqual(writes, 0)
            XCTAssertFalse(window.isVisible)
        }
        window.contentView = nil
    }

    @MainActor
    func testActionColorsAndAutoQuitLabelAreDistinctAndAccessible() {
        XCTAssertEqual(PanelTab.autoQuit.title, L10n.text("Oto. Çıkış"))
        XCTAssertEqual(PanelTab.autoQuit.accessibilityTitle, L10n.text("Otomatik çıkış"))
        XCTAssertEqual(PanelTab.autoQuit.glyph, .autoQuit)
        XCTAssertNotEqual(PanelTab.autoQuit.glyph, .quit)
        for dark in [false, true] {
            let v: CGFloat = dark ? 0.30 : 0.80
            let surface = NSColor(srgbRed: v, green: v, blue: v, alpha: 1)
            for role in [PanelActionPalette.Role.pause, .quit] {
                XCTAssertGreaterThanOrEqual(PanelRailPalette.contrast(
                    PanelActionPalette.color(role, dark: dark), surface), 4.5)
            }
        }
    }

    @MainActor
    func testFilledValueActualNativeRenderingAtBoundsAndMidpoint() throws {
        let path = ProcessInfo.processInfo.environment["WINMAC_PANEL_SNAPSHOTS"]
        for scheme in [ColorScheme.light, .dark] {
            for contrast in [false, true] {
                for enabled in [true, false] {
                    for value in [0.0, 20.0, 40.0] {
                        let slider = FilledSliderControl()
                        slider.appearance = NSAppearance(named: contrast ?
                            (scheme == .dark ? .accessibilityHighContrastDarkAqua : .accessibilityHighContrastAqua) :
                            (scheme == .dark ? .darkAqua : .aqua))
                        slider.frame = NSRect(x: 0, y: 0, width: 224, height: 29)
                        slider.configure(label: "İmleç hızı", value: value, range: 0...40, step: 0.05,
                                         format: .number, scale: "0 yavaş, 40 hızlı", enabled: enabled,
                                         reduceMotion: true, didChange: { _ in XCTFail("Rendering must never write") })
                        XCTAssertEqual(slider.trackRect.height, 6)
                        XCTAssertEqual(slider.trackRect.width, 146)
                        if let path {
                            let bitmap = try XCTUnwrap(slider.bitmapImageRepForCachingDisplay(in: slider.bounds))
                            slider.cacheDisplay(in: slider.bounds, to: bitmap)
                            let data = try XCTUnwrap(bitmap.representation(using: .png, properties: [:]))
                            try data.write(to: URL(fileURLWithPath: path).appendingPathComponent(
                                "Filled-\(scheme)-\(contrast)-\(enabled)-\(Int(value)).png"))
                        }
                    }
                }
            }
        }
    }
}
