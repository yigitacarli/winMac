import SwiftUI
import AppKit

enum PanelTab: String, CaseIterable, Identifiable {
    case mouse, snap, autoQuit, keyboard, screen, general
    var id: Self { self }

    var title: String {
        switch self {
        case .mouse: L10n.text("Fare")
        case .snap: L10n.text("Yaslama")
        case .autoQuit: L10n.text("Oto. Çıkış")
        case .keyboard: L10n.text("Klavye")
        case .screen: L10n.text("Ekran")
        case .general: L10n.text("Genel")
        }
    }

    var accessibilityTitle: String {
        switch self {
        case .autoQuit: L10n.text("Otomatik çıkış")
        case .screen: L10n.text("Ekran görüntüsü")
        default: title
        }
    }

    var glyph: WinMacGlyph {
        switch self {
        case .mouse: .mouse
        case .snap: .snap
        case .autoQuit: .autoQuit
        case .keyboard: .keyboard
        case .screen: .screen
        case .general: .general
        }
    }
}

@MainActor
final class PanelSelection: ObservableObject {
    @Published var tab: PanelTab = .mouse
    @Published private(set) var focusRevision: UInt64 = 0
    private(set) var focusFromKeyboard = false
    @Published private(set) var bodyHeightLimit: CGFloat = 560
    @Published private(set) var catalogRevision: UInt64 = 0

    func refreshAppCatalog() {
        PanelAppCatalog.invalidateInstalledMetadata()
        catalogRevision &+= 1
    }

    func updateViewport(visibleHeight: CGFloat?) {
        guard let visibleHeight, visibleHeight.isFinite, visibleHeight > 0 else {
            bodyHeightLimit = 560
            return
        }
        // Header remains fixed; reserve room for popover arrow/anchor and
        // keep long editing/error states scrollable on smaller screens.
        bodyHeightLimit = min(560, max(160, visibleHeight - 100))
    }

    func requestSelectedTabFocus(keyboard: Bool = false) {
        focusFromKeyboard = keyboard
        focusRevision &+= 1
    }

    func move(from tab: PanelTab, offset: Int) -> PanelTab {
        let tabs = PanelTab.allCases
        let index = tabs.firstIndex(of: tab)!
        let next = tabs[(index + offset + tabs.count) % tabs.count]
        self.tab = next
        return next
    }
}

/// Hosts the same stored configuration across all six tabs. Closing or
/// switching the panel does not change effective service state.
struct LiveSettingsPanel: View {
    @ObservedObject var selection: PanelSelection
    @ObservedObject private var settings = AppSettings.shared
    @ObservedObject private var permissions = PermissionsManager.shared
    @ObservedObject private var runtime = FeatureRuntime.shared
    @ObservedObject private var pointer = MousePointerEngine.shared
    @ObservedObject private var scroll = ScrollOutputStatus.shared
    @ObservedObject private var hotKeys = HotKeyManager.shared
    @ObservedObject private var autoQuit = SwiftQuitEngine.shared
    @ObservedObject private var keyboardLayout = KeyboardLayoutResolver.shared
    @ObservedObject private var capture = ScreenCaptureController.shared
    @ObservedObject private var captureHotKey = CaptureHotKeyManager.shared

    let close: () -> Void
    let closeForCapture: () -> Void

    var body: some View {
        SettingsPanel(
            settings: settings, selection: selection,
            status: PanelStatus(trusted: permissions.hasAccessibilityPermission,
                                paused: runtime.isPaused, mouse: pointer.status,
                                scroll: scroll.state,
                                hotKeyError: hotKeys.registrationError,
                                scrollControlsAvailable: scroll.controlsAvailable, scrollRouteLimited: scroll.routeLimited,
                                nativeTilingConflict: NativeTilingConflict.isEnabled, eventTapActive: scroll.mainInputTapActive, scrollTapActive: scroll.tapActive,
                                hotKeysActive: hotKeys.shortcutsActive, autoQuitActive: autoQuit.monitoringActive,
                                autoQuitMonitoringLimited: autoQuit.monitoringLimited, keyboardLayoutLimited: keyboardLayout.coverageLimited,
                                mouseRestoreRetryAvailable: pointer.canRetryDisabledRestore,
                                screenCapturePermitted: capture.permitted, screenCaptureBusy: capture.busy, captureEditorSuspended: capture.editorSuspended, screenCaptureError: capture.error,
                                captureHotKeyActive: captureHotKey.active, captureHotKeyError: captureHotKey.error),
            openPermissions: { permissions.openAccessibilitySettings() },
            togglePause: { runtime.setPaused(!runtime.isPaused) },
            quit: { NSApp.terminate(nil) },
            close: close, retryMouseRestore: { pointer.retryPendingRestoreIfNeeded() },
            requestScreenPermission: { capture.requestPermission() },
            beginScreenCapture: { capture.begin(closePanel: closeForCapture) },
            resumeScreenEditor: { capture.resumeEditor(closePanel: closeForCapture) }, cancelScreenEditor: { capture.cancel() },
            beginShortcutRecording: { captureHotKey.beginRecording() }, endShortcutRecording: { captureHotKey.cancelRecording() },
            assignCaptureShortcut: { captureHotKey.assign($0) },
            backdropMode: .nativePopover
        )
        .onAppear { settings.refreshLoginItemStatus(); permissions.checkPermissions() }
    }
}

struct SettingsPanel: View {
    @ObservedObject var settings: AppSettings
    @ObservedObject var selection: PanelSelection
    let status: PanelStatus
    let openPermissions: () -> Void
    let togglePause: () -> Void
    let quit: () -> Void
    let close: () -> Void
    var retryMouseRestore: () -> Void = {}
    var requestScreenPermission: () -> Void = {}
    var beginScreenCapture: () -> Void = {}
    var resumeScreenEditor: () -> Void = {}
    var cancelScreenEditor: () -> Void = {}
    var beginShortcutRecording: () -> Bool = { true }
    var endShortcutRecording: () -> Void = {}
    var assignCaptureShortcut: (CaptureShortcut?) -> String? = { _ in nil }
    var appCatalog: PanelAppCatalog = .system
    // Deterministic offscreen fixtures can exercise these system-derived
    // states without changing the Mac's accessibility preferences.
    var accessibilityFixture: PanelAccessibilityFixture? = nil
    var shortcutRecordingFixture = false
    var backdropMode: PanelBackdropMode = .opaqueFixture

