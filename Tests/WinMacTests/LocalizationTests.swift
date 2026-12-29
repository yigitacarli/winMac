import XCTest
import AppKit
@testable import WinMac

final class LocalizationTests: XCTestCase {
    func testPreferredLanguageAndBothCompleteCatalogs() {
        XCTAssertEqual(L10n.Language.resolve(["tr-TR"]), .tr)
        XCTAssertEqual(L10n.Language.resolve(["tr"]), .tr)
        XCTAssertEqual(L10n.Language.resolve(["en-GB"]), .en)
        XCTAssertEqual(L10n.Language.resolve(["de-DE", "tr"]), .en)
        XCTAssertEqual(L10n.Language.resolve([]), .en)
        XCTAssertTrue(L10n.validateCatalogs())
        L10n.$languageOverride.withValue(.en) {
            XCTAssertEqual(PanelTab.allCases.map(\.title), ["Mouse", "Snap", "Auto Quit", "Keyboard", "Screen", "General"])
            XCTAssertEqual(PanelTab.screen.accessibilityTitle, "Screenshot")
            XCTAssertEqual(KeyboardRemapPolicy.mappings.map(\.label), ["Copy", "Paste", "Cut", "Undo", "Select all", "Save", "Find"])
            XCTAssertEqual(CaptureTool.allCases.map(\.title), ["Pen", "Rectangle", "Arrow", "Highlight", "Text"])
            XCTAssertEqual(CaptureColor.green.title, "Green")
            XCTAssertEqual(L10n.format("Uyarı: %@", "example"), "Warning: example")
            XCTAssertEqual(PanelValueFormat.multiplier.formatted(1.25), "1.25×")
            XCTAssertEqual(L10n.format("Tuş %@", "123"), "Key 123")
        }
        L10n.$languageOverride.withValue(.tr) {
            XCTAssertEqual(PanelTab.allCases.map(\.title), ["Fare", "Yaslama", "Oto. Çıkış", "Klavye", "Ekran", "Genel"])
            XCTAssertEqual(PanelTab.screen.accessibilityTitle, "Ekran görüntüsü")
            XCTAssertEqual(KeyboardRemapPolicy.mappings.map(\.label), ["Kopyala", "Yapıştır", "Kes", "Geri al", "Tümünü seç", "Kaydet", "Bul"])
            XCTAssertEqual(CaptureTool.allCases.map(\.title), ["Kalem", "Dikdörtgen", "Ok", "Vurgula", "Metin"])
            XCTAssertEqual(CaptureColor.green.title, "Yeşil")
            XCTAssertEqual(L10n.format("Uyarı: %@", "example"), "Uyarı: example")
            XCTAssertEqual(PanelValueFormat.multiplier.formatted(1.25), "1,25×")
        }
    }

    func testPackagedResourceResolutionUsesAppContentsResources() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let app = root.appendingPathComponent("Sample.app")
        let resource = app.appendingPathComponent("Contents/Resources/WinMac_WinMac.bundle")
        let bundleInfo = resource.appendingPathComponent("Contents/Info.plist")
        let appInfo = app.appendingPathComponent("Contents/Info.plist")
        try FileManager.default.createDirectory(at: bundleInfo.deletingLastPathComponent(), withIntermediateDirectories: true)
        func plist(_ id: String, _ type: String) throws -> Data {
            try PropertyListSerialization.data(fromPropertyList: ["CFBundleIdentifier": id, "CFBundlePackageType": type,
                "CFBundleDevelopmentRegion": "en"], format: .xml, options: 0)
        }
        try plist("example.fixture", "APPL").write(to: appInfo)
        try plist("example.fixture.resources", "BNDL").write(to: bundleInfo)
        let bundle = try XCTUnwrap(Bundle(url: app))
        let localized = try XCTUnwrap(L10n.packagedResources(in: bundle))
        XCTAssertEqual(localized.bundleURL.standardizedFileURL, resource.standardizedFileURL)
        XCTAssertNil(L10n.packagedResources(in: localized))
    }
}

