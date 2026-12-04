import AppKit
import PDFKit
import SwiftUI
import UniformTypeIdentifiers

enum NoteImageDrop {
    static func supports(_ provider: NSItemProvider) -> Bool {
        provider.hasItemConformingToTypeIdentifier(UTType.image.identifier)
            || provider.hasItemConformingToTypeIdentifier(UTType.fileURL.identifier)
    }

    static func fileURL(from item: NSSecureCoding?) -> URL? {
        if let url = item as? URL, url.isFileURL { return url }
        if let url = item as? NSURL, url.isFileURL { return url as URL }
        if let string = item as? String { return fileURL(from: string) }
        if let data = item as? Data,
           let string = String(data: data, encoding: .utf8)?.trimmingCharacters(in: .whitespacesAndNewlines.union(CharacterSet(charactersIn: "\0"))) {
            return fileURL(from: string)
        }
        return nil
    }

    static func fileURL(from string: String) -> URL? {
        if string.hasPrefix("file://") || string.hasPrefix("file:") { return URL(string: string) }
        if string.hasPrefix("/") { return URL(fileURLWithPath: string) }
        return nil
    }

    static func imageURLs(from pasteboard: NSPasteboard) -> [URL] {
        let options: [NSPasteboard.ReadingOptionKey: Any] = [.urlReadingFileURLsOnly: true]
        var urls = (pasteboard.readObjects(forClasses: [NSURL.self], options: options) as? [NSURL] ?? []).map { $0 as URL }
        if urls.isEmpty,
           let raw = pasteboard.propertyList(forType: NSPasteboard.PasteboardType(UTType.fileURL.identifier)),
           let url = fileURL(from: raw as? NSSecureCoding) {
            urls = [url]
        }
        if urls.isEmpty,
           let paths = pasteboard.propertyList(forType: NSPasteboard.PasteboardType("NSFilenamesPboardType")) as? [String] {
            urls = paths.map { URL(fileURLWithPath: $0) }
        }
        return urls.filter { url in
            guard let type = UTType(filenameExtension: url.pathExtension.lowercased()) else { return false }
            return type.conforms(to: .image)
        }
    }

    static func imageData(from pasteboard: NSPasteboard) -> Data? {
        guard let image = NSImage(pasteboard: pasteboard),
              let tiff = image.tiffRepresentation,
              let bitmap = NSBitmapImageRep(data: tiff) else { return nil }
        return bitmap.representation(using: .png, properties: [:])
    }

    static func stripImageFilenameLines(from text: String) -> String {
        let exts = [".png", ".jpg", ".jpeg", ".heic", ".tiff", ".tif", ".gif", ".webp"]
        let filtered = text.components(separatedBy: .newlines).filter { line in
            let trimmed = line.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
            if trimmed.isEmpty { return true }
            return !exts.contains(where: { trimmed.hasSuffix($0) })
        }
        return filtered.joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines)
    }
}

final class DropAwareTextView: NSTextView {
    var noteIsFrozen = false
    var onImageURLsDropped: (([URL]) -> Void)?
    var onImageDataDropped: ((Data) -> Void)?

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        registerForDraggedTypes([
            NSPasteboard.PasteboardType(UTType.fileURL.identifier),
            NSPasteboard.PasteboardType(UTType.image.identifier)
        ])
    }

    override func paste(_ sender: Any?) {
        guard !noteIsFrozen else { return }
        let pasteboard = NSPasteboard.general
        let urls = NoteImageDrop.imageURLs(from: pasteboard)
        if !urls.isEmpty {
            onImageURLsDropped?(urls)
            return
        }
        if let data = NoteImageDrop.imageData(from: pasteboard) {
            onImageDataDropped?(data)
            return
        }
        super.paste(sender)
    }

    override func draggingEntered(_ sender: NSDraggingInfo) -> NSDragOperation {
        guard !noteIsFrozen, canImportImage(from: sender.draggingPasteboard) else { return [] }
        return .copy
    }

    override func draggingUpdated(_ sender: NSDraggingInfo) -> NSDragOperation {
        draggingEntered(sender)
    }

    override func prepareForDragOperation(_ sender: NSDraggingInfo) -> Bool {
        !noteIsFrozen && canImportImage(from: sender.draggingPasteboard)
    }

    override func performDragOperation(_ sender: NSDraggingInfo) -> Bool {
        guard !noteIsFrozen else { return false }
        let pasteboard = sender.draggingPasteboard
        let urls = NoteImageDrop.imageURLs(from: pasteboard)
        if !urls.isEmpty {
            onImageURLsDropped?(urls)
            return true
        }
        guard let data = NoteImageDrop.imageData(from: pasteboard) else { return false }
        onImageDataDropped?(data)
        return true
    }

    private func canImportImage(from pasteboard: NSPasteboard) -> Bool {
        !NoteImageDrop.imageURLs(from: pasteboard).isEmpty
            || NoteImageDrop.imageData(from: pasteboard) != nil
    }
}

