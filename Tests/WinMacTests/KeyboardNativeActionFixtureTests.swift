import AppKit
import Carbon
import CoreGraphics
import XCTest
@testable import WinMac

/// Private AppKit menu/responder only. Synthetic input is routed in place,
/// converted to NSEvent, dispatched directly to these fixture objects;
/// never posted to WindowServer, never sent to another application.
@MainActor
final class KeyboardNativeActionFixtureTests: XCTestCase {
    final class Receiver: NSObject {
        var actions: [String] = []
        @objc func performFixtureAction(_ item: NSMenuItem) {
            if let label = item.representedObject as? String { actions.append(label) }
        }
    }

    private func activeSnapshot() throws -> KeyboardLayoutSnapshot {
        let type = UInt32(LMGetKbdType())
        let source = try XCTUnwrap(TISCopyCurrentKeyboardInputSource()?.takeRetainedValue())
        guard let snapshot = KeyboardLayoutResolver.snapshot(source: source, keyboardType: type),
              snapshot.matches.count == 7 else {
            throw XCTSkip("Current source is not a verified seven-letter keyboard layout; no source change allowed.")
        }
        return snapshot
    }

    func testAllSevenTransformedCGEventsInvokePrivateNativeMenuKeyEquivalents() throws {
        let snapshot = try activeSnapshot()
        let fixture = try KeyboardTestFixture()
        fixture.layout = snapshot
        let _ = NSApplication.shared
        let target = Receiver()
        let menu = NSMenu(title: "Isolated fixture")
        menu.autoenablesItems = false
        for mapping in KeyboardRemapPolicy.mappings {
            let item = NSMenuItem(title: mapping.label, action: #selector(Receiver.performFixtureAction(_:)),
                                  keyEquivalent: mapping.letter.lowercased())
            item.keyEquivalentModifierMask = .command
            item.target = target
            item.representedObject = mapping.letter
            item.isEnabled = true
            menu.addItem(item)
        }
        defer { menu.removeAllItems() }
        for mapping in KeyboardRemapPolicy.mappings {
            let physical = try XCTUnwrap(snapshot.matches.first { $0.value.letter == mapping.letter }?.key)
            let input = try fixture.event(key: physical, flags: .maskControl)
            input.setIntegerValueField(.keyboardEventKeyboardType, value: Int64(snapshot.keyboardType))
            let untouched = try XCTUnwrap(NSEvent(cgEvent: input))
            XCTAssertFalse(menu.performKeyEquivalent(with: untouched), "Unmapped Ctrl must not invoke a Cmd action")
            let routed = fixture.route(input)
            let command = try XCTUnwrap(NSEvent(cgEvent: routed))
            XCTAssertTrue(command.modifierFlags.contains(.command))
            XCTAssertFalse(command.modifierFlags.contains(.control))
            XCTAssertTrue(menu.performKeyEquivalent(with: command), "Real AppKit key equivalent for the fixture")
            XCTAssertEqual(target.actions.last, mapping.letter)
            _ = try fixture.route(key: physical, flags: [], down: false)
        }
        XCTAssertEqual(target.actions, KeyboardRemapPolicy.mappings.map(\.letter))
    }

    func testCapsLockControlCopyPasteInvokesNativeMenuWithoutToggleOrClipboard() throws {
        let snapshot = try activeSnapshot()
        let fixture = try KeyboardTestFixture()
        fixture.layout = snapshot
        let _ = NSApplication.shared
        let receiver = Receiver()
        let menu = NSMenu(title: "Private Copy/Paste fixture")
        menu.autoenablesItems = false
        for letter in ["C", "V"] {
            let item = NSMenuItem(title: letter, action: #selector(Receiver.performFixtureAction(_:)),
                                  keyEquivalent: letter.lowercased())
            item.keyEquivalentModifierMask = .command
            item.target = receiver
            item.representedObject = letter
            item.isEnabled = true
            menu.addItem(item)
        }
        defer { menu.removeAllItems() }
        for letter in ["C", "V"] {
            let physical = try XCTUnwrap(snapshot.matches.first { $0.value.letter == letter }?.key)
            let input = try fixture.event(key: physical, flags: [.maskControl, .maskAlphaShift])
            input.setIntegerValueField(.keyboardEventKeyboardType, value: Int64(snapshot.keyboardType))
            let routed = fixture.route(input)
            XCTAssertTrue(routed.flags.contains(.maskAlphaShift))
            XCTAssertTrue(routed.flags.contains(.maskCommand))
            XCTAssertFalse(routed.flags.contains(.maskControl))
            XCTAssertTrue(menu.performKeyEquivalent(with: try XCTUnwrap(NSEvent(cgEvent: routed))))
            _ = try fixture.route(key: physical, flags: .maskAlphaShift, down: false)
        }
        XCTAssertEqual(receiver.actions, ["C", "V"])
    }