enum LocalizedFixturePath {
    static func make(_ language: L10n.Language) throws -> String? {
        guard let root = ProcessInfo.processInfo.environment["WINMAC_PANEL_SNAPSHOTS"] else { return nil }
        let path = URL(fileURLWithPath: root).appendingPathComponent(language.rawValue, isDirectory: true)
        try FileManager.default.createDirectory(at: path, withIntermediateDirectories: true)
        return path.path
    }
}

import SwiftUI

extension LocalizationTests {
    /// Public preview assets are real production SwiftUI/AppKit component
    /// renders with user-independent sample data; no window or desktop capture.
    @MainActor func testPublicPreviewNativePanelsAndEditor() throws {
        let suite = "winmac.localized-preview.\(UUID())"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let settings = AppSettings(defaults: defaults)
        settings.mousePointerEnabled = true
        settings.mousePointerTrackingSpeed = 1.15
        settings.mousePointerDisableAccel = true
        settings.scrollPreferences = .init(speed: 1.25, inverted: true, duration: 0.20)
        let selection = PanelSelection()
        let status = PanelStatus(trusted: true, paused: false, mouse: .applied(1),
            scroll: .ready, scrollControlsAvailable: true)

        for language in L10n.Language.allCases {
            try L10n.$languageOverride.withValue(language) {
                let root = ProcessInfo.processInfo.environment["WINMAC_PUBLIC_PREVIEW"]
                for scheme in [ColorScheme.light, .dark] {
                    let host = NSHostingView(rootView: SettingsPanel(settings: settings, selection: selection, status: status,
                        openPermissions: {}, togglePause: {}, quit: {}, close: {})
                        .environment(\.colorScheme, scheme)
                        .background(scheme == .dark ? Color(white: 0.17) : Color(white: 0.93)))
                    host.appearance = NSAppearance(named: scheme == .dark ? .darkAqua : .aqua)
                    let size = host.fittingSize
                    XCTAssertEqual(size.width, 388, accuracy: 1)
                    XCTAssertLessThan(size.height, 500)
                    host.frame = CGRect(origin: .zero, size: size)
                    host.layoutSubtreeIfNeeded()
                    XCTAssertNil(host.window)
                    if let root { try snapshot(host, root: root, file: "mouse-\(language.rawValue)-\(scheme).png") }
                }

                let image = try sampleChecklist(language)
                let document = CaptureDocument(image: image)
                let yellow = CaptureStroke(tool: .highlight, points: [CGPoint(x: 0.20,y: 0.44), CGPoint(x: 0.68,y: 0.44)], color: .yellow)
                document.preview = yellow; document.commit()
                document.preview = CaptureStroke(tool: .arrow, points: [CGPoint(x: 0.82,y: 0.75),CGPoint(x: 0.45,y: 0.65)], color: .red)
                document.commit()
                document.select(.arrow)
                document.color = .red
                XCTAssertEqual(document.annotations.strokes.count, 2)
                let editor = NSHostingView(rootView: CaptureEditor(document: document, copy: { XCTFail("no user clipboard") },
                    save: { XCTFail("no user files") }, cancel: {})
                    .environment(\.colorScheme, .light).environment(\.displayScale, 2).frame(width: 620, height: 400))
                editor.appearance = NSAppearance(named: .aqua)
                editor.frame = CGRect(x: 0, y: 0, width: 620, height: 400)
                editor.layoutSubtreeIfNeeded()
                XCTAssertNil(editor.window)
                if let root { try snapshot(editor, root: root, file: "capture-\(language.rawValue).png") }
            }
        }
    }

