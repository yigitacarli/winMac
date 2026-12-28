import XCTest
import AppKit
import SwiftUI
import ImageIO
import Carbon
@testable import WinMac

final class ScreenCaptureTests: XCTestCase {
    func testRetinaNegativeOriginInwardRoundedScope() throws {
        let d = CaptureDisplay(id: 7, frame: CGRect(x: -1440, y: -300, width: 1440, height: 900), scale: 2)
        let r = try XCTUnwrap(CaptureRegion(display: d, from: CGPoint(x: 101.2, y: 80.2), to: CGPoint(x: 20.2, y: 14.1)))
        XCTAssertEqual(r.sourceRect, CGRect(x: 20.5, y: 14.5, width: 80.5, height: 65.5))
        XCTAssertEqual(r.pixelWidth, 161)
        XCTAssertEqual(r.pixelHeight, 131)
        XCTAssertEqual(r.display.id, 7)
    }

    func testClippingAtDisplayBoundaryAndOneX() throws {
        let d = CaptureDisplay(id: 1, frame: CGRect(x: 800, y: 400, width: 800, height: 600), scale: 1)
        let r = try XCTUnwrap(CaptureRegion(display: d, from: CGPoint(x: -25, y: 500.2), to: CGPoint(x: 900, y: 700)))
        XCTAssertEqual(r.sourceRect, CGRect(x: 0, y: 501, width: 800, height: 99))
        XCTAssertEqual(r.pixelWidth, 800)
        XCTAssertEqual(r.pixelHeight, 99)
        XCTAssertNil(CaptureRegion(display: d, from: .zero, to: CGPoint(x: 2, y: 50)))
        XCTAssertNil(CaptureRegion(display: d, from: CGPoint(x: CGFloat.nan, y: 0), to: CGPoint(x: 10, y: 10)))
        XCTAssertNil(CaptureRegion(display: d, from: CGPoint(x: 810, y: 700), to: CGPoint(x: 900, y: 800)))
    }

    func testPixelBudgetAndChangedDisplayIdentity() {
        let d = CaptureDisplay(id: 1, frame: CGRect(x: 0, y: 0, width: 10000, height: 10000), scale: 2)
        XCTAssertNil(CaptureRegion(display: d, from: .zero, to: CGPoint(x: 10000, y: 10000)))
        XCTAssertNotEqual(d, CaptureDisplay(id: d.id, frame: d.frame, scale: 1))
        XCTAssertNotEqual(d, CaptureDisplay(id: 2, frame: d.frame, scale: 2))
        XCTAssertNotEqual(d, CaptureDisplay(id: d.id, frame: d.frame, scale: 2, rotation: 180))
    }

    func testPermissionBusyAndCancelledGenerationCannotAdvance() throws {
        var s = CaptureSession()
        XCTAssertNil(s.begin(allowed: false))
        let a = try XCTUnwrap(s.begin(allowed: true))
        XCTAssertNil(s.begin(allowed: true))
        XCTAssertTrue(s.advance(a, from: .selecting, to: .capturing))
        s.cancel()
        let b = try XCTUnwrap(s.begin(allowed: true))
        XCTAssertNotEqual(a, b)
        XCTAssertFalse(s.advance(a, from: .capturing, to: .editing))
        XCTAssertTrue(s.advance(b, from: .selecting, to: .capturing))
        XCTAssertTrue(s.advance(b, from: .capturing, to: .editing))
        XCTAssertTrue(s.advance(b, from: .editing, to: .saving))
        s.cancel()
        XCTAssertFalse(s.advance(b, from: .saving, to: .editing))
        XCTAssertEqual(s.phase, .idle)
    }

    func testExportAuthorizationNeverWritesAfterCancelOrDenial() {
        var allowed = false
        var encodes = 0, writes = 0
        let data = Data([1, 2, 3])
        XCTAssertEqual(CaptureExport.perform(authorized: { allowed }, encode: { encodes += 1; return data }, sink: { _ in writes += 1; return true }), .unauthorized)
        XCTAssertEqual(encodes, 0); XCTAssertEqual(writes, 0)
        allowed = true
        XCTAssertEqual(CaptureExport.perform(authorized: { allowed }, encode: { encodes += 1; allowed = false; return data }, sink: { _ in writes += 1; return true }), .unauthorized)
        XCTAssertEqual(encodes, 1); XCTAssertEqual(writes, 0)
        allowed = true
        XCTAssertEqual(CaptureExport.perform(authorized: { allowed }, encode: { encodes += 1; return data }, sink: { value in writes += 1; XCTAssertEqual(value, data); return true }), .completed)
        XCTAssertEqual(encodes, 2); XCTAssertEqual(writes, 1)
        XCTAssertEqual(CaptureExport.perform(authorized: { allowed }, encode: { nil }, sink: { _ in XCTFail("No output"); return true }), .failed)
        XCTAssertEqual(CaptureExport.perform(authorized: { allowed }, encode: { data }, sink: { _ in throw CocoaError(.fileWriteNoPermission) }), .failed)
    }