    func testTerminalSelectedCopyThenAntigravityPasteBothInvokeNativeActions() throws {
        let snapshot = try activeSnapshot(); let fixture = try KeyboardTestFixture()
        fixture.layout = snapshot
        _ = NSApplication.shared
        let receiver = Receiver(); let menu = NSMenu(title: "Owned transfer fixture")
        menu.autoenablesItems = false
        for letter in ["C","V"] {
            let item=NSMenuItem(title:letter, action:#selector(Receiver.performFixtureAction(_:)), keyEquivalent:letter.lowercased())
            item.keyEquivalentModifierMask = .command; item.target=receiver
            item.representedObject=letter; item.isEnabled=true; menu.addItem(item)
        }
        defer { menu.removeAllItems() }
        let c=try XCTUnwrap(snapshot.matches.first {$0.value.letter == "C"}?.key)
        let v=try XCTUnwrap(snapshot.matches.first {$0.value.letter == "V"}?.key)
        fixture.target = .init(pid: 91, launchDate: Date(timeIntervalSince1970: 1), bundleID: "com.apple.Terminal")
        fixture.focus = .classify(role:"AXTextArea", subrole:nil, rangeLength:4)
        let copy = try fixture.event(key:c, flags:.maskControl)
        copy.setIntegerValueField(.keyboardEventKeyboardType,value:Int64(snapshot.keyboardType))
        XCTAssertTrue(menu.performKeyEquivalent(with:try XCTUnwrap(NSEvent(cgEvent:fixture.route(copy)))))
        _ = try fixture.route(key:c,flags:[],down:false)
        fixture.focus = .classify(role:"AXTextArea",subrole:nil,rangeLength:0)
        let empty = try fixture.event(key:c,flags:.maskControl)
        XCTAssertFalse(menu.performKeyEquivalent(with:try XCTUnwrap(NSEvent(cgEvent:fixture.route(empty)))))
        _ = try fixture.route(key:c,flags:[],down:false)
        fixture.target = .init(pid: 92, launchDate: Date(timeIntervalSince1970: 2), bundleID: "com.google.antigravity")
        fixture.focus = .unknown
        let paste=try fixture.event(key:v,flags:.maskControl)
        paste.setIntegerValueField(.keyboardEventKeyboardType,value:Int64(snapshot.keyboardType))
        XCTAssertTrue(menu.performKeyEquivalent(with:try XCTUnwrap(NSEvent(cgEvent:fixture.route(paste)))))
        _ = try fixture.route(key:v,flags:[],down:false)
        XCTAssertEqual(receiver.actions,["C","V"])
    }

    func testTransformedControlAInvokesNativeSelectAllOnPrivateHiddenTextView() throws {
        let snapshot = try activeSnapshot()
        let fixture = try KeyboardTestFixture()
        fixture.layout = snapshot
        let physical = try XCTUnwrap(snapshot.matches.first { $0.value.letter == "A" }?.key)
        let _ = NSApplication.shared
        let window = NSWindow(contentRect: CGRect(x: 0, y: 0, width: 300, height: 100),
                              styleMask: [.titled], backing: .buffered, defer: true)
        window.isReleasedWhenClosed = false
        defer { window.close() }
        let text = NSTextView(frame: window.contentView!.bounds)
        text.string = "fixture text only"
        text.setSelectedRange(NSRange(location: 0, length: 0))
        window.contentView = text
        XCTAssertFalse(window.isVisible)
        let menu = NSMenu(title: "Local Edit")
        menu.autoenablesItems = false
        let item = NSMenuItem(title: "Select all", action: #selector(NSText.selectAll(_:)), keyEquivalent: "a")
        item.keyEquivalentModifierMask = .command
        item.target = text
        item.isEnabled = true
        menu.addItem(item)
        let input = try fixture.event(key: physical, flags: .maskControl)
        input.setIntegerValueField(.keyboardEventKeyboardType, value: Int64(snapshot.keyboardType))
        XCTAssertFalse(menu.performKeyEquivalent(with: try XCTUnwrap(NSEvent(cgEvent: input))))
        XCTAssertEqual(text.selectedRange().length, 0)
        let command = try XCTUnwrap(NSEvent(cgEvent: fixture.route(input)))
        XCTAssertTrue(menu.performKeyEquivalent(with: command))
        XCTAssertEqual(text.selectedRange(), NSRange(location: 0, length: (text.string as NSString).length))
        XCTAssertFalse(window.isVisible)
    }
}