    /// Backdrop policy only: the live native popover shows its own material,
    /// accessibility fallback is opaque; existing snapshot defaults remain
    /// deterministic. No user settings, no shown window, no desktop capture.
    @MainActor func testNativePopoverBackdropPolicyAndPreviewFixture() throws {
        for highContrast in [false,true] {
            for reduceTransparency in [false,true] {
                XCTAssertEqual(PanelBackdropMode.nativePopover.showsNativeMaterial(highContrast:highContrast,
                                  reduceTransparency:reduceTransparency), !highContrast && !reduceTransparency)
                XCTAssertFalse(PanelBackdropMode.opaqueFixture.showsNativeMaterial(highContrast:highContrast,
                                  reduceTransparency:reduceTransparency))
            }
        }
        let suite="winmac.backdrop-preview.\(UUID())"
        let defaults=try XCTUnwrap(UserDefaults(suiteName:suite))
        defer{defaults.removePersistentDomain(forName:suite)}
        let settings=AppSettings(defaults:defaults)
        settings.mousePointerEnabled=true
        settings.mousePointerTrackingSpeed=1.15
        settings.mousePointerDisableAccel=true
        settings.scrollPreferences = .init(speed:1.25,inverted:true,duration:0.20)
        let selection=PanelSelection()
        let status=PanelStatus(trusted:true,paused:false,mouse:.applied(1),scroll:.ready,scrollControlsAvailable:true)
        let output=ProcessInfo.processInfo.environment["WINMAC_BACKDROP_PREVIEW"]
        try L10n.$languageOverride.withValue(.tr) {
            for scheme in [ColorScheme.light,.dark] {
                var referenceSize:CGSize?
                for mode in [PanelBackdropMode.opaqueFixture,.nativePopover] {
                    for (accessibility,highContrast,reduceTransparency) in [
                        ("normal",false,false),("reduced",false,true),("high-contrast",true,false)
                    ] {
                        let view=SettingsPanel(settings:settings,selection:selection,status:status,
                            openPermissions:{},togglePause:{},quit:{},close:{},
                            accessibilityFixture:.init(highContrast:highContrast,reduceTransparency:reduceTransparency),
                            backdropMode:mode)
                            .environment(\.colorScheme,scheme)
                        let host=NSHostingView(rootView:view)
                        let appearance=NSAppearance(named:highContrast ?
                            (scheme == .dark ? .accessibilityHighContrastDarkAqua:.accessibilityHighContrastAqua) :
                            (scheme == .dark ? .darkAqua:.aqua))
                        host.appearance=appearance
                        let size=host.fittingSize
                        XCTAssertEqual(size.width,388,accuracy:1)
                        if let referenceSize {
                            XCTAssertEqual(size.width,referenceSize.width,accuracy:0.5)
                            XCTAssertEqual(size.height,referenceSize.height,accuracy:0.5)
                        } else {referenceSize=size}
                        host.frame=CGRect(origin:.zero,size:size)
                        host.layoutSubtreeIfNeeded()
                        XCTAssertNil(host.window)
                        if let output {
                            let name="\(mode == .nativePopover ? "native":"opaque")-\(scheme)-\(accessibility)"
                            try snapshot(host,root:output,file:"root-\(name).png")
                            // Actual AppKit semantic popover material over
                            // an exclusively generated backdrop. This hidden
                            // fixture cannot prove live behind-window blur.
                            let bounds=CGRect(origin:.zero,size:size)
                            let window=NSWindow(contentRect:bounds,styleMask:[.borderless],backing:.buffered,defer:true)
                            window.isReleasedWhenClosed=false
                            defer{window.close()}
                            window.appearance=appearance
                            let container=NSView(frame:bounds)
                            container.wantsLayer=true
                            container.layer?.backgroundColor=(scheme == .dark
                                ? NSColor(srgbRed:0.19,green:0.23,blue:0.29,alpha:1)
                                : NSColor(srgbRed:0.80,green:0.88,blue:0.98,alpha:1)).cgColor
                            // Smooth, generated neutral color field. It
                            // illustrates reveal-through, not a claim that
                            // hidden cacheDisplay renders live compositor blur.
                            let colors:[NSColor]=scheme == .dark
                                ? [.init(srgbRed:0.20,green:0.22,blue:0.25,alpha:1),.init(srgbRed:0.29,green:0.28,blue:0.30,alpha:1)]
                                : [.init(srgbRed:0.89,green:0.91,blue:0.94,alpha:1),.init(srgbRed:0.91,green:0.91,blue:0.88,alpha:1)]
                            let gradient=CAGradientLayer()
                            gradient.colors=colors.map(\.cgColor)
                            gradient.startPoint=CGPoint(x:0,y:0)
                            gradient.endPoint=CGPoint(x:1,y:1)
                            gradient.frame=bounds
                            container.layer?.addSublayer(gradient)
                            let material=NSVisualEffectView(frame:bounds)
                            material.material = .popover
                            material.blendingMode = .withinWindow
                            material.state = .active
                            material.appearance=appearance
                            container.addSubview(material)
                            container.addSubview(host)
                            window.contentView=container
                            container.layoutSubtreeIfNeeded()
                            XCTAssertFalse(window.isVisible)
                            try snapshot(container,root:output,file:"material-\(name).png")
                        }
                    }
                }
            }
        }
    }

