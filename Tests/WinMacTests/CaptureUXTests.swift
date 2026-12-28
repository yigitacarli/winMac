import XCTest
import AppKit
import SwiftUI
@testable import WinMac

final class CaptureUXTests: XCTestCase {
    func testKeyboardSelectionGeometryMoveResizeClampAndFine() throws {
        let display = CaptureDisplay(id: 1, frame: CGRect(x: -200, y: -100, width: 300,height: 180), scale: 2)
        var keyboard = try XCTUnwrap(CaptureKeyboardSelection(display: display))
        XCTAssertEqual(keyboard.rect, CGRect(x: 100,y: 60,width: 100,height: 60))
        keyboard.adjust(.right, resize: false)
        keyboard.adjust(.up, resize: false, fine: true)
        XCTAssertEqual(keyboard.rect.origin, CGPoint(x: 110,y: 59))
        keyboard.adjust(.right, resize: true)
        keyboard.adjust(.down, resize: true, fine: true)
        XCTAssertEqual(keyboard.rect.size, CGSize(width: 110,height: 61))
        for _ in 0..<100 { keyboard.adjust(.right, resize: false); keyboard.adjust(.down, resize: false) }
        XCTAssertEqual(keyboard.rect.maxX, 300); XCTAssertEqual(keyboard.rect.maxY, 180)
        for _ in 0..<100 { keyboard.adjust(.left, resize: true); keyboard.adjust(.up, resize: true) }
        XCTAssertEqual(keyboard.rect.size, CGSize(width: 3,height: 3))
        let region = try XCTUnwrap(keyboard.region)
        XCTAssertEqual(region.pixelWidth, 6); XCTAssertEqual(region.pixelHeight, 6)
        XCTAssertEqual(region.display.id, 1)
        XCTAssertNil(CaptureKeyboardSelection(display: CaptureDisplay(id: 1, frame: CGRect(x: 0,y: 0,width: 2,height: 90), scale: 2)))
    }