private struct NoteTextEditor: NSViewRepresentable {
    @Binding var text: String
    let fontName: String
    let fontSize: Double
    let textColorHex: String
    let isFrozen: Bool
    let onImageURLsDropped: ([URL]) -> Void
    let onImageDataDropped: (Data) -> Void

    func makeCoordinator() -> Coordinator { Coordinator(self) }

    func makeNSView(context: Context) -> NSScrollView {
        let textView = DropAwareTextView(frame: .zero)
        textView.delegate = context.coordinator
        textView.isRichText = false
        textView.importsGraphics = false
        textView.allowsUndo = true
        textView.minSize = NSSize(width: 0, height: 0)
        textView.maxSize = NSSize(width: CGFloat.greatestFiniteMagnitude, height: CGFloat.greatestFiniteMagnitude)
        textView.isVerticallyResizable = true
        textView.isHorizontallyResizable = false
        textView.autoresizingMask = [.width]
        textView.textContainer?.containerSize = NSSize(width: 0, height: CGFloat.greatestFiniteMagnitude)
        textView.textContainer?.widthTracksTextView = true
        textView.textContainerInset = NSSize(width: 6, height: 8)
        textView.drawsBackground = false
        textView.backgroundColor = .clear

        let scrollView = NSScrollView()
        scrollView.drawsBackground = false
        scrollView.contentView.drawsBackground = false
        scrollView.hasVerticalScroller = false
        scrollView.hasHorizontalScroller = false
        scrollView.verticalScrollElasticity = .none
        scrollView.borderType = .noBorder
        scrollView.documentView = textView
        update(textView, coordinator: context.coordinator)
        return scrollView
    }

    func updateNSView(_ scrollView: NSScrollView, context: Context) {
        context.coordinator.parent = self
        guard let textView = scrollView.documentView as? DropAwareTextView else { return }
        update(textView, coordinator: context.coordinator)
    }

    private func update(_ textView: DropAwareTextView, coordinator: Coordinator) {
        if !textView.hasMarkedText() && textView.string != text {
            let previousSelection = textView.selectedRange()
            textView.string = text
            let len = (text as NSString).length
            let loc = min(previousSelection.location, len)
            let selLen = min(previousSelection.length, len - loc)
            textView.setSelectedRange(NSRange(location: loc, length: selLen))
        }
        textView.noteIsFrozen = isFrozen
        textView.isEditable = !isFrozen
        textView.isSelectable = true
        textView.importsGraphics = false
        textView.font = NSFont(name: fontName, size: CGFloat(fontSize)) ?? .systemFont(ofSize: CGFloat(fontSize))
        textView.textColor = NSColor(hex: textColorHex)
        textView.insertionPointColor = NSColor(hex: textColorHex)
        textView.onImageURLsDropped = { urls in coordinator.parent.onImageURLsDropped(urls) }
        textView.onImageDataDropped = { data in coordinator.parent.onImageDataDropped(data) }
    }

    final class Coordinator: NSObject, NSTextViewDelegate {
        var parent: NoteTextEditor
        init(_ parent: NoteTextEditor) { self.parent = parent }

        func textDidChange(_ notification: Notification) {
            guard !parent.isFrozen,
                  let textView = notification.object as? NSTextView else { return }
            parent.text = textView.string
        }
    }
}

private struct NoteWindowFreezeBehavior: NSViewRepresentable {
    let isFrozen: Bool

    func makeNSView(context: Context) -> WindowFreezeView {
        let view = WindowFreezeView()
        view.isFrozen = isFrozen
        DispatchQueue.main.async { view.applyFreezeState() }
        return view
    }