    /// Preview each actual native tab using only isolated generated
    /// preferences and a synthetic catalog. No installed application lookup
    /// or personal desktop. The hidden material is a compositing fixture,
    /// not a screenshot of the live WindowServer backdrop.
    @MainActor func testNeutralSurfacesNativeAllTabs() throws {
        let suite="winmac.neutral-preview.\(UUID())"
        let defaults=try XCTUnwrap(UserDefaults(suiteName:suite))
        defer{defaults.removePersistentDomain(forName:suite)}
        let settings=AppSettings(defaults:defaults)
        settings.mousePointerEnabled=true
        settings.mousePointerTrackingSpeed=1.15
        settings.mousePointerDisableAccel=true
        settings.scrollPreferences = .init(speed:1.25,inverted:true,duration:0.20)
        settings.windowSnapEnabled=true
        settings.dragToSnapEnabled=true
        settings.snapShortcutsEnabled=true
        settings.swiftQuitEnabled=true
        settings.ctrlToCmdRemapEnabled=true
        let selection=PanelSelection()
        let catalog=PanelAppCatalog(lookup:{ id in
            let name=id.split(separator:".").last.map{String($0).capitalized} ?? "Sample"
            return .init(id:id,name:name,availability:.installed)
        },running:{[]})
        let status=PanelStatus(trusted:true,paused:false,mouse:.applied(1),scroll:.ready,
                               scrollControlsAvailable:true,screenCapturePermitted:true)
        let output=ProcessInfo.processInfo.environment["WINMAC_NEUTRAL_PREVIEW"]
        try L10n.$languageOverride.withValue(.tr) {
            for scheme in [ColorScheme.light,.dark] {
                for tab in PanelTab.allCases {
                    selection.tab=tab
                    let panel=SettingsPanel(settings:settings,selection:selection,status:status,
                        openPermissions:{},togglePause:{},quit:{},close:{},appCatalog:catalog,
                        accessibilityFixture:.init(highContrast:false,reduceTransparency:false),backdropMode:.nativePopover)
                        .environment(\.colorScheme,scheme)
                        .environment(\.controlActiveState,.key)
                    let host=NSHostingView(rootView:panel)
                    let appearance=NSAppearance(named:scheme == .dark ? .darkAqua:.aqua)
                    host.appearance=appearance
                    let size=host.fittingSize
                    XCTAssertEqual(size.width,388,accuracy:1)
                    XCTAssertLessThanOrEqual(size.height,700)
                    host.frame=CGRect(origin:.zero,size:size)
                    host.layoutSubtreeIfNeeded()
                    XCTAssertNil(host.window)
                    guard let output else {continue}
                    try snapshot(host,root:output,file:"root-\(tab.rawValue)-\(scheme).png")
                    // Public active-appearance override renders the actual
                    // native switch/tinted buttons in their key state on an
                    // exclusively generated background. No shown window,
                    // and no claim of a live WindowServer material capture.
                    let backdrop=LinearGradient(colors:[Color(white:scheme == .dark ? 0.20:0.88),
                                                         Color(white:scheme == .dark ? 0.29:0.92)],
                                                startPoint:.topLeading,endPoint:.bottomTrailing)
                    let active=NSHostingView(rootView:panel.background(backdrop))
                    active.appearance=appearance
                    active.frame=CGRect(origin:.zero,size:size);active.layoutSubtreeIfNeeded()
                    XCTAssertNil(active.window)
                    try snapshot(active,root:output,file:"active-\(tab.rawValue)-\(scheme).png")
                    let bounds=CGRect(origin:.zero,size:size)
                    let window=NSWindow(contentRect:bounds,styleMask:[.borderless],backing:.buffered,defer:true)
                    window.isReleasedWhenClosed=false
                    defer{window.close()}
                    window.appearance=appearance
                    let backing=NSView(frame:bounds);backing.wantsLayer=true
                    let colors:[NSColor]=scheme == .dark
                        ? [.init(white:0.20,alpha:1),.init(white:0.29,alpha:1)]
                        : [.init(white:0.88,alpha:1),.init(white:0.92,alpha:1)]
                    let gradient=CAGradientLayer()
                    gradient.colors=colors.map(\.cgColor);gradient.frame=bounds
                    gradient.startPoint=CGPoint(x:0,y:0);gradient.endPoint=CGPoint(x:1,y:1)
                    backing.layer?.addSublayer(gradient)
                    let material=NSVisualEffectView(frame:bounds)
                    material.material = .popover;material.blendingMode = .withinWindow;material.state = .active
                    material.appearance=appearance
                    backing.addSubview(material);backing.addSubview(host);window.contentView=backing
                    backing.layoutSubtreeIfNeeded()
                    XCTAssertFalse(window.isVisible)
                    try snapshot(backing,root:output,file:"material-\(tab.rawValue)-\(scheme).png")
                }
                if let output {
                    selection.tab = .screen
                    let denied=PanelStatus(trusted:true,paused:false,screenCapturePermitted:false)
                    let backdrop=LinearGradient(colors:[Color(white:scheme == .dark ? 0.20:0.88),
                                                         Color(white:scheme == .dark ? 0.29:0.92)],
                                                startPoint:.topLeading,endPoint:.bottomTrailing)
                    let host=NSHostingView(rootView:SettingsPanel(settings:settings,selection:selection,status:denied,
                        openPermissions:{},togglePause:{},quit:{},close:{},appCatalog:catalog,
                        backdropMode:.nativePopover).environment(\.colorScheme,scheme)
                        .environment(\.controlActiveState,.key).background(backdrop))
                    host.appearance=NSAppearance(named:scheme == .dark ? .darkAqua:.aqua)
                    host.frame=CGRect(origin:.zero,size:host.fittingSize);host.layoutSubtreeIfNeeded()
                    XCTAssertNil(host.window)
                    try snapshot(host,root:output,file:"active-screen-denied-\(scheme).png")
                }
            }
        }
        if let output {
            try L10n.$languageOverride.withValue(.tr) {
                for scheme in [ColorScheme.light,.dark] {
                    let document=CaptureDocument(image:try sampleChecklist(.tr))
                    document.select(.arrow)
                    let host=NSHostingView(rootView:CaptureEditor(document:document,
                        copy:{XCTFail("no user clipboard")},save:{XCTFail("no user files")},cancel:{})
                        .environment(\.colorScheme,scheme)
                        .environment(\.controlActiveState,.key)
                        .environment(\.displayScale,2).frame(width:620,height:400))
                    host.appearance=NSAppearance(named:scheme == .dark ? .darkAqua:.aqua)
                    host.frame=CGRect(x:0,y:0,width:620,height:400)
                    host.layoutSubtreeIfNeeded()
                    XCTAssertNil(host.window)
                    try snapshot(host,root:output,file:"gold-editor-\(scheme).png")
                }
            }
        }
    }