    @MainActor func testKeyboardLocalSyntheticEventsRequireExplicitConfirmAndAXActions() throws {
        let display = CaptureDisplay(id: 2, frame: CGRect(x: 0,y: 0,width: 600,height: 400), scale: 1)
        var regions: [CaptureRegion] = []
        var cancels = 0
        let view = CaptureSelectionView(display: display, selected: { regions.append($0) }, cancelled: { cancels += 1 })
        func key(_ code: UInt16, _ flags: NSEvent.ModifierFlags = [], repeatEvent: Bool = false) throws {
            let event = try XCTUnwrap(NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: flags, timestamp: 0,
                windowNumber: 0, context: nil, characters: "", charactersIgnoringModifiers: "", isARepeat: repeatEvent, keyCode: code))
            view.keyDown(with: event)
        }
        try key(36); XCTAssertTrue(regions.isEmpty) // No automatic default crop.
        XCTAssertEqual(view.accessibilityCustomActions()?.count, 2)
        try key(49); XCTAssertTrue(regions.isEmpty)
        XCTAssertEqual(view.accessibilityCustomActions()?.count, 10)
        try key(124); try key(125, .shift); try key(126, .option)
        XCTAssertTrue(regions.isEmpty)
        XCTAssertTrue((view.accessibilityValue() as? String)?.contains(L10n.language == .tr ? "200 çarpı 143" : "200 by 143") == true)
        try key(36, repeatEvent: true); XCTAssertTrue(regions.isEmpty)
        try key(36); XCTAssertEqual(regions.count, 1)
        XCTAssertEqual(regions[0].sourceRect.origin.x, 210)
        try key(36); XCTAssertEqual(regions.count, 1)
        try key(53); XCTAssertEqual(cancels, 1)
        XCTAssertNil(view.window)
    }

    @MainActor func testRetainedMouseRegionMoveResizeReselectAndNativeConfirm() throws {
        let display = CaptureDisplay(id: 7,frame:CGRect(x:-300,y:-200,width:300,height:200),scale:2)
        let image = try ScreenCaptureTests.syntheticImage(width:600,height:400)
        var crops:[CaptureRegion]=[]
        let canvas=CaptureFrozenCanvas(display:display,image:image,selected:{crops.append($0)},cancelled:{})
        let view=canvas.selection
        let button=try XCTUnwrap(view.subviews.compactMap {$0 as? NSButton}.first)
        XCTAssertTrue(button.isHidden)
        view.beginSelection(at:.init(x:30,y:40));view.updateSelection(to:.init(x:130,y:100))
        XCTAssertTrue(button.isHidden)
        XCTAssertFalse(view.confirmKeyboardSelection(),"No export in a mouse gesture")
        view.finishSelection(at:.init(x:130,y:100))
        XCTAssertFalse(button.isHidden);XCTAssertTrue(crops.isEmpty)
        XCTAssertEqual(view.accessibilityCustomActions()?.count,10)
        view.beginSelection(at:.init(x:80,y:70));view.finishSelection(at:.init(x:100,y:90))
        XCTAssertTrue(crops.isEmpty)
        XCTAssertTrue((view.accessibilityValue() as? String)?.contains("X 100, Y 120") == true)
        // Resize exact bottom-right and top-left handles.
        view.beginSelection(at:.init(x:150,y:120));view.finishSelection(at:.init(x:170,y:130))
        view.beginSelection(at:.init(x:50,y:60));view.finishSelection(at:.init(x:40,y:50))
        XCTAssertTrue((view.accessibilityValue() as? String)?.contains(L10n.language == .tr ? "260 çarpı 160" : "260 by 160") == true)
        // Keyboard works on the same retained mouse selection.
        XCTAssertTrue(view.adjustKeyboardSelection(.right,resize:false,fine:true))
        XCTAssertTrue(crops.isEmpty)
        if let dir=ProcessInfo.processInfo.environment["WINMAC_PANEL_SNAPSHOTS"] {
            canvas.layoutSubtreeIfNeeded()
            try snapshot(canvas,dir:dir,name:"L6-retained-region.png")
        }
        button.performClick(nil)
        XCTAssertEqual(crops.count,1)
        XCTAssertEqual(crops[0].pixelWidth,260);XCTAssertEqual(crops[0].pixelHeight,160)
        let cropped=try XCTUnwrap(FrozenCapture(display:display,image:image).crop(crops[0]))
        XCTAssertEqual(cropped.width,260);XCTAssertEqual(cropped.height,160)
        XCTAssertTrue(button.isHidden)
        XCTAssertFalse(view.confirmKeyboardSelection())

        // New outside drag replaces, reverse direction clamps to same display.
        view.beginSelection(at:.init(x:280,y:180));view.finishSelection(at:.init(x:220,y:130))
        view.beginSelection(at:.init(x:50,y:20));view.finishSelection(at:.init(x:-50,y:-30))
        XCTAssertTrue(view.confirmKeyboardSelection())
        XCTAssertEqual(crops[1].sourceRect,CGRect(x:0,y:0,width:50,height:20))
        XCTAssertNil(view.window)
    }

    func testPointerGestureGeometryClampsEdgesAndDoesNotAccumulateDrift() throws {
        let display=CaptureDisplay(id:1,frame:CGRect(x:0,y:0,width:300,height:200),scale:2)
        let retained=CGRect(x:50,y:50,width:100,height:80)
        let move=CaptureSelectionDrag.begin(at:.init(x:100,y:90),retained:retained)
        XCTAssertEqual(move.mode,.move)
        XCTAssertEqual(move.selection(at:.init(x:500,y:500),display:display)?.rect,CGRect(x:200,y:120,width:100,height:80))
        XCTAssertEqual(move.selection(at:.init(x:110,y:100),display:display)?.rect,CGRect(x:60,y:60,width:100,height:80))
        let resize=CaptureSelectionDrag.begin(at:.init(x:50,y:50),retained:retained)
        XCTAssertEqual(resize.mode,.resize(horizontal:-1,vertical:-1))
        XCTAssertEqual(resize.selection(at:.init(x:-100,y:-100),display:display)?.rect,CGRect(x:0,y:0,width:150,height:130))
        XCTAssertEqual(resize.selection(at:.init(x:500,y:500),display:display)?.rect,CGRect(x:147,y:127,width:3,height:3))
        let replace=CaptureSelectionDrag.begin(at:.init(x:250,y:180),retained:retained)
        XCTAssertEqual(replace.mode,.replace)
        XCTAssertNil(replace.selection(at:.init(x:250,y:180),display:display))
    }

    @MainActor func testRecorderTabTraversalCancelsOnlyLocalRecording() throws {
        let view = CaptureShortcutRecorder.RecorderView()
        var cancelled = 0, accepted = 0, invalid = 0
        view.cancel = { cancelled += 1 }; view.accept = { _ in accepted += 1 }; view.invalid = { _ in invalid += 1 }
        let tab = try XCTUnwrap(NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [], timestamp: 0, windowNumber: 0, context: nil, characters: "\t", charactersIgnoringModifiers: "\t", isARepeat: false, keyCode: 48))
        view.keyDown(with: tab); view.keyDown(with: tab)
        XCTAssertEqual(cancelled, 1); XCTAssertEqual(accepted, 0); XCTAssertEqual(invalid, 0)
        XCTAssertEqual(view.accessibilityRole(), .group)
        XCTAssertNotNil(view.accessibilityHelp())
        XCTAssertEqual(CaptureRecorderNavigation.resolve(keyCode: 48, flags: []), .next)
        XCTAssertEqual(CaptureRecorderNavigation.resolve(keyCode: 48, flags: [.shift]), .previous)
        XCTAssertNil(CaptureRecorderNavigation.resolve(keyCode: 48, flags: [.command]))
        XCTAssertEqual(CaptureRecorderNavigation.resolve(keyCode: 53, flags: []), .cancel)
    }

    @MainActor func testTextDraftSurvivesAttemptedToolAndUndoChanges() throws {
        let document = CaptureDocument(image: try ScreenCaptureTests.syntheticImage())
        document.select(.text); let anchor = CGPoint(x: 0.2,y: 0.2)
        document.beginText(at: anchor); document.textDraft = "keep me"
        document.select(.arrow); document.undo(); document.beginText(at: .zero)
        XCTAssertEqual(document.tool, .text)
        XCTAssertEqual(document.textAnchor, anchor); XCTAssertEqual(document.textDraft, "keep me")
        document.color = .blue; document.commitText()
        XCTAssertEqual(document.annotations.strokes.count, 1)
        XCTAssertEqual(document.annotations.strokes[0].color, .blue)
        document.select(.arrow); XCTAssertEqual(document.tool, .arrow)
    }

    func testOnlyCroppedEditorSuspendsAndStaleSaveSheetRejected() throws {
        XCTAssertFalse(CapturePhase.idle.canSuspendEditor)
        XCTAssertFalse(CapturePhase.capturing.canSuspendEditor)
        XCTAssertFalse(CapturePhase.selecting.canSuspendEditor)
        XCTAssertTrue(CapturePhase.editing.canSuspendEditor)
        XCTAssertTrue(CapturePhase.saving.canSuspendEditor)
        var session = CaptureSession(); let ticket = try XCTUnwrap(session.begin(allowed: true))
        XCTAssertTrue(session.advance(ticket, from: .selecting, to: .capturing))
        XCTAssertTrue(session.advance(ticket, from: .capturing, to: .selecting))
        XCTAssertTrue(session.advance(ticket, from: .selecting, to: .editing))
        var sheet = CaptureSaveAttempt()
        let old = sheet.begin()
        XCTAssertTrue(session.advance(ticket, from: .editing, to: .saving))
        sheet.invalidate() // suspend explicitly cancels only this sheet
        XCTAssertTrue(session.advance(ticket, from: .saving, to: .editing))
        let new = sheet.begin()
        XCTAssertTrue(session.advance(ticket, from: .editing, to: .saving))
        XCTAssertFalse(sheet.isCurrent(old)); XCTAssertTrue(sheet.isCurrent(new))
        session.cancel(); sheet.invalidate()
        XCTAssertFalse(session.isCurrent(ticket, phase: .saving)); XCTAssertFalse(sheet.isCurrent(new))
    }

    @MainActor func testKeyboardSelectionAndSuspendedEditorNativeFixtures() throws {
        let image = try ScreenCaptureTests.syntheticImage(width: 600,height: 400)
        let display = CaptureDisplay(id: 1, frame: CGRect(x: 0,y: 0,width: 600,height: 400), scale: 1)
        let canvas = CaptureFrozenCanvas(display: display,image:image,selected:{ _ in XCTFail("no crop") },cancelled:{})
        XCTAssertTrue(canvas.selection.startKeyboardSelection())
        canvas.selection.adjustKeyboardSelection(.right, resize: false)
        canvas.selection.adjustKeyboardSelection(.down, resize: true)
        if let dir = ProcessInfo.processInfo.environment["WINMAC_PANEL_SNAPSHOTS"] {
            canvas.layoutSubtreeIfNeeded(); try snapshot(canvas,dir:dir,name:"UX-keyboard-region.png")
        }
        let name = "WinMac.UX.\(UUID())"; let defaults = try XCTUnwrap(UserDefaults(suiteName: name)); defer { defaults.removePersistentDomain(forName:name) }
        let settings = AppSettings(defaults:defaults), selection = PanelSelection(); selection.tab = .screen
        for scheme in [ColorScheme.light,.dark] {
            let panel = SettingsPanel(settings:settings,selection:selection,status:.init(trusted:true,paused:false,screenCapturePermitted:true,screenCaptureBusy:true,captureEditorSuspended:true),openPermissions:{},togglePause:{},quit:{},close:{})
            let host = NSHostingView(rootView:panel.environment(\.colorScheme,scheme).background(scheme == .dark ? Color(white:0.17):Color(white:0.93)))
            host.appearance = NSAppearance(named: scheme == .dark ? .darkAqua : .aqua)
            let size = host.fittingSize; XCTAssertEqual(size.width,388,accuracy:1); XCTAssertLessThan(size.height,400)
            host.frame = CGRect(origin:.zero,size:size); host.layoutSubtreeIfNeeded()
            if let dir = ProcessInfo.processInfo.environment["WINMAC_PANEL_SNAPSHOTS"] { try snapshot(host,dir:dir,name:"UX-suspended-\(scheme).png") }
        }
    }

    @MainActor private func snapshot(_ view:NSView,dir:String,name:String) throws {
        let bitmap = try XCTUnwrap(view.bitmapImageRepForCachingDisplay(in:view.bounds)); view.cacheDisplay(in:view.bounds,to:bitmap)
        try XCTUnwrap(bitmap.representation(using:.png,properties:[:])).write(to:URL(fileURLWithPath:dir).appendingPathComponent(name))
    }
}
