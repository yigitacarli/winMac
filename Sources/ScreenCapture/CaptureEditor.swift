import SwiftUI
import AppKit

@MainActor
final class CaptureDocument: ObservableObject {
    let image: CGImage
    @Published private(set) var annotations = CaptureAnnotations()
    private var annotationRevision: UInt64 = 0
    private let raster = CapturePreviewRaster()
    func previewRaster(size:CGSize,scale:CGFloat)->CGImage? {
        raster.image(base:image,strokes:annotations.strokes,revision:annotationRevision,size:size,scale:scale)
    }
    var previewRasterBuilds:Int { raster.builds }
    private func changeAnnotations(_ change:(inout CaptureAnnotations)->Void) {
        let count=annotations.strokes.count
        change(&annotations)
        if annotations.strokes.count != count {
            annotationRevision &+= 1
            raster.invalidate()
        }
    }
    @Published var tool: CaptureTool = .pen
    @Published var color: CaptureColor = .red
    @Published var preview: CaptureStroke?
    @Published var textAnchor: CGPoint?
    @Published var textDraft = ""
    init(image: CGImage) { self.image = image }
    func select(_ tool: CaptureTool) {
        guard textAnchor == nil else { return }
        preview = nil; self.tool = tool
        if tool == .highlight { color = .yellow }
    }
    func commit() {
        if let preview { changeAnnotations { $0.add(preview) } }
        preview = nil
    }
    func beginText(at point: CGPoint) { guard textAnchor == nil else { return }; textAnchor = point; textDraft = "" }
    func commitText() {
        guard let anchor = textAnchor else { return }
        changeAnnotations { $0.add(CaptureStroke(tool: .text, points: [anchor], color: color, text: textDraft)) }
        cancelText()
    }
    func cancelText() { textAnchor = nil; textDraft = "" }
    func undo() { guard textAnchor == nil else { return }; preview = nil; changeAnnotations { $0.undo() } }
    func png() -> Data? { annotations.png(base: image) }
}

enum CaptureEditorAction: Equatable {
    case copy, save, cancel, undo
    static func resolve(key: String, flags: NSEvent.ModifierFlags, editingText: Bool) -> Self? {
        guard !editingText else { return nil }
        let semantic = flags.intersection([.command,.control,.option,.shift,.function])
        guard semantic == .command || semantic == .control else { return nil }
        return switch key.lowercased() {
        case "c": .copy
        case "s": .save
        case "x": .cancel
        case "z": .undo
        default: nil
        }
    }
}

/// Only the actual key editor window receives these local commands. The
/// global Windows bridge may already have mapped Ctrl to Cmd; a single
/// window sendEvent path consumes either form once, never posts events.
@MainActor
final class CaptureEditorPanel: CapturePanel {
    var editingText: () -> Bool = { false }
    var handleAction: (CaptureEditorAction) -> Void = { _ in }
    var cancelText: () -> Void = {}
    override func sendEvent(_ event: NSEvent) {
        if isKeyWindow, event.type == .keyDown {
            if event.keyCode == 53 {
                if !event.isARepeat { if editingText() { cancelText() } else { handleAction(.cancel) } }
                return
            }
            let modifiers = event.modifierFlags.intersection([.command,.control,.shift,.option,.function])
            if !editingText(), (modifiers == .command || modifiers == .control),
               let key = event.charactersIgnoringModifiers, let action = CaptureEditorAction.resolve(key: key, flags: event.modifierFlags, editingText: editingText()) {
                if !event.isARepeat { handleAction(action) }
                return
            }
        }
        super.sendEvent(event)
    }
}

struct CaptureEditor: View {
    @ObservedObject var document: CaptureDocument
    let copy: () -> Void
    let save: () -> Void
    let cancel: () -> Void
    var saving = false
    var error: String? = nil
    @FocusState private var textFocused: Bool
    @State private var showColors = false
    @Environment(\.displayScale) private var displayScale
    @Environment(\.colorScheme) private var colorScheme
    private var dark: Bool { colorScheme == .dark }
    private var appAccent: Color { Color(nsColor:WinMacAccentPalette.color(dark:dark)) }
    private var prominentInk: Color { Color(nsColor:WinMacAccentPalette.prominentInk(dark:dark)) }
    private var prominentAccent: Color { Color(nsColor:WinMacAccentPalette.prominentColor(dark:dark)) }