    /// Public screenshot and editor-state fixtures use only generated content.
    /// They run offscreen, never touch clipboard or capture a user's display.
    @MainActor func testPublicReleaseGalleryAndEditorStates() throws {
        let suite="winmac.release-gallery.\(UUID())"
        let defaults=try XCTUnwrap(UserDefaults(suiteName:suite))
        defer{defaults.removePersistentDomain(forName:suite)}
        let settings=AppSettings(defaults:defaults)
        settings.mousePointerEnabled=true
        settings.mousePointerTrackingSpeed=1.15
        settings.mousePointerDisableAccel=true
        settings.scrollPreferences = .init(speed:1.25,inverted:true,duration:0.20)
        settings.windowSnapEnabled=true
        settings.dragToSnapEnabled=true
        settings.snapShortcutsEnabled=true
        settings.swiftQuitEnabled=true
        settings.ctrlToCmdRemapEnabled=true
        let selection=PanelSelection()
        let catalog=PanelAppCatalog(lookup:{ id in
            let name=id.split(separator:".").last.map{String($0).capitalized} ?? "Sample"
            return .init(id:id,name:name,availability:.installed)
        },running:{[]})
        let status=PanelStatus(trusted:true,paused:false,mouse:.applied(1),scroll:.ready,
                               scrollControlsAvailable:true,screenCapturePermitted:true)
        let output=ProcessInfo.processInfo.environment["WINMAC_RELEASE_GALLERY"]
        for language in L10n.Language.allCases {
            try L10n.$languageOverride.withValue(language) {
                for scheme in [ColorScheme.light,.dark] {
                    for tab in PanelTab.allCases {
                        selection.tab=tab
                        let backdrop=LinearGradient(colors:[Color(white:scheme == .dark ? 0.20:0.88),
                                                             Color(white:scheme == .dark ? 0.29:0.92)],
                                                    startPoint:.topLeading,endPoint:.bottomTrailing)
                        let host=NSHostingView(rootView:SettingsPanel(settings:settings,selection:selection,status:status,
                            openPermissions:{},togglePause:{},quit:{},close:{},appCatalog:catalog,
                            accessibilityFixture:.init(highContrast:false,reduceTransparency:false),backdropMode:.nativePopover)
                            .environment(\.colorScheme,scheme).environment(\.controlActiveState,.key)
                            .background(backdrop))
                        host.appearance=NSAppearance(named:scheme == .dark ? .darkAqua:.aqua)
                        let size=host.fittingSize
                        XCTAssertEqual(size.width,388,accuracy:1)
                        XCTAssertLessThanOrEqual(size.height,700)
                        host.frame=CGRect(origin:.zero,size:size);host.layoutSubtreeIfNeeded()
                        XCTAssertNil(host.window)
                        if let output {
                            let name=tab == .autoQuit ? "autoquit" : tab.rawValue
                            try snapshot(host,root:output,file:"\(name)-\(language.rawValue)-\(scheme).png")
                        }
                    }
                    let document=CaptureDocument(image:try sampleChecklist(language))
                    @MainActor func render(_ state:Int) throws {
                        let host=NSHostingView(rootView:CaptureEditor(document:document,
                            copy:{XCTFail("no user clipboard")},save:{XCTFail("no user files")},cancel:{})
                            .environment(\.colorScheme,scheme).environment(\.controlActiveState,.key)
                            .environment(\.displayScale,2).frame(width:620,height:400))
                        host.appearance=NSAppearance(named:scheme == .dark ? .darkAqua:.aqua)
                        host.frame=CGRect(x:0,y:0,width:620,height:400);host.layoutSubtreeIfNeeded()
                        XCTAssertNil(host.window)
                        if let output {try snapshot(host,root:output,file:"editor-\(language.rawValue)-\(scheme)-\(state).png")}
                    }
                    try render(0)
                    document.select(.highlight)
                    document.preview=CaptureStroke(tool:.highlight,
                        points:[CGPoint(x:0.163,y:0.414),CGPoint(x:language == .tr ? 0.383:0.382,y:0.414)],color:.yellow)
                    document.commit();try render(1)
                    document.select(.arrow);document.color = .red
                    document.preview=CaptureStroke(tool:.arrow,
                        points:[CGPoint(x:0.73,y:0.73),CGPoint(x:0.44,y:0.58)],color:.red)
                    document.commit();try render(2)
                    document.select(.text);document.color = .red
                    document.beginText(at:CGPoint(x:0.735,y:0.72))
                    document.textDraft=language == .tr ? "Kontrol et" : "Review"
                    try render(3)
                    document.commitText();try render(4)
                    XCTAssertEqual(document.annotations.strokes.count,3)
                }
            }
        }
    }