    func updateNSView(_ view: WindowFreezeView, context: Context) {
        view.isFrozen = isFrozen
        DispatchQueue.main.async { view.applyFreezeState() }
    }

    final class WindowFreezeView: NSView {
        var isFrozen = false

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            applyFreezeState()
        }

        func applyFreezeState() {
            guard let window else { return }
            window.isMovable = !isFrozen
            window.isMovableByWindowBackground = !isFrozen
            if isFrozen {
                window.styleMask.remove(.resizable)
            } else {
                window.styleMask.insert(.resizable)
            }
            window.standardWindowButton(.closeButton)?.isEnabled = !isFrozen
        }

        override func hitTest(_ point: NSPoint) -> NSView? { nil }
    }
}

struct FloatNoteView: View {
    @ObservedObject var store: NoteStore
    let noteID: UUID
    let deleteNote: () -> Void
    let openManager: () -> Void
    let exportPDF: () -> Void
    let exportPNG: () -> Void
    let exportJPEG: () -> Void

    @AppStorage("Floats.translucentNotes") private var translucentNotes = true
    @AppStorage("Floats.noteOpacity") private var noteOpacity = 0.94
    @AppStorage("Floats.noteBackgroundHex") private var noteBackgroundHex = "#FFF4D6"

    private var note: FloatNote { store.note(id: noteID) ?? FloatNote(id: noteID) }
    private var activeBgHex: String { note.backgroundHex ?? noteBackgroundHex }
    private let fonts = ["Avenir Next", "Helvetica Neue", "Georgia", "Menlo", "Noteworthy", "SF Mono"]
    private let colors: [(String, String)] = [
        ("Charcoal", "#242424"), ("White", "#FFFFFF"), ("Blue", "#174EA6"),
        ("Red", "#A12622"), ("Green", "#28623A"), ("Purple", "#633B83"), ("Amber", "#B45309")
    ]
    private let paperColors: [(String, String?)] = [
        ("Global Default", nil), ("Yellow", "#FFF4D6"), ("White", "#F7F8FA"),
        ("Blue", "#EAF3FF"), ("Green", "#EAF5EC"), ("Pink", "#FCEAF1"),
        ("Lavender", "#F1ECFA"), ("Dark Glass", "#1F2228")
    ]
    private let sizes: [Double] = [12, 14, 16, 18, 20, 24, 28, 32]

