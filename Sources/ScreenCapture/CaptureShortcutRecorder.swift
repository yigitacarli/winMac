import SwiftUI
import AppKit
import Carbon

/// Local first-responder recorder only. Commit on the chosen key's release,
/// so registration cannot fire on autorepeat from the assignment gesture.
enum CaptureRecorderNavigation: Equatable {
    case cancel, next, previous, clear
    static func resolve(keyCode: UInt16, flags: NSEvent.ModifierFlags) -> Self? {
        let semantic = flags.intersection([.command,.option,.control,.shift])
        if semantic.isEmpty && keyCode == 53 { return .cancel }
        if semantic.isEmpty && keyCode == 51 { return .clear }
        guard keyCode == 48 else { return nil }
        if semantic.isEmpty { return .next }
        if semantic == .shift { return .previous }
        return nil
    }
}

struct CaptureShortcutRecorder: NSViewRepresentable {
    let accept: (CaptureShortcut) -> Void
    let cancel: () -> Void
    let invalid: (String) -> Void
    var clear: () -> Void = {}
    var focusUnavailable: () -> Void = {}
    func makeNSView(context: Context) -> RecorderView {
        let view = RecorderView()
        view.accept = accept; view.cancel = cancel; view.invalid = invalid; view.clear = clear; view.focusUnavailable = focusUnavailable
        return view
    }
    func updateNSView(_ view: RecorderView, context: Context) {
        view.accept = accept; view.cancel = cancel; view.invalid = invalid; view.clear = clear; view.focusUnavailable = focusUnavailable
    }
    @MainActor final class RecorderView: NSView {
        var accept: (CaptureShortcut) -> Void = { _ in }
        var cancel: () -> Void = {}
        var invalid: (String) -> Void = { _ in }
        var clear: () -> Void = {}
        var focusUnavailable: () -> Void = {}
        private var pending: CaptureShortcut?
        private var cancelledOnce = false
        override var acceptsFirstResponder: Bool { true }
        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            if window != nil {
                cancelledOnce = false
                DispatchQueue.main.async { [weak self] in
                    guard let self, self.window != nil, !self.cancelledOnce else { return }
                    self.acquireFocus()
                }
            } else { pending = nil }
        }
        private func acquireFocus() {
            guard let window else { return }
            if window.firstResponder !== self,
               !window.makeFirstResponder(self) || window.firstResponder !== self {
                focusUnavailable()
            }
        }
        override func mouseDown(with event: NSEvent) {
            // If native popover focus was not ready when the recorder
            // appeared, an intentional click can retry without global input.
            guard !cancelledOnce else { return }
            acquireFocus()
        }
        private func cancelOnce() {
            pending = nil
            guard !cancelledOnce else { return }
            cancelledOnce = true
            cancel()
        }
        override func resignFirstResponder() -> Bool {
            pending = nil
            DispatchQueue.main.async { [weak self] in self?.cancelOnce() }
            return super.resignFirstResponder()
        }
        override func keyDown(with event: NSEvent) {
            if let navigation = CaptureRecorderNavigation.resolve(keyCode: event.keyCode, flags: event.modifierFlags) {
                pending = nil
                // Traverse using the native responder chain before the
                // recorder is removed; Escape only cancels this recording.
                switch navigation {
                case .cancel: break
                case .clear: cancelledOnce = true; clear(); return
                case .next: window?.selectNextKeyView(self)
                case .previous: window?.selectPreviousKeyView(self)
                }
                cancelOnce()
                return
            }
            if IsSecureEventInputEnabled() { cancelOnce(); return }
            guard !cancelledOnce, !event.isARepeat else { return }
            guard let chord = CaptureShortcut.candidate(event) else {
                pending = nil; return
            }
            if let issue = chord.validationIssue {
                pending = nil; invalid(issue.message)
                if window != nil { NSAccessibility.post(element: self, notification: .valueChanged) }
                return
            }
            pending = chord
            if window != nil { NSAccessibility.post(element: self, notification: .valueChanged) }
        }
        override func keyUp(with event: NSEvent) {
            guard !IsSecureEventInputEnabled() else { cancelOnce(); return }
            guard !cancelledOnce, let chord = pending, chord.keyCode == UInt32(event.keyCode) else { return }
            pending = nil; cancelledOnce = true; accept(chord)
        }
        override func performKeyEquivalent(with event: NSEvent) -> Bool {
            guard window?.firstResponder === self, event.type == .keyDown else { return false }
            // Native focus traversal should never be interpreted as a chord.
            if CaptureRecorderNavigation.resolve(keyCode: event.keyCode, flags: event.modifierFlags) != nil {
                keyDown(with: event); return true
            }
            keyDown(with: event); return true
        }
        override func draw(_ dirtyRect: NSRect) {
            let box = NSBezierPath(roundedRect: bounds.insetBy(dx: 1, dy: 1), xRadius: 5, yRadius: 5)
            NSColor.controlBackgroundColor.setFill(); box.fill()
            WinMacAccentPalette.readableInk(dark:WinMacAccentPalette.dark(effectiveAppearance)).setStroke(); box.lineWidth = 1; box.stroke()
            let text = L10n.text("Tuş birleşimine bas ve bırak") as NSString
            let attrs: [NSAttributedString.Key: Any] = [.font: NSFont.systemFont(ofSize: 12), .foregroundColor: NSColor.labelColor]
            let size = text.size(withAttributes: attrs)
            text.draw(at: CGPoint(x: bounds.midX-size.width/2, y: bounds.midY-size.height/2), withAttributes: attrs)
        }
        override func isAccessibilityElement() -> Bool { true }
        override func accessibilityRole() -> NSAccessibility.Role? { .group }
        override func accessibilityLabel() -> String? { L10n.text("Ekran görüntüsü kısayolu kaydediliyor") }
        override func accessibilityHelp() -> String? { L10n.text("Birleşime bas ve bırak. Escape iptal, Tab veya Shift Tab odağı taşır, Delete kaldırır.") }
        override func accessibilityValue() -> Any? { pending?.spokenTitle ?? L10n.text("Tuş birleşimi bekleniyor") }
    }
}