    @MainActor private func sampleChecklist(_ language: L10n.Language) throws -> CGImage {
        let size = CGSize(width: 540, height: 300)
        let image = NSImage(size: size, flipped: true) { rect in
            NSColor(srgbRed: 0.94, green: 0.95, blue: 0.97, alpha: 1).setFill()
            rect.fill()
            let card = NSBezierPath(roundedRect: CGRect(x: 24,y: 22,width: 492,height: 256), xRadius: 12,yRadius: 12)
            NSColor.white.setFill(); card.fill()
            NSColor(srgbRed:0.86,green:0.89,blue:0.92,alpha:1).setStroke(); card.lineWidth = 1; card.stroke()
            func text(_ string: String, at point: CGPoint, size: CGFloat, weight: NSFont.Weight = .regular, color: NSColor = .black) {
                (string as NSString).draw(at: point, withAttributes: [.font: NSFont.systemFont(ofSize: size,weight: weight), .foregroundColor: color])
            }
            let tr = language == .tr
            let title = tr ? "Sürüm kontrol listesi" : "Release checklist"
            text(title, at: CGPoint(x: 50,y: 45), size: 22, weight: .semibold)
            text(tr ? "Örnek proje  ·  3 görev" : "Sample project  ·  3 tasks", at: CGPoint(x: 50,y: 78), size: 13,
                 color: NSColor(srgbRed:0.35,green:0.38,blue:0.44,alpha:1))
            let rows = tr ? ["Ayarları doğrula","İzinleri kontrol et","Son inceleme"] : ["Verify settings","Review permissions","Final review"]
            for (i, row) in rows.enumerated() {
                let y = CGFloat(112 + i * 52)
                let box = NSBezierPath(roundedRect:CGRect(x: 52,y: y+2,width: 18,height: 18),xRadius:4,yRadius:4)
                NSColor(srgbRed:0.75,green:0.79,blue:0.83,alpha:1).setStroke()
                box.lineWidth=1.2; box.stroke()
                if i == 0 {
                    let check=NSBezierPath()
                    check.move(to:CGPoint(x:56,y:y+10)); check.line(to:CGPoint(x:60,y:y+14)); check.line(to:CGPoint(x:67,y:y+6))
                    NSColor(srgbRed:0.10,green:0.55,blue:0.32,alpha:1).setStroke(); check.lineWidth=2; check.lineCapStyle = .round; check.stroke()
                }
                text(row, at: CGPoint(x: 88,y: y),size: 17,weight: .medium)
            }
            return true
        }
        var rect = CGRect(origin: .zero,size:size)
        return try XCTUnwrap(image.cgImage(forProposedRect: &rect, context: nil, hints: nil))
    }

    @MainActor private func snapshot(_ view: NSView, root: String, file: String) throws {
        let bounds = view.bounds
        let rep = try XCTUnwrap(NSBitmapImageRep(bitmapDataPlanes:nil,
            pixelsWide:Int(ceil(bounds.width*2)),pixelsHigh:Int(ceil(bounds.height*2)),
            bitsPerSample:8,samplesPerPixel:4,hasAlpha:true,isPlanar:false,colorSpaceName:.deviceRGB,bytesPerRow:0,bitsPerPixel:0))
        rep.size = bounds.size
        view.cacheDisplay(in: bounds, to: rep)
        let data = try XCTUnwrap(rep.representation(using:.png,properties:[:]))
        try data.write(to: URL(fileURLWithPath: root).appendingPathComponent(file))
    }
}