    var body: some View {
        GeometryReader { viewport in
            let contentWidth = max(viewport.size.width - 16, 120)
            let imageMaxHeight = max(viewport.size.height * CGFloat(note.imageSizeRatio), 100)

            ScrollView(.vertical, showsIndicators: true) {
                VStack(alignment: .leading, spacing: 6) {
                    ForEach(note.imageFilenames, id: \.self) { filename in
                        imageCard(filename, maxWidth: contentWidth, maxHeight: imageMaxHeight)
                    }

                    ZStack(alignment: .topLeading) {
                        NoteTextEditor(
                            text: Binding(
                                get: { note.text },
                                set: { var changed = note; changed.text = $0; store.update(changed, debounce: true) }
                            ),
                            fontName: note.fontName,
                            fontSize: note.fontSize,
                            textColorHex: note.colorHex,
                            isFrozen: note.isFrozen,
                            onImageURLsDropped: importImageURLs,
                            onImageDataDropped: importImageData
                        )
                        if note.text.isEmpty {
                            Text(note.isFrozen ? "Frozen — unfreeze from the menu bar" : "Write a note…")
                                .font(.custom(note.fontName, size: note.fontSize))
                                .foregroundStyle(.secondary.opacity(0.65))
                                .padding(.horizontal, 10)
                                .padding(.top, 8)
                                .allowsHitTesting(false)
                        }
                    }
                    .frame(height: editorHeight(width: contentWidth, availableHeight: viewport.size.height))

                    if note.imageFilenames.isEmpty {
                        Label("Drop a photo here · double-click to choose", systemImage: "photo.badge.plus")
                            .font(.caption)
                            .foregroundStyle(.secondary.opacity(0.8))
                            .frame(maxWidth: .infinity, minHeight: 32)
                            .contentShape(Rectangle())
                            .onTapGesture(count: 2, perform: choosePhotos)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(8)
            }
            .background(Color.clear)
        }
        .background {
            ZStack {
                if translucentNotes {
                    Rectangle().fill(.regularMaterial).opacity(1 - noteOpacity)
                }
                Color(hex: activeBgHex).opacity(noteOpacity)
            }
        }
        .onDrop(of: [UTType.image, UTType.fileURL], isTargeted: nil, perform: handleDrop)
        .onPasteCommand(of: [.image, .fileURL], perform: importImages)
        .contextMenu {
            if !note.isFrozen {
                Button(note.isPinned ? "Unpin Note" : "Pin Above Other Apps", systemImage: note.isPinned ? "pin.slash" : "pin") {
                    var changed = note; changed.isPinned.toggle(); store.update(changed)
                }
                Button("Add Photo…", systemImage: "photo.badge.plus", action: choosePhotos)
                if !note.imageFilenames.isEmpty {
                    Menu("Photo Size") {
                        Button("Small (40%)") { var c = note; c.imageSizeRatio = 0.40; store.update(c) }
                        Button("Medium (60%)") { var c = note; c.imageSizeRatio = 0.60; store.update(c) }
                        Button("Large (76%)") { var c = note; c.imageSizeRatio = 0.76; store.update(c) }
                        Button("Fit Note (90%)") { var c = note; c.imageSizeRatio = 0.90; store.update(c) }
                    }
                    Button("Remove Image Name Text Only") {
                        var changed = note
                        changed.text = NoteImageDrop.stripImageFilenameLines(from: changed.text)
                        store.update(changed)
                    }
                }
                Divider()
                Menu("Font") {
                    ForEach(fonts, id: \.self) { font in
                        Button(font) { var changed = note; changed.fontName = font; store.update(changed) }
                    }
                }
                Menu("Text Color") {
                    ForEach(colors, id: \.0) { color in
                        Button(color.0) { var changed = note; changed.colorHex = color.1; store.update(changed) }
                    }
                }
                Menu("Paper Color") {
                    ForEach(paperColors, id: \.0) { p in
                        Button(p.0) {
                            var changed = note
                            changed.backgroundHex = p.1
                            if p.1 == "#1F2228" && changed.colorHex == "#242424" { changed.colorHex = "#F5F6F8" }
                            store.update(changed)
                        }
                    }
                }
                Menu("Font Size") {
                    ForEach(sizes, id: \.self) { size in
                        Button("\(Int(size)) pt") { var changed = note; changed.fontSize = size; store.update(changed) }
                    }
                }
                Divider()
                Menu("Export") {
                    Button("Export as PDF…", action: exportPDF)
                    Button("Export as PNG…", action: exportPNG)
                    Button("Export as JPEG…", action: exportJPEG)
                }
                Button("Notes Manager…", systemImage: "sidebar.left", action: openManager)
                Divider()
                if !note.imageFilenames.isEmpty {
                    Button("Remove All Photos", systemImage: "photo.badge.minus") {
                        store.removeAllImages(from: noteID)
                    }
                }
                Button("Delete Note", role: .destructive, action: deleteNote)
            } else {
                Text("Note is frozen")
                Text("Unfreeze from the menu bar or Notes Manager.")
            }
        }
        .background(NoteWindowFreezeBehavior(isFrozen: note.isFrozen))
        .frame(minWidth: 290, minHeight: 230)
    }

    private func editorHeight(width: CGFloat, availableHeight: CGFloat) -> CGFloat {
        let font = NSFont(name: note.fontName, size: CGFloat(note.fontSize)) ?? .systemFont(ofSize: CGFloat(note.fontSize))
        let sample = note.text.isEmpty ? " " : note.text + "\n"
        let attrString = NSAttributedString(string: sample, attributes: [.font: font])
        let framesetter = CTFramesetterCreateWithAttributedString(attrString as CFAttributedString)
        let targetSize = CGSize(width: max(width - 16, 80), height: CGFloat.greatestFiniteMagnitude)
        let fitSize = CTFramesetterSuggestFrameSizeWithConstraints(framesetter, CFRangeMake(0, 0), nil, targetSize, nil)
        let calculated = ceil(fitSize.height) + 24
        if note.imageFilenames.isEmpty {
            return max(max(100, availableHeight - 48), calculated)
        }
        return max(56, calculated)
    }

    @ViewBuilder
    private func imageCard(_ filename: String, maxWidth: CGFloat, maxHeight: CGFloat) -> some View {
        if let image = store.image(for: filename) {
            Image(nsImage: image)
                .resizable()
                .scaledToFit()
                .frame(maxWidth: maxWidth, maxHeight: maxHeight)
                .clipShape(RoundedRectangle(cornerRadius: 10))
                .frame(maxWidth: .infinity)
                .overlay(alignment: .topTrailing) {
                    if !note.isFrozen {
                        Button {
                            store.removeImage(filename, from: noteID)
                        } label: {
                            Image(systemName: "xmark")
                                .font(.caption.weight(.bold))
                                .padding(7)
                                .background(.regularMaterial, in: Circle())
                        }
                        .buttonStyle(.plain)
                        .padding(8)
                        .accessibilityLabel("Remove photo")
                    }
                }
                .contentShape(Rectangle())
                .onTapGesture(count: 2, perform: choosePhotos)
        }
    }

    @MainActor
    private func choosePhotos() {
        guard !note.isFrozen else { return }
        activateFloatsApp()
        let panel = NSOpenPanel()
        panel.title = "Add Photos to Note"
        panel.prompt = "Add Photos"
        panel.allowedContentTypes = [.image]
        panel.allowsMultipleSelection = true
        panel.canChooseDirectories = false
        panel.canChooseFiles = true
        guard panel.runModal() == .OK else { return }
        importImageURLs(panel.urls)
    }

    private func importImageURLs(_ urls: [URL]) {
        guard !note.isFrozen else { return }
        let store = store
        let noteID = noteID
        for url in urls {
            Task.detached(priority: .userInitiated) { [weak store] in
                let hasAccess = url.startAccessingSecurityScopedResource()
                defer { if hasAccess { url.stopAccessingSecurityScopedResource() } }
                guard let data = try? Data(contentsOf: url) else { return }
                await store?.attachImageData(data, to: noteID)
            }
        }
    }

    private func importImageData(_ data: Data) {
        guard !note.isFrozen else { return }
        _ = store.attachImageData(data, to: noteID)
    }

    private func handleDrop(_ providers: [NSItemProvider]) -> Bool {
        guard !note.isFrozen else { return false }
        let accepted = providers.filter(NoteImageDrop.supports)
        importImages(accepted)
        return !accepted.isEmpty
    }

    private func importImages(_ providers: [NSItemProvider]) {
        guard !note.isFrozen else { return }
        let fileURLType = UTType.fileURL.identifier
        let noteStore = store
        let targetNoteID = noteID

        for provider in providers {
            if provider.hasItemConformingToTypeIdentifier(fileURLType) {
                loadFileURL(from: provider, store: noteStore, noteID: targetNoteID, typeIdentifier: fileURLType)
                continue
            }

            let concreteImageType = provider.registeredTypeIdentifiers.first {
                UTType($0)?.conforms(to: .image) == true
            }
            if let concreteImageType {
                provider.loadDataRepresentation(forTypeIdentifier: concreteImageType) { data, _ in
                    guard let data, NSImage(data: data) != nil else { return }
                    Task { @MainActor in _ = noteStore.attachImageData(data, to: targetNoteID) }
                }
            }
        }
    }

    private func loadFileURL(from provider: NSItemProvider, store noteStore: NoteStore, noteID: UUID, typeIdentifier: String) {
        provider.loadFileRepresentation(forTypeIdentifier: typeIdentifier) { url, _ in
            if let url, let data = try? Data(contentsOf: url), NSImage(data: data) != nil {
                Task { @MainActor in _ = noteStore.attachImageData(data, to: noteID) }
                return
            }

            provider.loadItem(forTypeIdentifier: typeIdentifier, options: nil) { item, _ in
                guard let url = NoteImageDrop.fileURL(from: item) else { return }
                let hasAccess = url.startAccessingSecurityScopedResource()
                defer { if hasAccess { url.stopAccessingSecurityScopedResource() } }
                guard let data = try? Data(contentsOf: url), NSImage(data: data) != nil else { return }
                Task { @MainActor in _ = noteStore.attachImageData(data, to: noteID) }
            }
        }
    }
}

@MainActor
func exportNoteAsImage(_ note: FloatNote, window: NSWindow?, store: NoteStore, asJPEG: Bool) {
    activateFloatsApp()
    let panel = NSSavePanel()
    panel.allowedContentTypes = [asJPEG ? .jpeg : .png]
    let safeTitle = note.title.replacingOccurrences(of: "/", with: "-")
    panel.nameFieldStringValue = "\(safeTitle).\(asJPEG ? "jpg" : "png")"
    panel.title = asJPEG ? "Export Note as JPEG" : "Export Note as PNG"
    guard panel.runModal() == .OK, let url = panel.url else { return }

    let view: NSView
    if let contentView = window?.contentView {
        view = contentView
    } else {
        let fallback = NSHostingView(rootView: Text(note.text).padding(20).frame(width: 420, height: 340))
        fallback.frame = NSRect(x: 0, y: 0, width: 420, height: 340)
        fallback.layoutSubtreeIfNeeded()
        view = fallback
    }

    let bounds = view.bounds
    guard bounds.width > 0, bounds.height > 0,
          let rep = view.bitmapImageRepForCachingDisplay(in: bounds) else { return }
    view.cacheDisplay(in: bounds, to: rep)

    let data: Data? = asJPEG
        ? rep.representation(using: .jpeg, properties: [.compressionFactor: 0.90])
        : rep.representation(using: .png, properties: [:])

    guard let data else { return }
    do {
        try data.write(to: url, options: .atomic)
    } catch {
        let alert = NSAlert()
        alert.alertStyle = .warning
        alert.messageText = "Could Not Save Image"
        alert.informativeText = error.localizedDescription
        alert.runModal()
    }
}

@MainActor
func exportJSONBackupPanel(store: NoteStore) {
    activateFloatsApp()
    let panel = NSSavePanel()
    panel.allowedContentTypes = [.json]
    let fmt = DateFormatter()
    fmt.dateFormat = "yyyy-MM-dd-HHmm"
    panel.nameFieldStringValue = "Floats-Backup-\(fmt.string(from: Date())).json"
    panel.title = "Export JSON Backup"
    guard panel.runModal() == .OK, let url = panel.url else { return }
    do {
        try store.exportJSONBackup(to: url)
    } catch {
        let alert = NSAlert()
        alert.alertStyle = .warning
        alert.messageText = "Backup Export Failed"
        alert.informativeText = error.localizedDescription
        alert.runModal()
    }
}

@MainActor
func exportNotesAsPDF(_ notes: [FloatNote], store: NoteStore) {
    guard !notes.isEmpty else { return }
    activateFloatsApp()
    let panel = NSSavePanel()
    panel.allowedContentTypes = [.pdf]
    let defaultName: String
    if notes.count == 1 {
        let title = notes[0].title.trimmingCharacters(in: .whitespacesAndNewlines)
        defaultName = title.isEmpty ? "Float Note" : title.replacingOccurrences(of: "/", with: "-")
    } else {
        defaultName = "Floats-Notes"
    }
    panel.nameFieldStringValue = "\(defaultName).pdf"
    panel.title = notes.count == 1 ? "Export Note as PDF" : "Export Notes as PDF"
    guard panel.runModal() == .OK, let url = panel.url else { return }

    let document = PDFDocument()
    let pageWidth: CGFloat = 612
    let pageHeight: CGFloat = 792
    let marginX: CGFloat = 42
    let marginY: CGFloat = 48
    let contentWidth = pageWidth - (marginX * 2)
    let contentHeight = pageHeight - (marginY * 2)

    for note in notes {
        let trimmed = note.text.trimmingCharacters(in: .whitespacesAndNewlines)
        if !trimmed.isEmpty {
            let font = NSFont(name: note.fontName, size: CGFloat(note.fontSize)) ?? .systemFont(ofSize: CGFloat(note.fontSize))
            let textStorage = NSTextStorage(string: note.text, attributes: [
                .font: font,
                .foregroundColor: NSColor(hex: note.colorHex)
            ])
            let layoutManager = NSLayoutManager()
            textStorage.addLayoutManager(layoutManager)

            var glyphIndex = 0
            while glyphIndex < layoutManager.numberOfGlyphs {
                let textContainer = NSTextContainer(size: NSSize(width: contentWidth, height: contentHeight))
                textContainer.lineFragmentPadding = 0
                layoutManager.addTextContainer(textContainer)

                let glyphRange = layoutManager.glyphRange(for: textContainer)
                guard glyphRange.length > 0 else { break }

                let pageData = NSMutableData()
                if let consumer = CGDataConsumer(data: pageData as CFMutableData) {
                    var mediaBox = CGRect(x: 0, y: 0, width: pageWidth, height: pageHeight)
                    if let pdfCtx = CGContext(consumer: consumer, mediaBox: &mediaBox, nil) {
                        pdfCtx.beginPage(mediaBox: &mediaBox)
                        let nsCtx = NSGraphicsContext(cgContext: pdfCtx, flipped: false)
                        NSGraphicsContext.saveGraphicsState()
                        NSGraphicsContext.current = nsCtx

                        pdfCtx.saveGState()
                        pdfCtx.translateBy(x: marginX, y: pageHeight - marginY)
                        pdfCtx.scaleBy(x: 1.0, y: -1.0)
                        layoutManager.drawGlyphs(forGlyphRange: glyphRange, at: .zero)
                        pdfCtx.restoreGState()

                        NSGraphicsContext.restoreGraphicsState()
                        pdfCtx.endPage()
                        pdfCtx.closePDF()

                        if let tempDoc = PDFDocument(data: pageData as Data),
                           let page = tempDoc.page(at: 0) {
                            document.insert(page, at: document.pageCount)
                        }
                        glyphIndex = NSMaxRange(glyphRange)
                        continue
                    }
                }
                break
            }
        }

        for filename in note.imageFilenames {
            guard let image = store.image(for: filename) else { continue }
            let pageData = NSMutableData()
            if let consumer = CGDataConsumer(data: pageData as CFMutableData) {
                var mediaBox = CGRect(x: 0, y: 0, width: pageWidth, height: pageHeight)
                if let pdfCtx = CGContext(consumer: consumer, mediaBox: &mediaBox, nil) {
                    pdfCtx.beginPage(mediaBox: &mediaBox)
                    let imgSize = image.size
                    if imgSize.width > 0 && imgSize.height > 0 {
                        let scale = min(contentWidth / imgSize.width, contentHeight / imgSize.height, 1.0)
                        let renderWidth = imgSize.width * scale
                        let renderHeight = imgSize.height * scale
                        let renderX = marginX + (contentWidth - renderWidth) / 2
                        let renderY = marginY + (contentHeight - renderHeight) / 2
                        let renderRect = CGRect(x: renderX, y: renderY, width: renderWidth, height: renderHeight)

                        let nsCtx = NSGraphicsContext(cgContext: pdfCtx, flipped: false)
                        NSGraphicsContext.saveGraphicsState()
                        NSGraphicsContext.current = nsCtx
                        image.draw(in: renderRect)
                        NSGraphicsContext.restoreGraphicsState()
                    }
                    pdfCtx.endPage()
                    pdfCtx.closePDF()
                    if let tempDoc = PDFDocument(data: pageData as Data),
                       let page = tempDoc.page(at: 0) {
                        document.insert(page, at: document.pageCount)
                        continue
                    }
                }
            }
            if let fallbackPage = PDFPage(image: image) {
                document.insert(fallbackPage, at: document.pageCount)
            }
        }

        if document.pageCount == 0 {
            let pageData = NSMutableData()
            if let consumer = CGDataConsumer(data: pageData as CFMutableData) {
                var mediaBox = CGRect(x: 0, y: 0, width: pageWidth, height: pageHeight)
                if let pdfCtx = CGContext(consumer: consumer, mediaBox: &mediaBox, nil) {
                    pdfCtx.beginPage(mediaBox: &mediaBox)
                    pdfCtx.endPage()
                    pdfCtx.closePDF()
                    if let tempDoc = PDFDocument(data: pageData as Data),
                       let page = tempDoc.page(at: 0) {
                        document.insert(page, at: document.pageCount)
                    }
                }
            }
        }
    }

    try? FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
    if !document.write(to: url) {
        let alert = NSAlert()
        alert.alertStyle = .warning
        alert.messageText = "Could Not Save PDF"
        alert.informativeText = "Floats couldn’t write the PDF to \(url.lastPathComponent). Choose another folder and try again."
        alert.runModal()
    }
}