    var body: some View {
        VStack(spacing: 0) {
            if document.textAnchor != nil {
                HStack(spacing: 8) {
                    TextField(L10n.text("Metin"), text: $document.textDraft)
                        .focused($textFocused)
                        .onAppear { textFocused = true }
                        .onChange(of: document.textDraft) { _, value in if value.count > 160 { document.textDraft = String(value.prefix(160)) } }
                        .onSubmit { document.commitText() }
                    colorPicker
                    Button(L10n.text("İptal")) { document.cancelText() }
                    Button { document.commitText() } label: {
                        Text(L10n.text("Ekle")).foregroundStyle(prominentInk)
                    }.buttonStyle(.borderedProminent).tint(prominentAccent)
                        .disabled(document.textDraft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                }.padding(10).disabled(saving)
            } else {
                ViewThatFits(in: .horizontal) {
                    HStack(spacing: 8) { tools; Spacer(minLength: 6); pixelDimensions }
                    VStack(alignment: .leading, spacing: 4) { tools; pixelDimensions }
                }.padding(.horizontal, 12).padding(.vertical, 7).disabled(saving)
            }
            Divider()
            GeometryReader { geo in
                let factor = min(geo.size.width / CGFloat(document.image.width), geo.size.height / CGFloat(document.image.height))
                let size = CGSize(width: CGFloat(document.image.width) * factor, height: CGFloat(document.image.height) * factor)
                ZStack {
                    Color(nsColor: .underPageBackgroundColor)
                    ZStack {
                        Canvas { context, size in
                            let cached=document.previewRaster(size:size,scale:displayScale)
                            context.draw(Image(decorative:cached ?? document.image,scale:1),in:CGRect(origin:.zero,size:size))
                            context.withCGContext { cg in
                                let pendingText = document.textAnchor.map { [CaptureStroke(tool: .text, points: [$0], color: document.color, text: document.textDraft)] } ?? []
                                let committed=cached == nil ? document.annotations.strokes : []
                                CaptureAnnotations.draw(committed + (document.preview.map { [$0] } ?? []) + pendingText, in: cg, size: size,
                                    referencePixelSize: CGSize(width: document.image.width, height: document.image.height))
                            }
                        }
                        .accessibilityHidden(true)
                    }
                    .frame(width: size.width, height: size.height)
                    .contentShape(Rectangle())
                    .accessibilityLabel(L10n.format("Seçilen ekran görüntüsü, %@ çarpı %@ piksel", String(describing: document.image.width), String(describing: document.image.height)))
                    .gesture(DragGesture(minimumDistance: 0, coordinateSpace: .local)
                        .onChanged { event in
                            guard document.tool != .text, document.textAnchor == nil else { return }
                            let point = CaptureStroke.normalized(event.location, in: size)
                            if document.preview == nil {
                                document.preview = CaptureStroke(tool: document.tool, points: [CaptureStroke.normalized(event.startLocation, in: size)], color: document.color)
                            }
                            document.preview?.append(point)
                        }
                        .onEnded { event in
                            if document.tool == .text {
                                guard document.textAnchor == nil else { return }
                                document.beginText(at: CaptureStroke.normalized(event.location, in: size))
                                textFocused = true
                            } else {
                                document.preview?.append(CaptureStroke.normalized(event.location, in: size))
                                document.commit()
                            }
                        })
                    .disabled(saving)
                }
            }
            .clipShape(RoundedRectangle(cornerRadius: 6))
            .padding(12)
            Divider()
            if let error { ScrollView { Text(error).font(.caption).foregroundStyle(.primary).frame(maxWidth:.infinity,alignment:.leading) }.frame(maxHeight:32).padding(.horizontal,12).padding(.top,4).accessibilityLabel(error) }
            if document.textAnchor == nil {
                HStack { Spacer(minLength: 4); actions }
                    .controlSize(.regular).padding(.horizontal, 12).padding(.vertical, 9).disabled(saving)
            } else {
                Text(L10n.text("Metni ekle veya iptal et.")).font(.caption).foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, alignment: .trailing).padding(10)
            }
        }
        .frame(minWidth: 360, minHeight: 200)
        .background(Color(nsColor: .windowBackgroundColor))
        .tint(appAccent)
        .onExitCommand { if document.textAnchor != nil { document.cancelText() } else { cancel() } }
    }
    private var pixelDimensions: some View {
        Text(verbatim: "\(document.image.width) × \(document.image.height) px")
            .font(.system(size: 11, design: .monospaced)).foregroundStyle(.secondary)
            .accessibilityLabel(L10n.format("%@ çarpı %@ piksel", String(describing: document.image.width), String(describing: document.image.height)))
            .fixedSize()
    }
    private var tools: some View {
        HStack(spacing: 6) {
            ForEach(CaptureTool.allCases) { tool in
                Button { document.select(tool) } label: {
                    WinMacGlyphView(tool.glyph,size:22)
                        .foregroundStyle(document.tool == tool ? Color(nsColor:WinMacAccentPalette.readableInk(dark:dark)) : Color(nsColor: .labelColor)).frame(width: 28, height: 28)
                        .background(document.tool == tool ? appAccent.opacity(0.12) : .clear, in: RoundedRectangle(cornerRadius: 5))
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain).help(tool.title).accessibilityLabel(tool.title)
                .accessibilityAddTraits(document.tool == tool ? .isSelected : [])
                .disabled(document.textAnchor != nil)
            }
            Divider().frame(height: 20)
            colorPicker
            Button { document.undo() } label: {
                WinMacGlyphView(.undo,size:22).foregroundStyle(Color(nsColor: .labelColor)).frame(width: 28,height: 28).contentShape(Rectangle())
            }.buttonStyle(.plain).help(L10n.text("Geri al")).accessibilityLabel(L10n.text("Geri al")).disabled(document.annotations.strokes.isEmpty || document.textAnchor != nil)
        }
    }
    private var colorPicker: some View {
            Button { showColors.toggle() } label: {
                HStack(spacing: 3) {
                    RoundedRectangle(cornerRadius: 4).fill(Color(cgColor: document.color.cgColor()))
                    .overlay(RoundedRectangle(cornerRadius: 4).strokeBorder(.primary.opacity(0.55), lineWidth: 1))
                    .frame(width: 18, height: 18)
                    WinMacGlyphView(.chevron,size:10)
                }.frame(width: 34, height: 28).contentShape(Rectangle())
            }.buttonStyle(.plain).help(L10n.format("Renk: %@", String(describing: document.color.title))).accessibilityLabel(L10n.format("Renk: %@", String(describing: document.color.title)))
                .popover(isPresented: $showColors, arrowEdge: .bottom) {
                    HStack(spacing: 7) {
                        ForEach(CaptureColor.allCases) { color in
                            Button { document.color = color; showColors = false } label: {
                                RoundedRectangle(cornerRadius: 4).fill(Color(cgColor: color.cgColor()))
                                    .overlay(RoundedRectangle(cornerRadius: 4).strokeBorder(.primary.opacity(0.6), lineWidth: 1))
                                    .frame(width: 22, height: 22)
                                    .padding(3)
                                    .background(document.color == color ? Color.primary.opacity(0.12) : .clear, in: RoundedRectangle(cornerRadius: 5))
                                    .contentShape(Rectangle())
                            }.buttonStyle(.plain).accessibilityLabel(color.title).help(color.title)
                                .accessibilityAddTraits(document.color == color ? .isSelected : [])
                        }
                    }.padding(8)
                }
    }
    private var actions: some View {
        HStack(spacing: 8) {
            Button(L10n.text("İptal"), action: cancel)
            Button(L10n.text("Kaydet…"), action: save).help(L10n.text("Command veya Control + S"))
            Button(action:copy) {
                Text(L10n.text("Kopyala")).foregroundStyle(prominentInk)
            }.buttonStyle(.borderedProminent).tint(prominentAccent).help(L10n.text("Command veya Control + C"))
        }.disabled(document.textAnchor != nil)
    }
}