    @MainActor
    func testPauseAndShutdownCancelCaptureWithoutAccessibilityOrGlobalServices() {
        var cancels = 0
        let runtime = FeatureRuntime(preferences: { .init() }, change: { _, _ in XCTFail("No listener") }, cancelCapture: { cancels += 1 })
        runtime.setPaused(true)
        runtime.setPaused(true)
        runtime.setPaused(false)
        XCTAssertEqual(cancels, 1)
        runtime.shutdown()
        runtime.shutdown()
        XCTAssertEqual(cancels, 2)
        XCTAssertFalse(PanelStatus(trusted: true, paused: false).screenCaptureAvailable)
        XCTAssertTrue(PanelStatus(trusted: false, paused: false, screenCapturePermitted: true).screenCaptureAvailable)
        XCTAssertFalse(PanelStatus(trusted: true, paused: true, screenCapturePermitted: true).screenCaptureAvailable)
        XCTAssertFalse(PanelStatus(trusted: true, paused: false, screenCapturePermitted: true, screenCaptureBusy: true).screenCaptureAvailable)
    }

    static func syntheticImage(width: Int = 240, height: Int = 150) throws -> CGImage {
        let context = try XCTUnwrap(CGContext(data: nil, width: width, height: height, bitsPerComponent: 8,
            bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
        context.setFillColor(CGColor(gray: 0.95, alpha: 1))
        context.fill(CGRect(x: 0, y: 0, width: width, height: height))
        context.setFillColor(CGColor(red: 0.12, green: 0.30, blue: 0.76, alpha: 1))
        context.fill(CGRect(x: 0, y: 0, width: width, height: height/3))
        return try XCTUnwrap(context.makeImage())
    }

    func testAnnotationsAndPNGActualPixelsUndo() throws {
        let base = try Self.syntheticImage()
        var annotations = CaptureAnnotations()
        annotations.add(CaptureStroke(tool: .rectangle, points: [CGPoint(x: 0.1, y: 0.1), CGPoint(x: 0.8, y: 0.4)]))
        let data = try XCTUnwrap(annotations.png(base: base))
        let src = try XCTUnwrap(CGImageSourceCreateWithData(data as CFData, nil))
        let rendered = try XCTUnwrap(CGImageSourceCreateImageAtIndex(src, 0, nil))
        XCTAssertEqual(rendered.width, base.width)
        XCTAssertEqual(rendered.height, base.height)
        let bitmap = NSBitmapImageRep(cgImage: rendered)
        let red = try XCTUnwrap(bitmap.colorAt(x: 24, y: 15)?.usingColorSpace(.deviceRGB))
        XCTAssertGreaterThan(red.redComponent, red.greenComponent * 2)
        let blue = try XCTUnwrap(bitmap.colorAt(x: 120, y: 140)?.usingColorSpace(.deviceRGB))
        XCTAssertGreaterThan(blue.blueComponent, blue.redComponent * 2)
        annotations.undo()
        XCTAssertTrue(annotations.strokes.isEmpty)
        XCTAssertEqual(annotations.png(base: base), CaptureAnnotations().png(base: base))
    }

    func testStrokeClipsAndShapeOnlyRetainsEndpoints() throws {
        XCTAssertEqual(CaptureStroke.normalized(CGPoint(x: 110,y: -10), in: CGSize(width: 100,height: 100)), CGPoint(x: 1,y: 0))
        var stroke = CaptureStroke(tool: .arrow, points: [.zero])
        stroke.append(CGPoint(x: 0.2, y: 0.4)); stroke.append(CGPoint(x: 0.6,y: 0.9))
        XCTAssertEqual(stroke.points, [.zero, CGPoint(x: 0.6,y: 0.9)])
        var model = CaptureAnnotations()
        model.add(stroke)
        model.add(CaptureStroke(tool: .highlight, points: [CGPoint(x: 0.1,y: 0.2), CGPoint(x: 0.8,y: 0.2)]))
        model.add(CaptureStroke(tool: .pen, points: [CGPoint(x: 0.2,y: 0.2), CGPoint(x: 0.3,y: 0.3), CGPoint(x: 0.7,y: 0.2)]))
        XCTAssertEqual(model.strokes.count, 3)
        let base = try Self.syntheticImage()
        XCTAssertNotEqual(model.png(base: base), CaptureAnnotations().png(base: base))
        model.undo(); XCTAssertEqual(model.strokes.count, 2)
    }

    @MainActor
    func testSelectionViewNativeCallbackAndCancelWithoutWindowOrCapture() throws {
        let d = CaptureDisplay(id: 9, frame: CGRect(x: -100, y: -200, width: 600,height: 400), scale: 2)
        var emitted: CaptureRegion?
        var cancels = 0
        let view = CaptureSelectionView(display: d, selected: { emitted = $0 }, cancelled: { cancels += 1 })
        XCTAssertNil(view.window)
        view.beginSelection(at: CGPoint(x: 35,y: 40))
        view.updateSelection(to: CGPoint(x: 200,y: 120))
        let bitmap = try XCTUnwrap(view.bitmapImageRepForCachingDisplay(in: view.bounds))
        view.cacheDisplay(in: view.bounds, to: bitmap)
        let sx = Double(bitmap.pixelsWide) / view.bounds.width
        let sy = Double(bitmap.pixelsHigh) / view.bounds.height
        let inside = try XCTUnwrap(bitmap.colorAt(x: Int(100*sx), y: Int(80*sy)))
        let outside = try XCTUnwrap(bitmap.colorAt(x: Int(400*sx), y: Int(300*sy)))
        XCTAssertEqual(inside.alphaComponent, 0, accuracy: 0.01)
        XCTAssertEqual(outside.alphaComponent, 0.36, accuracy: 0.02)
        if let dir = ProcessInfo.processInfo.environment["WINMAC_PANEL_SNAPSHOTS"] {
            try XCTUnwrap(bitmap.representation(using: .png, properties: [:])).write(to: URL(fileURLWithPath: dir).appendingPathComponent("Capture-overlay-fixture.png"))
            let w = bitmap.pixelsWide, h = bitmap.pixelsHigh
            let cg = try XCTUnwrap(CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: 0,
                space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
            // Synthetic checkerboard only, never an actual desktop capture.
            for x in stride(from: 0, to: w, by: 80) {
                for y in stride(from: 0, to: h, by: 80) {
                    cg.setFillColor(CGColor(gray: ((x/80+y/80)%2 == 0) ? 0.86 : 0.42, alpha: 1))
                    cg.fill(CGRect(x: x, y: y, width: 80, height: 80))
                }
            }
            cg.draw(try XCTUnwrap(bitmap.cgImage), in: CGRect(x: 0,y: 0,width: w,height: h))
            let composite = NSBitmapImageRep(cgImage: try XCTUnwrap(cg.makeImage()))
            try XCTUnwrap(composite.representation(using: .png, properties: [:])).write(to: URL(fileURLWithPath: dir).appendingPathComponent("Capture-overlay-composite.png"))
        }
        view.finishSelection(at: CGPoint(x: 200,y: 120))
        XCTAssertNil(emitted, "Mouse release retains the original snapshot region")
        XCTAssertTrue(view.confirmKeyboardSelection())
        XCTAssertEqual(emitted?.pixelWidth, 330)
        XCTAssertEqual(emitted?.pixelHeight, 160)
        view.cancelOperation(nil)
        XCTAssertEqual(cancels, 1)
    }

    @MainActor
    func testNativeEditorAndCapturePanelOffscreen() throws {
        for language in L10n.Language.allCases {
            try L10n.$languageOverride.withValue(language) {
                try renderNativeEditorAndCapturePanel(dir: LocalizedFixturePath.make(language))
            }
        }
    }

    @MainActor private func renderNativeEditorAndCapturePanel(dir: String?) throws {
        let base = try Self.syntheticImage()
        let document = CaptureDocument(image: base)
        document.preview = CaptureStroke(tool: .arrow, points: [CGPoint(x: 0.1,y: 0.1), CGPoint(x: 0.8,y: 0.4)])
        document.commit()
        document.preview = CaptureStroke(tool: .highlight, points: [CGPoint(x: 0.15,y: 0.55), CGPoint(x: 0.75,y: 0.55)])
        document.commit()
        let defaultsName = "WinMac.ScreenCaptureTest.\(UUID())"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: defaultsName))
        defer { defaults.removePersistentDomain(forName: defaultsName) }
        let settings = AppSettings(defaults: defaults)
        let selection = PanelSelection(); selection.tab = .screen
        for scheme in [ColorScheme.light, .dark] {
            let appearance = NSAppearance(named: scheme == .dark ? .darkAqua : .aqua)
            let editor = NSHostingView(rootView: CaptureEditor(document: document, copy: { XCTFail("no copy") }, save: { XCTFail("no save") }, cancel: {})
                .environment(\.colorScheme, scheme).environment(\.displayScale,2).frame(width: 560, height: 370))
            editor.appearance = appearance
            editor.frame = CGRect(x: 0,y: 0,width: 560,height: 370)
            editor.layoutSubtreeIfNeeded()
            XCTAssertNil(editor.window)
            if let dir {
                try snapshot(editor, dir: dir, name: "Capture-editor-\(scheme).png")
                let one=NSHostingView(rootView:CaptureEditor(document:document,copy:{XCTFail("no copy")},save:{XCTFail("no save")},cancel:{})
                    .environment(\.colorScheme,scheme).environment(\.displayScale,1).frame(width:560,height:370))
                one.appearance=appearance; one.frame=CGRect(x:0,y:0,width:560,height:370); one.layoutSubtreeIfNeeded()
                XCTAssertNil(one.window)
                let rep=try XCTUnwrap(NSBitmapImageRep(bitmapDataPlanes:nil,pixelsWide:560,pixelsHigh:370,bitsPerSample:8,
                    samplesPerPixel:4,hasAlpha:true,isPlanar:false,colorSpaceName:.deviceRGB,bytesPerRow:0,bitsPerPixel:0))
                rep.size=one.bounds.size
                one.cacheDisplay(in:one.bounds,to:rep)
                try XCTUnwrap(rep.representation(using:.png,properties:[:])).write(to:
                    URL(fileURLWithPath:dir).appendingPathComponent("D2-editor-1x-\(scheme).png"))
            }
            for (name, status) in [("ready", PanelStatus(trusted: false, paused: false, screenCapturePermitted: true)),
                                    ("denied", .init(trusted: true, paused: false)),
                                    ("paused", .init(trusted: true, paused: true, screenCapturePermitted: true)),
                                    ("busy", .init(trusted: true, paused: false, screenCapturePermitted: true, screenCaptureBusy: true)),
                                    ("error", .init(trusted: true, paused: false, screenCapturePermitted: true, screenCaptureError: L10n.text("Ekran değişti. Yeniden dene.")))] {
                for contrast in [false, true] {
                    let host = NSHostingView(rootView: SettingsPanel(settings: settings, selection: selection, status: status, openPermissions: {}, togglePause: {}, quit: {}, close: {}, accessibilityFixture: .init(highContrast: contrast))
                        .environment(\.colorScheme, scheme).background(scheme == .dark ? Color(white: 0.17) : Color(white: 0.93)))
                    host.appearance = appearance
                    let size = host.fittingSize
                    XCTAssertEqual(size.width, 388, accuracy: 1)
                    XCTAssertLessThan(size.height, 360)
                    host.frame = CGRect(origin: .zero, size: size)
                    host.layoutSubtreeIfNeeded()
                    if let dir { try snapshot(host, dir: dir, name: "Capture-panel-\(scheme)-\(name)-\(contrast).png") }
                }
            }
        }
        XCTAssertEqual(Set((defaults.persistentDomain(forName: defaultsName) ?? [:]).keys), [AutoQuitProtectionPolicy.key])
    }

    func testFrozenSnapshotCropsOriginalPixelsWithoutNewBackdrop() throws {
        let source = try Self.syntheticImage(width: 240, height: 150)
        let display = CaptureDisplay(id: 8, frame: CGRect(x: -120,y: -75,width: 120,height: 75), scale: 2)
        let freeze = FrozenCapture(display: display, image: source)
        let top = try XCTUnwrap(CaptureRegion(display: display, from: CGPoint(x: 10,y: 5), to: CGPoint(x: 30,y: 20)))
        let bottom = try XCTUnwrap(CaptureRegion(display: display, from: CGPoint(x: 10,y: 55), to: CGPoint(x: 30,y: 70)))
        let first = try XCTUnwrap(freeze.crop(top))
        XCTAssertEqual(first.width, 40); XCTAssertEqual(first.height, 30)
        let topColor = try XCTUnwrap(NSBitmapImageRep(cgImage: first).colorAt(x: 20,y: 15)?.usingColorSpace(.deviceRGB))
        XCTAssertEqual(topColor.redComponent, topColor.blueComponent, accuracy: 0.03)
        XCTAssertGreaterThan(topColor.redComponent, 0.8)
        let later = try XCTUnwrap(freeze.crop(bottom))
        let bottomColor = try XCTUnwrap(NSBitmapImageRep(cgImage: later).colorAt(x: 20,y: 15)?.usingColorSpace(.deviceRGB))
        XCTAssertGreaterThan(bottomColor.blueComponent, bottomColor.redComponent * 2)
        // A different later desktop fixture does not enter the frozen crop.
        let changed = try XCTUnwrap(CGContext(data: nil, width: 240, height: 150, bitsPerComponent: 8, bytesPerRow: 0,
            space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
        changed.setFillColor(CGColor(red: 1,green: 0,blue: 0,alpha: 1)); changed.fill(CGRect(x: 0,y: 0,width: 240,height: 150))
        let laterDesktop = try XCTUnwrap(changed.makeImage())
        let laterCrop = try XCTUnwrap(FrozenCapture(display: display, image: laterDesktop).crop(top))
        XCTAssertNotEqual(CaptureAnnotations().png(base: first), CaptureAnnotations().png(base: laterCrop))
        XCTAssertEqual(CaptureAnnotations().png(base: first), CaptureAnnotations().png(base: try XCTUnwrap(freeze.crop(top))))
        let rotated = CaptureDisplay(id: 8, frame: display.frame, scale: 2, rotation: 180)
        let newRegion = try XCTUnwrap(CaptureRegion(display: rotated, from: .zero, to: CGPoint(x: 20,y: 20)))
        XCTAssertNil(freeze.crop(newRegion))
    }

    @MainActor func testFrozenCanvasActualHiddenSelectionAndRender() throws {
        let source = try Self.syntheticImage(width: 600,height: 400)
        let display = CaptureDisplay(id: 5, frame: CGRect(x: 0,y: 0,width: 600,height: 400), scale: 1)
        var selection: CaptureRegion?
        let canvas = CaptureFrozenCanvas(display: display, image: source, selected: { selection = $0 }, cancelled: {})
        XCTAssertNil(canvas.window)
        canvas.selection.beginSelection(at: CGPoint(x: 55,y: 45))
        canvas.selection.updateSelection(to: CGPoint(x: 280,y: 185))
        canvas.layoutSubtreeIfNeeded()
        let bitmap = try XCTUnwrap(canvas.bitmapImageRepForCachingDisplay(in: canvas.bounds))
        canvas.cacheDisplay(in: canvas.bounds, to: bitmap)
        let sx = Double(bitmap.pixelsWide) / canvas.bounds.width
        let sy = Double(bitmap.pixelsHigh) / canvas.bounds.height
        let inside = try XCTUnwrap(bitmap.colorAt(x: Int(100*sx),y: Int(100*sy))?.usingColorSpace(.deviceRGB))
        let outside = try XCTUnwrap(bitmap.colorAt(x: Int(400*sx),y: Int(100*sy))?.usingColorSpace(.deviceRGB))
        XCTAssertGreaterThan(inside.redComponent, 0.8)
        XCTAssertGreaterThan(inside.redComponent - outside.redComponent, 0.20)
        if let dir = ProcessInfo.processInfo.environment["WINMAC_PANEL_SNAPSHOTS"] {
            try XCTUnwrap(bitmap.representation(using: .png, properties: [:])).write(to: URL(fileURLWithPath: dir).appendingPathComponent("L2-frozen-canvas-fixture.png"))
        }
        canvas.selection.finishSelection(at: CGPoint(x: 280,y: 185))
        XCTAssertNil(selection)
        XCTAssertTrue(canvas.selection.confirmKeyboardSelection())
        let selected = try XCTUnwrap(selection)
        XCTAssertEqual(selected.pixelWidth, 225); XCTAssertEqual(selected.pixelHeight, 140)
        let cropped = try XCTUnwrap(FrozenCapture(display: display, image: source).crop(selected))
        XCTAssertEqual(cropped.width, 225); XCTAssertEqual(cropped.height, 140)
    }

    @MainActor func testTextColorAndUndoActualPixelsNoExport() throws {
        let base = try Self.syntheticImage(width: 240,height: 150)
        let doc = CaptureDocument(image: base)
        doc.select(.text); doc.color = .green
        doc.beginText(at: CGPoint(x: 0.1,y: 0.1)); doc.textDraft = "QA"
        doc.commitText()
        XCTAssertNil(doc.textAnchor); XCTAssertEqual(doc.annotations.strokes.first?.text, "QA")
        let png = try XCTUnwrap(doc.png())
        let src = try XCTUnwrap(CGImageSourceCreateWithData(png as CFData,nil))
        let rep = NSBitmapImageRep(cgImage: try XCTUnwrap(CGImageSourceCreateImageAtIndex(src,0,nil)))
        var greenPixels = 0
        for x in 20..<100 { for y in 10..<50 {
            if let c = rep.colorAt(x: x,y:y)?.usingColorSpace(.deviceRGB), c.greenComponent > c.redComponent + 0.15 && c.greenComponent > c.blueComponent + 0.1 { greenPixels += 1 }
        }}
        XCTAssertGreaterThan(greenPixels, 5)
        doc.beginText(at: CGPoint(x: 0.5,y: 0.5)); doc.textDraft = "not committed"; doc.cancelText()
        XCTAssertEqual(doc.annotations.strokes.count, 1)
        doc.undo(); XCTAssertEqual(doc.png(), CaptureAnnotations().png(base: base))
        doc.select(.rectangle); doc.color = .blue
        doc.preview = CaptureStroke(tool: .rectangle, points: [CGPoint(x: 0.1,y: 0.15), CGPoint(x: 0.7,y: 0.45)], color: doc.color)
        doc.commit()
        let result = try XCTUnwrap(doc.annotations.render(base: base))
        let pixel = try XCTUnwrap(NSBitmapImageRep(cgImage: result).colorAt(x: 24,y: 23)?.usingColorSpace(.deviceRGB))
        XCTAssertGreaterThan(pixel.blueComponent, pixel.redComponent * 2)
    }

    @MainActor func testL2NativeEditorTextAndShortcutStatesOffscreen() throws {
        for language in L10n.Language.allCases {
            try L10n.$languageOverride.withValue(language) {
                try renderNativeEditorTextAndShortcutStates(dir: LocalizedFixturePath.make(language))
            }
        }
    }

    @MainActor private func renderNativeEditorTextAndShortcutStates(dir: String?) throws {
        let base = try Self.syntheticImage(width: 360,height: 240)
        let doc = CaptureDocument(image: base)
        doc.select(.text); doc.color = .green; doc.beginText(at: CGPoint(x: 0.15,y: 0.12)); doc.textDraft = "winMac QA"; doc.commitText()
        doc.select(.arrow); doc.color = .red
        doc.preview = CaptureStroke(tool: .arrow, points: [CGPoint(x: 0.2,y: 0.35),CGPoint(x: 0.8,y: 0.48)], color: doc.color); doc.commit()
        let name = "WinMac.L2.\(UUID())"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: name)); defer { defaults.removePersistentDomain(forName: name) }
        let settings = AppSettings(defaults: defaults)
        let selection = PanelSelection(); selection.tab = .screen
        let chord = CaptureShortcut(keyCode: 1, modifiers: UInt32(controlKey | optionKey | shiftKey), keyLabel: "S")
        for scheme in [ColorScheme.light,.dark] {
            let appearance = NSAppearance(named: scheme == .dark ? .darkAqua : .aqua)
            doc.color = .green
            for editing in [false,true] {
                if editing { doc.select(.text); doc.beginText(at: CGPoint(x: 0.1,y: 0.55)); doc.textDraft = "Text fixture" } else { doc.cancelText() }
                let host = NSHostingView(rootView: CaptureEditor(document: doc, copy: {}, save: {}, cancel: {})
                    .environment(\.colorScheme,scheme).environment(\.displayScale,2).frame(width: 600,height: 400))
                host.appearance = appearance; host.frame = CGRect(x: 0,y: 0,width: 600,height: 400); host.layoutSubtreeIfNeeded()
                if let dir { try snapshot(host, dir: dir, name: "L2-editor-\(scheme)-\(editing ? "text-entry" : "committed").png") }
                XCTAssertNil(host.window)
            }
            for editing in [false,true] {
                doc.cancelText()
                if editing { doc.select(.text); doc.beginText(at:CGPoint(x:0.1,y:0.12)); doc.textDraft=L10n.language == .tr ? "Taslak metin" : "Draft text" }
                let host=NSHostingView(rootView:CaptureEditor(document:doc,copy:{},save:{},cancel:{},
                    error:L10n.text("Ekran görüntüsü alınamadı. İzinleri kontrol edip yeniden dene."))
                    .environment(\.colorScheme,scheme).environment(\.displayScale,2).frame(width:360,height:200))
                host.appearance=appearance
                host.frame=CGRect(x:0,y:0,width:360,height:200); host.layoutSubtreeIfNeeded()
                XCTAssertEqual(host.fittingSize.width,360,accuracy:1)
                XCTAssertEqual(host.fittingSize.height,200,accuracy:1)
                if let dir { try snapshot(host,dir:dir,name:"D1-editor-\(scheme)-narrow-\(editing ? "draft" : "error").png") }
            }
            doc.cancelText()
            for mode in ["unassigned","assigned","pending","recording","conflict"] {
                settings.screenCaptureShortcut = mode == "unassigned" ? nil : chord
                let status = PanelStatus(trusted: true, paused: false, screenCapturePermitted: mode != "pending", captureHotKeyActive: mode == "assigned", captureHotKeyError: mode == "conflict" ? L10n.format("macOS bu kısayolu kaydedemedi (%@); başka bir kısayolla çakışıyor olabilir.", "-9878") : nil)
                let host = NSHostingView(rootView: SettingsPanel(settings: settings, selection: selection, status: status,
                    openPermissions: {}, togglePause: {}, quit: {}, close: {}, shortcutRecordingFixture: mode == "recording")
                    .environment(\.colorScheme, scheme).background(scheme == .dark ? Color(white: 0.17) : Color(white: 0.93)))
                host.appearance = appearance
                let size = host.fittingSize; XCTAssertEqual(size.width, 388, accuracy: 1); XCTAssertLessThan(size.height, 390)
                host.frame = CGRect(origin: .zero,size: size); host.layoutSubtreeIfNeeded()
                if let dir { try snapshot(host, dir: dir, name: "L2-shortcut-\(scheme)-\(mode).png") }
            }
        }
        doc.cancelText()
    }

    @MainActor func testSinglePenAndHighlightPointActualPixelsAndUndo() throws {
        let base=try Self.syntheticImage(width:240,height:150)
        for tool in [CaptureTool.pen,.highlight] {
            let doc=CaptureDocument(image:base)
            doc.select(tool)
            doc.color = .red
            let center=CGPoint(x:0.5,y:0.4)
            doc.preview=CaptureStroke(tool:tool,points:[center],color:.red)
            doc.preview?.append(center)
            XCTAssertEqual(doc.preview?.points.count,1)
            doc.commit()
            XCTAssertEqual(doc.annotations.strokes.count,1)
            let rendered=try XCTUnwrap(doc.annotations.render(base:base))
            let raw=NSBitmapImageRep(cgImage:base),marked=NSBitmapImageRep(cgImage:rendered)
            let a=try XCTUnwrap(raw.colorAt(x:120,y:60)?.usingColorSpace(.sRGB))
            let b=try XCTUnwrap(marked.colorAt(x:120,y:60)?.usingColorSpace(.sRGB))
            XCTAssertLessThan(b.greenComponent,a.greenComponent-0.15,tool.rawValue)
            if tool == .pen { XCTAssertGreaterThan(b.redComponent,b.greenComponent*1.5) }
            let far=try XCTUnwrap(marked.colorAt(x:20,y:20)?.usingColorSpace(.sRGB))
            let originalFar=try XCTUnwrap(raw.colorAt(x:20,y:20)?.usingColorSpace(.sRGB))
            XCTAssertEqual(far.greenComponent,originalFar.greenComponent,accuracy:0.01)
            doc.undo();XCTAssertTrue(doc.annotations.strokes.isEmpty)
            XCTAssertTrue(doc.annotations.render(base:base) === base)
        }
    }

    @MainActor func testWideGamutCropMarkedPreviewAndPNGKeepRGBProfile() throws {
        let space=try XCTUnwrap(CGColorSpace(name:CGColorSpace.displayP3))
        let context=try XCTUnwrap(CGContext(data:nil,width:40,height:40,bitsPerComponent:8,bytesPerRow:0,
            space:space,bitmapInfo:CGImageAlphaInfo.premultipliedLast.rawValue))
        let green=try XCTUnwrap(CGColor(colorSpace:space,components:[0,1,0,1]))
        context.setFillColor(green);context.fill(CGRect(x:0,y:0,width:40,height:40))
        let base=try XCTUnwrap(context.makeImage())
        let display=CaptureDisplay(id:1,frame:CGRect(x:0,y:0,width:40,height:40),scale:1)
        let region=try XCTUnwrap(CaptureRegion(display:display,from:CGPoint(x:5,y:5),to:CGPoint(x:35,y:35)))
        let crop=try XCTUnwrap(FrozenCapture(display:display,image:base).crop(region))
        XCTAssertEqual(crop.colorSpace?.name,space.name)
        let doc=CaptureDocument(image:crop)
        doc.preview=CaptureStroke(tool:.pen,points:[CGPoint(x:0.4,y:0.4)],color:.red);doc.commit()
        let marked=try XCTUnwrap(doc.annotations.render(base:crop))
        let preview=try XCTUnwrap(doc.previewRaster(size:CGSize(width:30,height:30),scale:1))
        XCTAssertEqual(marked.colorSpace?.name,space.name)
        XCTAssertEqual(preview.colorSpace?.name,space.name)
        let png=try XCTUnwrap(doc.png())
        let source=try XCTUnwrap(CGImageSourceCreateWithData(png as CFData,nil))
        let decoded=try XCTUnwrap(CGImageSourceCreateImageAtIndex(source,0,nil))
        // NSBitmapImageRep.colorAt may reinterpret an imported CGImage
        // through device RGB. Measure the real tagged color conversion into
        // an explicit P3 RGBA context instead, including decoded PNG.
        for image in [base,crop,marked,preview,decoded] {
            let pixel=try XCTUnwrap(image.cropping(to:CGRect(x:3,y:3,width:1,height:1)))
            let sample=try XCTUnwrap(CGContext(data:nil,width:1,height:1,bitsPerComponent:8,bytesPerRow:4,
                space:space,bitmapInfo:CGImageAlphaInfo.premultipliedLast.rawValue | CGBitmapInfo.byteOrder32Big.rawValue))
            sample.draw(pixel,in:CGRect(x:0,y:0,width:1,height:1))
            let bytes=try XCTUnwrap(sample.data).assumingMemoryBound(to:UInt8.self)
            XCTAssertLessThan(bytes[0],7)
            XCTAssertGreaterThan(bytes[1],247)
            XCTAssertLessThan(bytes[2],7)
            XCTAssertEqual(image.colorSpace?.model,.rgb)
        }
    }

    @MainActor func testD1PreviewRasterBoundedAndInvalidatedOnlyByCommitOrGeometry() throws {
        let image=try Self.syntheticImage(width:240,height:150)
        let doc=CaptureDocument(image:image)
        let size=CGSize(width:120,height:75)
        let first=try XCTUnwrap(doc.previewRaster(size:size,scale:2))
        XCTAssertEqual(first.width,240); XCTAssertEqual(first.height,150)
        XCTAssertEqual(doc.previewRasterBuilds,1)
        let original=NSBitmapImageRep(cgImage:image),preview=NSBitmapImageRep(cgImage:first)
        for point in [(12,12),(12,130)] {
            let a=try XCTUnwrap(original.colorAt(x:point.0,y:point.1)?.usingColorSpace(.deviceRGB))
            let b=try XCTUnwrap(preview.colorAt(x:point.0,y:point.1)?.usingColorSpace(.deviceRGB))
            XCTAssertEqual(a.redComponent,b.redComponent,accuracy:0.02)
            XCTAssertEqual(a.blueComponent,b.blueComponent,accuracy:0.02)
        }
        doc.preview=CaptureStroke(tool:.arrow,points:[CGPoint(x:0.1,y:0.1),CGPoint(x:0.9,y:0.5)])
        XCTAssertTrue(first === doc.previewRaster(size:size,scale:2))
        XCTAssertEqual(doc.previewRasterBuilds,1)
        doc.commit()
        let committed=try XCTUnwrap(doc.previewRaster(size:size,scale:2))
        XCTAssertFalse(first === committed)
        XCTAssertEqual(doc.previewRasterBuilds,2)
        let full=try XCTUnwrap(doc.annotations.render(base:image))
        let pixels=NSBitmapImageRep(cgImage:committed),export=NSBitmapImageRep(cgImage:full)
        for y in stride(from:10,to:140,by:10) {
            for x in stride(from:10,to:230,by:10) {
                let a=try XCTUnwrap(pixels.colorAt(x:x,y:y)?.usingColorSpace(.deviceRGB))
                let b=try XCTUnwrap(export.colorAt(x:x,y:y)?.usingColorSpace(.deviceRGB))
                XCTAssertEqual(a.redComponent,b.redComponent,accuracy:0.02)
                XCTAssertEqual(a.blueComponent,b.blueComponent,accuracy:0.02)
            }
        }
        doc.undo()
        XCTAssertFalse(committed === doc.previewRaster(size:size,scale:2))
        XCTAssertEqual(doc.previewRasterBuilds,3)
        let capped=try XCTUnwrap(doc.previewRaster(size:CGSize(width:8000,height:4000),scale:2))
        XCTAssertLessThanOrEqual(capped.width*capped.height,CapturePreviewRaster.maxPixels)
        XCTAssertEqual(doc.previewRasterBuilds,4)
        XCTAssertEqual(full.width,image.width); XCTAssertEqual(full.height,image.height)
    }

    @MainActor func testD1SelectionDamageBoundedAndOldRegionIncluded() throws {
        let display=CaptureDisplay(id:1,frame:CGRect(x:0,y:0,width:1000,height:700),scale:2)
        let view=CaptureSelectionView(display:display,selected:{_ in XCTFail("no crop")},cancelled:{})
        view.beginSelection(at:CGPoint(x:120,y:120))
        view.updateSelection(to:CGPoint(x:260,y:240))
        XCTAssertGreaterThanOrEqual(view.lastInvalidatedArea,140*120)
        XCTAssertLessThan(view.lastInvalidatedArea,1000*700)
        view.finishSelection(at:CGPoint(x:260,y:240))
        view.beginSelection(at:CGPoint(x:180,y:180))
        view.updateSelection(to:CGPoint(x:220,y:220))
        XCTAssertGreaterThanOrEqual(view.lastInvalidatedArea,180*160)
        XCTAssertLessThan(view.lastInvalidatedArea,1000*700)
    }

    /// Opt-in local fixture: no screen pixels, global events, clipboard or
    /// real display. Measures synchronous AppKit cache redraw, not compositor FPS.
    @MainActor func testD1Synthetic32MPAndDragTiming() throws {
        guard ProcessInfo.processInfo.environment["WINMAC_CAPTURE_BENCH"] == "1" else {
            throw XCTSkip("Opt-in synthetic performance fixture")
        }
        let clock=ContinuousClock()
        func milliseconds(_ duration:Duration)->Double {
            Double(duration.components.seconds)*1000 + Double(duration.components.attoseconds)/1e15
        }
        func report(_ label:String, _ values:[Double]) {
            let sorted=values.sorted()
            print("D1_PERF \(label): n=\(sorted.count) p50=\(sorted[sorted.count/2])ms p95=\(sorted[min(sorted.count-1,Int(ceil(Double(sorted.count)*0.95))-1)])ms max=\(sorted.last!)ms")
        }
        let start=clock.now
        let image=try Self.syntheticImage(width:8000,height:4000)
        print("D1_PERF synthetic 32MP create=\(milliseconds(start.duration(to:clock.now)))ms")
        let display=CaptureDisplay(id:1,frame:CGRect(x:0,y:0,width:2000,height:1000),scale:4)
        let frozen=CaptureFrozenCanvas(display:display,image:image,selected:{_ in XCTFail("no export")},cancelled:{})
        let shade=frozen.selection
        shade.beginSelection(at:CGPoint(x:100,y:100))
        var times=[Double]()
        for n in 0..<20 {
            let begin=clock.now
            shade.updateSelection(to:CGPoint(x:700+n*40,y:400+n*20))
            let rep=try XCTUnwrap(shade.bitmapImageRepForCachingDisplay(in:shade.bounds))
            shade.cacheDisplay(in:shade.bounds,to:rep)
            times.append(milliseconds(begin.duration(to:clock.now)))
        }
        report("2000×1000pt shade full cache",times)
        print("D1_PERF last requested dirty area=\(shade.lastInvalidatedArea) / \(shade.bounds.width*shade.bounds.height) pt²")
        let doc=CaptureDocument(image:image)
        for i in 0..<50 {
            doc.preview=CaptureStroke(tool:.arrow,points:[CGPoint(x:0.1,y:Double(i)/80),CGPoint(x:0.8,y:0.9)])
            doc.commit()
        }
        let host=NSHostingView(rootView:CaptureEditor(document:doc,copy:{XCTFail("no copy")},save:{XCTFail("no save")},cancel:{}).environment(\.displayScale,2).frame(width:640,height:420))
        host.frame=CGRect(x:0,y:0,width:640,height:420)
        times=[]
        for n in 0..<20 {
            let begin=clock.now
            doc.preview=CaptureStroke(tool:.rectangle,points:[CGPoint(x:0.1,y:0.1),CGPoint(x:0.5+Double(n)/80,y:0.8)])
            host.layoutSubtreeIfNeeded()
            let rep=try XCTUnwrap(host.bitmapImageRepForCachingDisplay(in:host.bounds))
            host.cacheDisplay(in:host.bounds,to:rep)
            times.append(milliseconds(begin.duration(to:clock.now)))
        }
        report("32MP source 50 marks editor full cache",times)
        print("D1_PERF first=\(times.first!)ms preview builds=\(doc.previewRasterBuilds)")
        report("32MP source 50 marks editor warm",Array(times.dropFirst()))
        XCTAssertNil(host.window); XCTAssertNil(frozen.window)
    }

    @MainActor private func snapshot(_ view: NSView, dir: String, name: String) throws {
        let bitmap = try XCTUnwrap(view.bitmapImageRepForCachingDisplay(in: view.bounds))
        view.cacheDisplay(in: view.bounds, to: bitmap)
        try XCTUnwrap(bitmap.representation(using: .png, properties: [:])).write(to: URL(fileURLWithPath: dir).appendingPathComponent(name))
    }
}