    @State private var recordingShortcut: UUID?
    @State private var bareShortcutConfirmation: CaptureShortcut?
    @State private var shortcutInputError: String?
    @State var addingExclusion = false
    @State var exclusion = ""
    @State var manualExclusion = false
    @FocusState private var focusedTab: PanelTab?
    @State private var railFocus = PanelRailFocus()
    @State private var hoveredTab: PanelTab?
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.colorSchemeContrast) private var colorSchemeContrast

    var body: some View {
        VStack(spacing: 0) {
            tabRail
            rule.padding(.horizontal,10)
            ViewThatFits(in: .vertical) {
                bodyContent.fixedSize(horizontal: false, vertical: true)
                ScrollView { bodyContent }
                    .frame(height: selection.bodyHeightLimit)
            }
            .frame(maxHeight: selection.bodyHeightLimit)
            .clipped()
        }
        .frame(width: PanelRailMetrics.width)
        .background(panelRootBackground)
        .tint(Color(nsColor:WinMacAccentPalette.color(dark:dark)))
        .fixedSize(horizontal: false, vertical: true)
        .onAppear { focusTabQuietly(selection.tab) }
        .onChange(of: selection.focusRevision) { _, _ in
            finishShortcutRecording()
            bareShortcutConfirmation = nil
            if selection.focusFromKeyboard {
                railFocus.keyboardInteraction()
                focusedTab = selection.tab
            } else {
                focusTabQuietly(selection.tab)
            }
        }
        .onChange(of: focusedTab) { _, next in railFocus.focusChanged(to: next) }
        .onChange(of: selection.tab) { _, tab in
            if tab != .screen { finishShortcutRecording(); bareShortcutConfirmation = nil }
            if tab == .autoQuit { selection.refreshAppCatalog() }
        }
        .onDisappear { finishShortcutRecording(); bareShortcutConfirmation = nil }
        .onExitCommand { if recordingShortcut != nil { finishShortcutRecording() } else { close() } }
    }

    private var highContrast: Bool {
        accessibilityFixture?.highContrast ?? (colorSchemeContrast == .increased)
    }

    private var shouldReduceMotion: Bool {
        accessibilityFixture?.reduceMotion ?? reduceMotion
    }

    private var shouldReduceTransparency: Bool {
        accessibilityFixture?.reduceTransparency ?? reduceTransparency
    }

    private var panelRootBackground: Color {
        if backdropMode.showsNativeMaterial(highContrast:highContrast,reduceTransparency:shouldReduceTransparency) {
            // The native NSPopover supplies the single material, corner,
            // border and shadow. No secondary blur layer or color mask.
            return .clear
        }
        if highContrast || shouldReduceTransparency { return Color(nsColor:.windowBackgroundColor) }
        return panelBase
    }

    private var tabRail: some View {
        ZStack(alignment: .leading) {
            // One independent, non-interactive selection surface. The actual
            // buttons, their selected semantics and body update immediately.
            PanelSelectionSurface(tab: selection.tab, reduceMotion: shouldReduceMotion)
                .frame(width: PanelRailMetrics.laneWidth * CGFloat(PanelTab.allCases.count),
                       height: PanelRailMetrics.height)
                .allowsHitTesting(false)
                .accessibilityHidden(true)
            HStack(spacing: 0) {
                ForEach(PanelTab.allCases) { tab in
                    Button {
                        selectTab(tab, keyboard: !PanelInputOrigin.isPointer(NSApp.currentEvent?.type))
                    } label: {
                        VStack(spacing:4) {
                            WinMacGlyphView(tab.glyph,size:26).frame(width:34,height:28)
                            Text(tab.title)
                                .font(.system(size:10.8,weight:selection.tab == tab ? .semibold : .medium))
                                .foregroundStyle(selection.tab == tab ? tabAccent : secondaryText)
                                .fixedSize()
                        }
                        .frame(width: PanelRailMetrics.laneWidth, height: PanelRailMetrics.height)
                        .foregroundStyle(selection.tab == tab ? tabAccent : Color.primary)
                        .offset(y:-2)
                        .contentShape(Rectangle())
                        .background {
                            if hoveredTab == tab && selection.tab != tab {
                                RoundedRectangle(cornerRadius:8).fill(Color.primary.opacity(0.045))
                                    .frame(width:PanelRailMetrics.focusWidth,height:PanelRailMetrics.focusHeight)
                            }
                        }
                        .overlay {
                            if railFocus.keyboardCue && focusedTab == tab {
                                RoundedRectangle(cornerRadius: 10)
                                    .strokeBorder(Color(nsColor: PanelRailPalette.selectedIcon(dark: colorScheme == .dark,
                                        highContrast: highContrast)), lineWidth: 1.5)
                                    .frame(width: PanelRailMetrics.focusWidth, height: PanelRailMetrics.focusHeight)
                                    .allowsHitTesting(false)
                            }
                        }
                    }
                    .buttonStyle(.plain)
                    .onHover { hovering in
                        if hovering { hoveredTab=tab } else if hoveredTab==tab { hoveredTab=nil }
                    }
                    .focusable()
                    .focused($focusedTab, equals: tab)
                    .focusEffectDisabled()
                    .onKeyPress(.leftArrow) { moveTab(from: tab, offset: -1) }
                    .onKeyPress(.rightArrow) { moveTab(from: tab, offset: 1) }
                    .onKeyPress(.return) { selectTab(tab, keyboard: true); return .handled }
                    .onKeyPress(.space) { selectTab(tab, keyboard: true); return .handled }
                    .accessibilityLabel(tab.accessibilityTitle)
                    .accessibilityAddTraits(selection.tab == tab ? .isSelected : [])
                }
            }
        }
        .frame(width: PanelRailMetrics.laneWidth * CGFloat(PanelTab.allCases.count), height: PanelRailMetrics.height)
        .frame(maxWidth: .infinity)
        .background(.clear)
    }

    private func moveTab(from tab: PanelTab, offset: Int) -> KeyPress.Result {
        railFocus.keyboardInteraction()
        focusedTab = selection.move(from: tab, offset: offset)
        return .handled
    }

    private func focusTabQuietly(_ tab: PanelTab) {
        // Keep a quiet marker even if Button focus changed before its action:
        // SwiftUI can deliver onChange after the action in the same update.
        railFocus.quietFocus(tab)
        focusedTab = tab
    }

    private var bodyContent: some View {
        VStack(alignment: .leading, spacing: 10) {
            switch selection.tab {
            case .mouse: mousePane
            case .snap: snapPane
            case .autoQuit: quitPane
            case .keyboard: keyboardPane
            case .screen: screenPane
            case .general: generalPane
            }
        }
        .font(.system(size: 13))
        .padding(.horizontal, 14)
        .padding(.vertical, 12)
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func selectTab(_ tab: PanelTab, keyboard: Bool = false) {
        selection.tab = tab
        if keyboard {
            railFocus.keyboardInteraction()
            focusedTab = tab
        } else {
            focusTabQuietly(tab)
        }
    }

    // A Native Control v2: neutral inset surfaces, actual native switches
    // and semantic text. High contrast uses system backgrounds/separators.
    private var dark: Bool { colorScheme == .dark }
    private var tabAccent: Color {
        Color(nsColor:PanelRailPalette.selectedIcon(dark:dark,highContrast:highContrast))
    }
    private var secondaryText: Color {
        highContrast ? Color.primary : Color(nsColor:NSColor(srgbRed:dark ? 0.694:0.384,
            green:dark ? 0.722:0.416,blue:dark ? 0.765:0.451,alpha:1))
    }
    private var solidSurfaces: Bool { highContrast || shouldReduceTransparency }
    private var panelBase: Color { Color(nsColor:.windowBackgroundColor) }
    private var groupSurface: Color {
        // Neutral translucent inset, not a second material. The native
        // popover remains the sole backdrop and the system appearance
        // supplies its tone. Reduce Transparency/contrast use opaque
        // semantic control surfaces.
        solidSurfaces ? Color(nsColor:.controlBackgroundColor) :
            Color.white.opacity(dark ? 0.10 : 0.55)
    }
    private var keycapSurface: Color {
        solidSurfaces ? Color(nsColor:.windowBackgroundColor) :
            Color.primary.opacity(dark ? 0.08 : 0.055)
    }
    private var groupBorder: Color {
        solidSurfaces ? Color(nsColor:.separatorColor) :
            Color.primary.opacity(dark ? 0.16 : 0.10)
    }
    private var rule: some View { Rectangle().fill(groupBorder.opacity(highContrast ? 1 : 0.72)).frame(height:1) }
    private func group<Content:View>(@ViewBuilder _ content:() -> Content) -> some View {
        VStack(alignment:.leading,spacing:0,content:content)
            .padding(.horizontal,11).padding(.vertical,1.5)
            .frame(maxWidth:.infinity,alignment:.leading)
            .background(groupSurface,in:RoundedRectangle(cornerRadius:10))
            .overlay(RoundedRectangle(cornerRadius:10).strokeBorder(groupBorder,lineWidth:highContrast ? 1 : 0.5).allowsHitTesting(false))
    }
    private func sectionLabel(_ label:String) -> some View {
        Text(label).font(.system(size:11.5,weight:.semibold)).foregroundStyle(secondaryText)
            .padding(.leading,4).frame(maxWidth:.infinity,alignment:.leading)
    }
    private func masterToggle(_ label:String,subtitle:String?=nil,value:Binding<Bool>) -> some View {
        group {
            HStack(spacing:8) {
                VStack(alignment:.leading,spacing:3) {
                    Text(label).font(.system(size:15,weight:.semibold))
                    if let subtitle { Text(subtitle).font(.system(size:11.5)).foregroundStyle(secondaryText) }
                }.accessibilityHidden(true)
                Spacer(minLength:6)
                Toggle(label,isOn:value).labelsHidden().toggleStyle(.switch).controlSize(.small)
            }.frame(minHeight:subtitle == nil ? 35 : 45)
        }
    }
    private func keycap(_ text:String) -> some View {
        Text(text).font(.system(size:11.5,weight:.medium,design:.monospaced))
            .padding(.horizontal,7).padding(.vertical,3)
            .background(keycapSurface,in:RoundedRectangle(cornerRadius:5))
            .overlay(RoundedRectangle(cornerRadius:5).strokeBorder(groupBorder,lineWidth:0.5))
    }

    private func toggle(_ label: String, value: Binding<Bool>, headline: Bool = false) -> some View {
        HStack {
            Text(label).fontWeight(headline ? .semibold : .regular)
                .accessibilityHidden(true)
            Spacer(minLength: 8)
            Toggle(label, isOn: value)
                .labelsHidden()
                .toggleStyle(.switch)
                .controlSize(.small)
        }
        .frame(minHeight: 28)
    }

    private func slider(_ label: String, value: Binding<Double>, range: ClosedRange<Double>,
                        step: Double, format: PanelValueFormat, scale: String,
                        sliderScale: FilledSliderScale = .linear) -> some View {
        PanelSliderRow(label: label, value: value, range: range, step: step, format: format, scale: scale,
                       sliderScale: sliderScale)
    }

    private func note(_ message: String, actionable: Bool = false) -> some View {
        Text(message)
            .font(.system(size: 12))
            .foregroundStyle(actionable ? Color.primary : secondaryText)
            .fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func warning(_ message: String) -> some View {
        HStack(alignment: .top, spacing: 6) {
            WinMacGlyphView(.warning,size:16)
                .foregroundStyle(.primary)
                .accessibilityHidden(true)
            Text(message).font(.system(size: 12)).foregroundStyle(.primary)
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(L10n.format("Uyarı: %@", String(describing: message)))
    }

    @ViewBuilder
    private func availabilityNotice(_ availability: PanelAvailability, inactive: String = L10n.text("Giriş dinleyicisi etkin değil."), offerRecovery: Bool = true) -> some View {
        switch availability {
        case .available: EmptyView()
        case .permissionRequired:
            HStack {
                note(L10n.text("Erişilebilirlik izni gerekli."), actionable: true)
                Button(L10n.text("Sistem Ayarlarını Aç"), action: openPermissions).controlSize(.small)
            }
        case .paused:
            note(L10n.text("Duraklatıldı. Genel’den sürdürebilirsin."), actionable: true)
        case .inactive:
            HStack {
                note(inactive, actionable: true)
                if offerRecovery {
                    Button(L10n.text("Genel’i Aç")) { selectTab(.general) }.controlSize(.small)
                        .help(L10n.text("Genel’de duraklatıp sürdürerek yeniden dene."))
                }
            }
        }
    }

    private var mousePane: some View {
        VStack(alignment: .leading, spacing: 8) {
            masterToggle(L10n.text("Fare denetimi"),subtitle:L10n.text("Harici fare ayarları"),value:$settings.mousePointerEnabled)
            restoreFailure
            if settings.mousePointerEnabled {
                availabilityNotice(status.baseAvailability)
                if status.baseAvailable && !status.mouse.cursorControlsAvailable,
                   let issue = status.mouse.panelIssue {
                    switch status.mouse {
                    case .disabled, .monitorUnavailable, .unavailable, .error:
                        availabilityNotice(.inactive, inactive: issue)
                    default: note(issue)
                    }
                }
                sectionLabel(L10n.text("İmleç"))
                group {
                    if settings.mousePointerDisableAccel {
                        slider(L10n.text("İmleç hızı"), value: $settings.mousePointerTrackingSpeed, range: 0...40,
                               step: 0.05, format: .number,
                               scale: L10n.text("0–40; 0–3 hassas alan. Sürükle veya oklarla 0,05 ayarla."),
                               sliderScale: .fineTracking)
                            .disabled(!status.cursorControlsAvailable || status.mouse.trackingSpeedUnavailable)
                    } else {
                        slider(L10n.text("İmleç hızı"), value: $settings.mousePointerNormalizedSpeed, range: 0...1,
                               step: 0.01, format: .number, scale: L10n.text("0 yavaş, 1 hızlı"))
                            .disabled(!status.cursorControlsAvailable)
                    }
                    rule
                    toggle(L10n.text("İvme"), value: Binding(get: { !settings.mousePointerDisableAccel },
                                                set: { settings.mousePointerDisableAccel = !$0 }))
                        .disabled(!status.cursorModeEditable)
                    if !settings.mousePointerDisableAccel {
                        rule
                        slider(L10n.text("İvme gücü"), value: $settings.mousePointerAcceleration, range: 0...40,
                               step: 0.05, format: .number, scale: L10n.text("0 düşük, 40 yüksek"))
                            .disabled(!status.cursorControlsAvailable)
                    }
                }
                if status.baseAvailable && status.mouse.cursorControlsAvailable,
                   let issue = status.mouse.panelIssue { note(issue) }
                sectionLabel(L10n.text("Kaydırma"))
                group {
                    slider(L10n.text("Kaydırma hızı"), value: $settings.scrollPreferences.speed,
                           range: 0.25...3, step: 0.05, format: .multiplier,
                           scale: L10n.text("0,25 kat yavaş, 3 kat hızlı"))
                        .disabled(!status.scrollSpeedAvailable)
                    rule
                    slider(L10n.text("Yumuşaklık"), value: $settings.scrollPreferences.duration,
                           range: 0...1, step: 0.05, format: .softness,
                           scale: L10n.text("0 anında, 1 yumuşak"))
                        .disabled(!status.scrollSettingsAvailable)
                    rule
                    toggle(L10n.text("Ters kaydırma"), value: $settings.scrollPreferences.inverted)
                        .disabled(!status.scrollDirectionAvailable)
                }
                if status.baseAvailable {
                    if !status.scrollTapActive {
                        if status.mouse.cursorControlsAvailable || status.mouse == .noDevice || status.mouse == .ambiguous || status.mouse == .unsupported {
                            availabilityNotice(.inactive, inactive: L10n.text("Kaydırma dinleyicisi etkin değil."))
                        } else {
                            note(L10n.text("Kaydırma dinleyicisi etkin değil."), actionable: true)
                        }
                    } else if status.scroll == .outputFailure {
                        warning(L10n.text("Yumuşak kaydırma çalışmadı; uygun girişte hız ve yön uygulanır, yeniden denenecek."))
                    } else if status.scrollRouteLimited && settings.scrollPreferences.duration > 0 {
                        warning(L10n.text("Yumuşak kaydırma için hedef doğrulaması gecikti; hız ve yön yerel uygulanıyor."))
                    } else if !status.scrollSettingsAvailable && status.mouse != .noDevice && status.mouse != .ambiguous {
                        note(L10n.text("Doğrulanmış kaydırma kaynağı yok."))
                    }
                }
            } else {
                note(L10n.text("Harici fare denetimini kullanmak için aç."))
            }
        }
    }

    @ViewBuilder private var restoreFailure: some View {
        if status.mouse.hasRestoreFailure {
            warning(L10n.text("Fare ayarlarının geri yüklendiği doğrulanamadı."))
            if status.mouseRestoreRetryAvailable {
                Button(L10n.text("Geri yüklemeyi dene"), action: retryMouseRestore)
                    .controlSize(.small)
            } else if settings.mousePointerEnabled && !status.paused {
                note(L10n.text("Fare denetimini kapatıp yeniden dene."), actionable: true)
            }
        }
    }

    @ViewBuilder private var hotKeyFailure: some View {
        if let error = status.hotKeyError {
            warning(error)
            if selection.tab != .general {
                Button(L10n.text("Genel’i Aç")) { selectTab(.general) }
                    .controlSize(.small)
                    .help(L10n.text("Genel’de duraklatıp sürdürerek yeniden dene."))
            }
        }
    }

    private var snapPane: some View {
        VStack(alignment:.leading,spacing:10) {
            masterToggle(L10n.text("Pencere yaslama"),value:$settings.windowSnapEnabled)
            if let error=status.hotKeyError { warning(error) }
            if settings.windowSnapEnabled {
                availabilityNotice(status.baseAvailability)
                let dragUnavailable=status.baseAvailable && settings.dragToSnapEnabled && !status.eventTapActive
                let shortcutsUnavailable=status.baseAvailable && settings.snapShortcutsEnabled && !status.hotKeysActive && status.hotKeyError == nil
                if dragUnavailable && shortcutsUnavailable {
                    note(L10n.text("Yaslama hizmetleri çalışmıyor."),actionable:true)
                } else if dragUnavailable {
                    note(L10n.text("Kenara sürükleme çalışmıyor."),actionable:true)
                } else if shortcutsUnavailable {
                    note(L10n.text("Yaslama kısayolları çalışmıyor."),actionable:true)
                }
                if dragUnavailable || shortcutsUnavailable || status.hotKeyError != nil {
                    Button(L10n.text("Genel’i Aç")) { selectTab(.general) }.controlSize(.small)
                        .help(L10n.text("Genel’de duraklatıp sürdürerek yeniden dene."))
                }
                sectionLabel(L10n.text("Davranış"))
                group {
                    toggle(L10n.text("Kenara sürükle"),value:$settings.dragToSnapEnabled)
                        .disabled(!status.snapSettingsEditable)
                    rule
                    toggle(L10n.text("Klavye ile yasla"),value:$settings.snapShortcutsEnabled)
                        .disabled(!status.snapSettingsEditable)
                }
                if settings.dragToSnapEnabled && status.nativeTilingConflict && status.inputAvailability == .available {
                    warning(L10n.text("macOS yaslaması da açık. Çakışırsa Kenara sürükle’yi kapat."))
                }
                if settings.snapShortcutsEnabled {
                    sectionLabel(L10n.text("Kısayollar"))
                    group {
                        shortcut("Ctrl+Option+←",L10n.text("Sola yasla"),keyWidth:132,spokenKeys:L10n.text("Control artı Option artı sol ok"))
                        rule
                        shortcut("Ctrl+Option+→",L10n.text("Sağa yasla"),keyWidth:132,spokenKeys:L10n.text("Control artı Option artı sağ ok"))
                        rule
                        shortcut("Ctrl+Option+↑",L10n.text("Büyüt"),keyWidth:132,spokenKeys:L10n.text("Control artı Option artı yukarı ok"))
                        rule
                        shortcut("Ctrl+Option+↓",L10n.text("window.restore"),keyWidth:132,spokenKeys:L10n.text("Control artı Option artı aşağı ok"))
                    }
                    .foregroundStyle(status.baseAvailable && status.hotKeysActive ? Color.primary : Color.secondary)
                }
            } else {
                note(L10n.text("Pencereleri kenarlara veya klavyeyle yasla."))
                if status.hotKeyError != nil {
                    Button(L10n.text("Genel’i Aç")) { selectTab(.general) }.controlSize(.small)
                }
            }
        }
    }

    private var quitExclusionsEditable: Bool { status.exclusionSettingsEditable && !settings.swiftQuitProtection.malformed }

    private var quitPane: some View {
        VStack(alignment: .leading, spacing: 8) {
            masterToggle(L10n.text("Otomatik çıkış"),value:$settings.swiftQuitEnabled)
            if settings.swiftQuitEnabled {
                availabilityNotice(status.autoQuitAvailability, inactive: L10n.text("Otomatik çıkış çalışmıyor."))
                if status.baseAvailable && status.autoQuitActive && status.autoQuitMonitoringLimited {
                    note(L10n.text("Doğrulanamayan pencereler otomatik çıkışı engeller."))
                }
                note(L10n.text("Son pencere kapandığında uygulamadan çıkılır."))
                    .help(L10n.text("Küçültme veya gizleme çıkış sayılmaz."))
                    .accessibilityHint(L10n.text("Küçültme veya gizleme çıkış sayılmaz."))
                VStack(alignment:.leading,spacing:6) {
                    HStack {
                        sectionLabel(L10n.text("Hariç tutulanlar"))
                        Spacer()
                        Button {
                            addingExclusion.toggle()
                            manualExclusion = false
                            exclusion = ""
                        } label: {
                            WinMacGlyphView(.plus,size:18)
                                .foregroundStyle(quitExclusionsEditable ? Color.primary : Color.secondary)
                                .frame(width: 26, height: 26).contentShape(Rectangle())
                        }
                        .buttonStyle(.borderless)
                        .accessibilityLabel(L10n.text("Hariç tutulan uygulama ekle"))
                        .disabled(!quitExclusionsEditable)
                    }
                    .frame(minHeight: 28)
                    .padding(.trailing, 6)
                    if addingExclusion {
                        Menu(L10n.text("Açık uygulamalardan seç")) {
                            let apps = runningApps
                            if apps.isEmpty { Text(L10n.text("Eklenebilecek açık uygulama yok")) }
                            ForEach(apps) { app in
                                Button {
                                    addExclusion(app)
                                } label: {
                                    if let icon = app.icon { Image(nsImage: icon).resizable().frame(width: 16, height: 16) }
                                    Text(PanelExclusionPolicy.menuLabel(app, among: apps))
                                }
                                .accessibilityLabel(app.accessibilityName)
                                .help(app.id)
                            }
                        }
                        .menuStyle(.borderlessButton)
                        .disabled(!quitExclusionsEditable)
                        Button(manualExclusion ? L10n.text("Kimlik girişini kapat") : L10n.text("Kimlikle ekle")) {
                            manualExclusion.toggle()
                        }
                        .buttonStyle(.borderless)
                        .controlSize(.small)
                        .disabled(!quitExclusionsEditable)
                        if manualExclusion {
                            let candidate = manualApp
                            HStack {
                                TextField(L10n.text("Uygulama kimliği (bundle ID)"), text: $exclusion)
                                    .onSubmit(addManualExclusion)
                                Button(L10n.text("Ekle"), action: addManualExclusion)
                                    .disabled(!PanelExclusionPolicy.canAdd(candidate, to: effectiveQuitExclusionIDs, protection:settings.swiftQuitProtection))
                            }
                            .disabled(!quitExclusionsEditable)
                            if let reason = PanelExclusionPolicy.rejection(candidate, to: effectiveQuitExclusionIDs, protection:settings.swiftQuitProtection)?.message {
                                note(reason)
                            }
                        }
                    }
                    // Full policy IDs are retained for duplicate checks and runtime
                    // safety; only verified local apps are visible.
                    let rows = appCatalog.rows(effectiveQuitExclusionIDs)
                    if !rows.isEmpty {
                        group {
                            ScrollView {
                                LazyVStack(spacing:0) {
                                    ForEach(Array(rows.enumerated()),id:\.element.id) { index,app in
                                        if index > 0 { rule }
                                        exclusionRow(app,distinguishID:PanelExclusionPolicy.hasDuplicateName(app,among:rows))
                                    }
                                }.padding(.trailing,rows.count > 5 ? 4:0)
                            }.frame(height:CGFloat(min(rows.count,5)*30 + max(0,min(rows.count,5)-1)))
                        }
                    } else {
                        note(L10n.text("Hariç tutulan kurulu veya açık uygulama yok."))
                    }
                }
                if settings.swiftQuitProtection.malformed {
                    warning(L10n.text("İstisna ayarları doğrulanamadı; otomatik çıkış güvenlik için durduruldu."))
                }
                if let issue = settings.quitProtectionMessage { warning(issue) }
                note(L10n.text("Sistem uygulamaları ve winMac korunur. Eklenen istisna hemen; kaldırılan istisna uygulama yeniden açıldığında geçerli olur."))
            } else {
                note(L10n.text("Son pencere kapandığında uygulamadan çıkılır."))
                    .help(L10n.text("Küçültme veya gizleme çıkış sayılmaz."))
                    .accessibilityHint(L10n.text("Küçültme veya gizleme çıkış sayılmaz."))
            }
        }
    }

    private func exclusionRow(_ app: PanelAppInfo, distinguishID: Bool) -> some View {
        HStack(spacing: 7) {
            Group {
                if let icon = app.icon {
                    Image(nsImage:icon).resizable().scaledToFit()
                } else {
                    WinMacGlyphView(.app,size:18).foregroundStyle(secondaryText)
                }
            }.frame(width:18,height:18).accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 1) {
                Text(app.displayName).lineLimit(1).truncationMode(.middle)
                if distinguishID {
                    Text(app.id).font(.system(size: 10)).foregroundStyle(secondaryText)
                        .lineLimit(1).truncationMode(.middle)
                }
            }
            .help(app.id)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(app.accessibilityName)
            Spacer(minLength: 5)
            if app.permanentlyProtected {
                HStack(spacing:4) { WinMacGlyphView(.lock,size:13); Text(L10n.text("Her zaman korunur")) }
                    .font(.system(size: 11))
                    .foregroundStyle(secondaryText)
                    .fixedSize()
                    .accessibilityLabel(L10n.text("Her zaman korunur"))
            } else {
                Button {
                    // Re-resolve runtime name/path at action time. System
                    // protection cannot be overridden, and explicit consent
                    // only authorizes a future launch of this exact bundle.
                    let current = appCatalog.lookup(app.id)
                    guard quitExclusionsEditable, current.isAvailable, !current.permanentlyProtected else { return }
                    _ = settings.removeQuitProtection(bundleID:current.id,name:current.protectionMatchName)
                } label: {
                    WinMacGlyphView(.minus,size:18)
                        .foregroundStyle(quitExclusionsEditable ? Color.primary : Color.secondary)
                        .frame(width: 26, height: 26).contentShape(Rectangle())
                }
                .buttonStyle(.borderless)
                .accessibilityLabel(L10n.format("%@ hariç tutmayı kaldır", String(describing: app.accessibilityName)))
                .disabled(!quitExclusionsEditable)
            }
        }
        .font(.system(size: 12))
        .frame(height: 30)
        .help(app.id)
    }

    private var effectiveQuitExclusionIDs: [String] {
        PanelExclusionPolicy.effectiveIDs(saved:settings.swiftQuitExcludedApps,protection:settings.swiftQuitProtection,
            running:settings.swiftQuitProtection.legacyCompatibility ? appCatalog.running() : [],
            // Exact manual LaunchServices lookup is an opportunity to
            // expose a dormant legacy default. No application scan.
            verifiedCandidates:manualExclusion && settings.swiftQuitProtection.legacyCompatibility ? [manualApp] : [])
    }

    private var runningApps: [PanelAppInfo] {
        var seen = Set<String>()
        let excluded = effectiveQuitExclusionIDs
        return appCatalog.running().filter {
            seen.insert($0.id.lowercased()).inserted &&
            PanelExclusionPolicy.canAdd($0, to: excluded, protection:settings.swiftQuitProtection)
        }.sorted { $0.displayName.localizedStandardCompare($1.displayName) == .orderedAscending }
    }

    private var manualApp: PanelAppInfo {
        let id = exclusion.trimmingCharacters(in: .whitespacesAndNewlines)
        return AutoQuitProtectionPolicy.validID(id) ? appCatalog.lookup(id) : PanelAppInfo(id:id,name:nil)
    }

    private func addManualExclusion() { addExclusion(manualApp) }

    private func addExclusion(_ app: PanelAppInfo) {
        guard quitExclusionsEditable,
              PanelExclusionPolicy.canAdd(appCatalog.lookup(app.id), to: effectiveQuitExclusionIDs, protection:settings.swiftQuitProtection),
              settings.addQuitProtection(bundleID:app.id) else { return }
        addingExclusion = false
        manualExclusion = false
        exclusion = ""
    }

    private func shortcut(_ keys: String, _ name: String, keyWidth: CGFloat = 77,
                          spokenKeys: String? = nil) -> some View {
        HStack(spacing: 8) {
            Text(name)
                .frame(maxWidth: .infinity, alignment: .leading)
            keycap(keys).frame(minWidth:keyWidth,alignment:.trailing)
        }
        .frame(minHeight:27.5)
        .accessibilityElement(children:.ignore)
        .accessibilityLabel("\(spokenKeys ?? keys), \(name)")
    }

    private var keyboardPane: some View {
        VStack(alignment: .leading, spacing: 8) {
            masterToggle(L10n.text("Windows kısayolları"),value:$settings.ctrlToCmdRemapEnabled)
            if settings.ctrlToCmdRemapEnabled {
                availabilityNotice(status.inputAvailability)
                sectionLabel(L10n.text("Kısayollar"))
                group {
                    ForEach(Array(KeyboardRemapPolicy.mappings.enumerated()),id:\.element.keyCode) { index,mapping in
                        if index > 0 { rule }
                        shortcut("Ctrl+\(mapping.letter)",mapping.label,keyWidth:62,
                                 spokenKeys:L10n.format("Control artı %@", String(describing: mapping.letter)))
                    }
                }
                .foregroundStyle(status.inputAvailability == .available ? Color.primary : Color.secondary)
                note(L10n.text("Terminalde seçili metin varsa Ctrl+C, ayrıca Ctrl+V eşlenir. IDE terminalinde güvenli bağlam korunur."))
                if status.inputAvailability == .available && status.keyboardLayoutLimited {
                    note(L10n.text("Bu giriş kaynağında doğrulanamayan kısayollar eşlenmez."))
                }
            } else {
                note(L10n.text("Ctrl ile temel Windows kısayollarını kullan."))
            }
        }
    }

    private func permissionStatus(_ title:String) -> some View {
        HStack(spacing:6) {
            WinMacGlyphView(.check,size:15)
                .foregroundStyle(Color(nsColor:dark ? NSColor(srgbRed:0.42,green:0.76,blue:0.57,alpha:1) : NSColor(srgbRed:0.15,green:0.47,blue:0.32,alpha:1)))
                .accessibilityHidden(true)
            Text(title).font(.system(size:12)).foregroundStyle(secondaryText)
        }
    }
    private var screenPane: some View {
        VStack(alignment:.leading,spacing:9) {
            group {
                HStack(spacing:8) {
                    VStack(alignment:.leading,spacing:3) {
                        Text(L10n.text("Ekran görüntüsü")).font(.system(size:15,weight:.semibold))
                        Text(status.captureEditorSuspended ? L10n.text("Düzenleme bekliyor") : L10n.text("Alan seç ve işaretle"))
                            .font(.system(size:11.5)).foregroundStyle(secondaryText)
                    }
                    Spacer(minLength:4)
                    if status.captureEditorSuspended {
                        Button(L10n.text("İptal"),action:cancelScreenEditor).controlSize(.small)
                            .accessibilityLabel(L10n.text("Ekran görüntüsü düzenlemesini iptal et"))
                        Button(action:resumeScreenEditor) {
                            Text(L10n.text("Dön")).foregroundStyle(Color(nsColor:WinMacAccentPalette.prominentInk(dark:dark)))
                        }.buttonStyle(.borderedProminent)
                            .tint(Color(nsColor:WinMacAccentPalette.prominentColor(dark:dark)))
                            .accessibilityLabel(L10n.text("Düzenlemeye dön")).controlSize(.regular)
                    } else if status.screenCaptureAvailable && recordingShortcut == nil {
                        Button(action:beginScreenCapture) {
                            Text(L10n.text("Alan seç")).foregroundStyle(Color(nsColor:WinMacAccentPalette.prominentInk(dark:dark)))
                        }.buttonStyle(.borderedProminent)
                            .tint(Color(nsColor:WinMacAccentPalette.prominentColor(dark:dark)))
                            .controlSize(.regular)
                    } else {
                        Button(L10n.text("Alan seç"),action:beginScreenCapture).buttonStyle(.bordered)
                            .controlSize(.regular).disabled(true)
                    }
                }.frame(minHeight:45)
            }
            if status.captureEditorSuspended { note(L10n.text("Seçili alan ve işaretlemeler bekliyor; henüz dışa aktarılmadı."),actionable:true) }
            sectionLabel(L10n.text("Tercihler"))
            group {
                HStack(spacing:5) {
                    Text(L10n.text("Alan seçme kısayolu")).lineLimit(1).minimumScaleFactor(0.9)
                    Spacer(minLength:4)
                    if let shortcut=settings.screenCaptureShortcut {
                        keycap(shortcut.title).lineLimit(1).truncationMode(.middle).help(shortcut.spokenTitle)
                            .accessibilityLabel(shortcut.spokenTitle)
                        Button { setShortcut(nil) } label: {
                            WinMacGlyphView(.clear,size:16).foregroundStyle(.secondary).frame(width:20,height:24).contentShape(Rectangle())
                        }.buttonStyle(.plain).accessibilityLabel(L10n.text("Kısayolu kaldır"))
                    } else { Text(L10n.text("Atanmamış")).font(.system(size:12)).foregroundStyle(secondaryText) }
                    Button(recordingShortcut == nil && !shortcutRecordingFixture ? (settings.screenCaptureShortcut == nil ? L10n.text("Ata…") : L10n.text("Değiştir…")) : L10n.text("İptal")) {
                        if recordingShortcut != nil { finishShortcutRecording() }
                        else if beginShortcutRecording() { shortcutInputError=nil; bareShortcutConfirmation=nil; recordingShortcut=UUID() }
                    }.controlSize(.small)
                }.frame(minHeight:34)
                if let ticket=recordingShortcut ?? (shortcutRecordingFixture ? UUID() : nil) {
                    rule
                    VStack(alignment:.leading,spacing:5) {
                        CaptureShortcutRecorder(accept:{ chord in
                            guard recordingShortcut == ticket else { return }
                            if chord.needsBareConfirmation {
                                finishShortcutRecording(); bareShortcutConfirmation=chord
                            } else { setShortcut(chord) }
                        },cancel:{
                            guard recordingShortcut == ticket else { return }
                            finishShortcutRecording()
                        },invalid:{ message in
                            if recordingShortcut == ticket { shortcutInputError=message }
                        },clear:{
                            if recordingShortcut == ticket { setShortcut(nil) }
                        },focusUnavailable:{
                            if recordingShortcut == ticket { shortcutInputError=L10n.text("Kısayol alanına tıklayıp yeniden dene.") }
                        }).frame(height:29)
                        note(L10n.text("Tuşa bas. Esc / Tab: iptal, Delete: kaldır."),actionable:true)
                        note(L10n.text("Atanan birleşim diğer uygulamalarda aynı kısayolun yerine geçebilir."))
                    }.padding(.vertical,8)
                } else if let chord=bareShortcutConfirmation {
                    rule
                    VStack(alignment:.leading,spacing:6) {
                        note(L10n.format("%@ tek başına normal tuş işlevinin yerini alabilir.", String(describing: chord.title)),actionable:true)
                        HStack { Button(L10n.text("İptal")){bareShortcutConfirmation=nil};Spacer();Button(L10n.text("Yine de ata")){setShortcut(chord)} }
                            .controlSize(.small)
                    }.padding(.vertical,8)
                }
                rule
                HStack(spacing:8) {
                    Text(L10n.text("Ekran kaydı izni"))
                    Spacer(minLength:4)
                    if status.screenCapturePermitted { permissionStatus(L10n.text("İzin verildi")) }
                    else if !status.paused {
                        Button(action:requestScreenPermission) {
                            Text(L10n.text("İzin ver")).foregroundStyle(Color(nsColor:WinMacAccentPalette.prominentInk(dark:dark)))
                        }.buttonStyle(.borderedProminent)
                            .tint(Color(nsColor:WinMacAccentPalette.prominentColor(dark:dark))).controlSize(.small)
                    }
                    else { Text(L10n.text("İzin gerekli")).foregroundStyle(.primary) }
                }.frame(minHeight:27.5)
            }
            if settings.screenCaptureShortcut != nil && recordingShortcut == nil && bareShortcutConfirmation == nil && !shortcutRecordingFixture {
                if status.captureHotKeyActive { note(L10n.text("Kısayol etkin.")) }
                else if status.paused { note(L10n.text("Kısayol duraklatıldı.")) }
                else if status.screenCaptureBusy || status.captureEditorSuspended { note(L10n.text("Düzenleme bitince kısayol yeniden etkinleşir.")) }
                else if !status.screenCapturePermitted { note(L10n.text("Atandı; izin verdikten sonra paneli yeniden aç."),actionable:true) }
                else { note(L10n.text("Kısayol etkin değil."),actionable:true) }
            }
            if status.paused { note(L10n.text("Duraklatıldı. Genel’den sürdürebilirsin."),actionable:true) }
            else if status.screenCaptureBusy && !status.captureEditorSuspended { note(L10n.text("Ekran görüntüsü işlemi sürüyor.")) }
            if let error=shortcutInputError ?? status.captureHotKeyError { warning(error) }
            if let error=status.screenCaptureError { warning(error) }
            note(L10n.text("winMac görüntüleri karşıya yüklemez. Kopyala veya PNG olarak kaydet."))
        }
    }

    private func finishShortcutRecording() {
        if recordingShortcut != nil { recordingShortcut = nil; endShortcutRecording() }
    }
    private func setShortcut(_ chord: CaptureShortcut?) {
        bareShortcutConfirmation = nil
        shortcutInputError = assignCaptureShortcut(chord)
        if shortcutInputError == nil { settings.screenCaptureShortcut = chord }
        finishShortcutRecording()
    }

    private var workStatusActive: Bool {
        !status.paused && (settings.mousePointerEnabled || settings.windowSnapEnabled ||
            settings.swiftQuitEnabled || settings.ctrlToCmdRemapEnabled) &&
            !status.needsRuntimeRecovery(FeatureServicePlan(settings: settings)) && status.trusted
    }

    private var workStatus: String {
        if status.paused { return L10n.text("Duraklatıldı") }
        if !settings.mousePointerEnabled && !settings.windowSnapEnabled &&
            !settings.swiftQuitEnabled && !settings.ctrlToCmdRemapEnabled { return L10n.text("Arka plan özellikleri kapalı") }
        if status.needsRuntimeRecovery(FeatureServicePlan(settings: settings)) { return L10n.text("Bazı özellikler çalışmıyor") }
        return status.trusted ? L10n.text("Etkin") : L10n.text("İzin bekliyor")
    }

    private var generalPane: some View {
        VStack(alignment:.leading,spacing:9) {
            sectionLabel(L10n.text("Başlangıç"))
            group { toggle(L10n.text("Oturum açıldığında başlat"),value:$settings.launchAtLogin) }
            if let message=settings.launchAtLoginMessage { note(message) }
            if settings.staleLoginItemRegistered {
                Button(L10n.text("Eski başlangıç kaydını kaldır"),action:settings.removeStaleLoginItem).controlSize(.small)
            }
            sectionLabel(L10n.text("Durum"))
            group {
                HStack {
                    Text(L10n.text("Erişilebilirlik"))
                    Spacer()
                    if status.trusted { permissionStatus(L10n.text("İzin verildi")) }
                    else { Button(L10n.text("İzin ver"),action:openPermissions).controlSize(.small).help(L10n.text("Sistem Ayarları’nda Erişilebilirlik izni ver")) }
                }.frame(minHeight:27.5)
                rule
                HStack {
                    Text(L10n.text("Çalışma durumu"))
                    Spacer(minLength:6)
                    if workStatusActive { permissionStatus(workStatus) }
                    else { Text(workStatus).font(.system(size:12)).foregroundStyle(.primary) }
                }.frame(minHeight:27.5)
            }
            restoreFailure
            hotKeyFailure
            if status.needsRuntimeRecovery(FeatureServicePlan(settings:settings)) || status.hotKeyError != nil {
                note(status.paused ? L10n.text("Sürdürerek yeniden dene.") : L10n.text("Duraklatıp sürdürerek yeniden dene."),actionable:true)
            }
            VStack(spacing:2) {
                PanelActionRow(title:status.paused ? L10n.text("Sürdür"):L10n.text("Duraklat"),
                    glyph:status.paused ? .resume:.pause,
                    tint:status.paused ? .primary:Color(nsColor:PanelActionPalette.color(.pause,dark:dark)),
                    action:togglePause)
                PanelActionRow(title:L10n.text("Çıkış"),glyph:.quit,
                    tint:Color(nsColor:PanelActionPalette.color(.quit,dark:dark)),
                    accessibilityTitle:L10n.text("winMac’ten çık"),action:quit)
            }.padding(.horizontal,8)
        }
    }

}

/// Menu-like full-width native button action, with a quiet local hover.
private struct PanelActionRow: View {
    let title: String
    let glyph: WinMacGlyph
    var tint: Color = .primary
    var accessibilityTitle: String? = nil
    let action: () -> Void
    @State private var hovered = false
    @Environment(\.isEnabled) private var isEnabled

    var body: some View {
        Button(action: action) {
            HStack(spacing: 7) {
                WinMacGlyphView(glyph,size:17).frame(width:17,height:17)
                Text(title)
                Spacer()
            }
            .foregroundStyle(tint)
            .frame(maxWidth: .infinity, minHeight: 28, alignment: .leading)
            .contentShape(Rectangle())
            .background(isEnabled && hovered ? Color.primary.opacity(0.07) : .clear,
                        in: RoundedRectangle(cornerRadius: 5))
        }
        .buttonStyle(.borderless)
        .tint(tint)
        .onHover { hovered = $0 }
        .accessibilityLabel(accessibilityTitle ?? title)
    }
}

/// A native accessible control with one visual value, no thumb or tick marks.
private struct PanelSliderRow: View {
    let label: String
    @Binding var value: Double
    let range: ClosedRange<Double>
    let step: Double
    let format: PanelValueFormat
    let scale: String
    var sliderScale: FilledSliderScale = .linear

    var body: some View {
        HStack(spacing: 8) {
            Text(label).accessibilityHidden(true)
            Spacer(minLength:8)
            FilledValueSlider(label:label,value:$value,range:range,step:step,format:format,scale:scale,
                              sliderScale:sliderScale)
                .frame(width:196,height:FilledSliderMetrics.hitHeight)
        }
        .frame(minHeight: FilledSliderMetrics.hitHeight)
    }
}
