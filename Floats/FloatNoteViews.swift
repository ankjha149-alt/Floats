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

    static func isImageFileURL(_ url: URL) -> Bool {
        let resolved = resolvedFileURL(url)
        if !resolved.pathExtension.isEmpty,
           let type = UTType(filenameExtension: resolved.pathExtension.lowercased()),
           type.conforms(to: .image) {
            return true
        }
        if let contentType = try? resolved.resourceValues(forKeys: [.contentTypeKey]).contentType,
           contentType.conforms(to: .image) {
            return true
        }
        return false
    }

    static func resolvedFileURL(_ url: URL) -> URL {
        if (url as NSURL).isFileReferenceURL(), let pathURL = (url as NSURL).filePathURL {
            return pathURL
        }
        return url.standardizedFileURL
    }

    static func imageURLs(from pasteboard: NSPasteboard) -> [URL] {
        let options: [NSPasteboard.ReadingOptionKey: Any] = [.urlReadingFileURLsOnly: true]
        var urls = (pasteboard.readObjects(forClasses: [NSURL.self], options: options) as? [NSURL] ?? []).map { resolvedFileURL($0 as URL) }
        if urls.isEmpty,
           let raw = pasteboard.propertyList(forType: NSPasteboard.PasteboardType(UTType.fileURL.identifier)),
           let url = fileURL(from: raw as? NSSecureCoding) {
            urls = [resolvedFileURL(url)]
        }
        if urls.isEmpty,
           let paths = pasteboard.propertyList(forType: NSPasteboard.PasteboardType("NSFilenamesPboardType")) as? [String] {
            urls = paths.map { URL(fileURLWithPath: $0).standardizedFileURL }
        }
        if urls.isEmpty,
           let items = pasteboard.pasteboardItems {
            for item in items {
                if let str = item.string(forType: .fileURL), let url = fileURL(from: str) {
                    urls.append(resolvedFileURL(url))
                }
            }
        }
        return urls.filter(isImageFileURL)
    }

    static func imageData(from pasteboard: NSPasteboard) -> Data? {
        let directTypes: [NSPasteboard.PasteboardType] = [
            NSPasteboard.PasteboardType(UTType.png.identifier),
            NSPasteboard.PasteboardType(UTType.jpeg.identifier),
            NSPasteboard.PasteboardType(UTType.heic.identifier),
            NSPasteboard.PasteboardType(UTType.webP.identifier),
            NSPasteboard.PasteboardType(UTType.gif.identifier),
            .tiff
        ]
        for type in directTypes {
            if let data = pasteboard.data(forType: type), NSImage(data: data) != nil {
                return data
            }
        }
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
    var noteIsPinned = true
    var noteIsCollapsed = false
    var noteHasImages = false
    var onImageURLsDropped: (([URL]) -> Void)?
    var onImageDataDropped: ((Data) -> Void)?
    var onTextMutated: ((String) -> Void)?
    var onInsertImageRequested: (() -> Void)?
    var onDragHighlightChanged: ((Bool) -> Void)?
    var onTogglePin: (() -> Void)?
    var onToggleCollapse: (() -> Void)?
    var onToggleFreeze: (() -> Void)?
    var onExportNote: (() -> Void)?
    var onDuplicateNote: (() -> Void)?
    var onOpenManager: (() -> Void)?
    var onTrashNote: (() -> Void)?
    var onRemoveAllPhotos: (() -> Void)?
    var onSetFont: ((String) -> Void)?
    var onSetFontSize: ((Double) -> Void)?
    var onSetTextColor: ((String) -> Void)?
    var onSetPaperColor: ((String?) -> Void)?
    var onSetPhotoSize: ((Double) -> Void)?

    private let filePromiseQueue = OperationQueue()

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        var types: [NSPasteboard.PasteboardType] = [
            .fileURL,
            NSPasteboard.PasteboardType("NSFilenamesPboardType"),
            .tiff,
            .png,
            NSPasteboard.PasteboardType(UTType.image.identifier),
            NSPasteboard.PasteboardType(UTType.jpeg.identifier),
            NSPasteboard.PasteboardType(UTType.heic.identifier),
            NSPasteboard.PasteboardType(UTType.webP.identifier),
            NSPasteboard.PasteboardType(UTType.gif.identifier)
        ]
        types.append(contentsOf: NSFilePromiseReceiver.readableDraggedTypes.map { NSPasteboard.PasteboardType($0) })
        registerForDraggedTypes(types)
    }

    override func menu(for event: NSEvent) -> NSMenu? {
        let menu = super.menu(for: event) ?? NSMenu()

        if noteIsFrozen {
            let unfreeze = NSMenuItem(title: "Unfreeze Note", action: #selector(handleToggleFreezeMenu(_:)), keyEquivalent: "")
            unfreeze.target = self
            unfreeze.image = NSImage(systemSymbolName: "lock.open", accessibilityDescription: "Unfreeze Note")
            menu.insertItem(unfreeze, at: 0)
            menu.insertItem(NSMenuItem.separator(), at: 1)
            return menu
        }

        // Top quick-insert actions above native Cut / Copy / Paste
        var idx = 0
        let insertImgItem = NSMenuItem(title: "Insert Image…", action: #selector(handleInsertImageMenu(_:)), keyEquivalent: "")
        insertImgItem.target = self
        insertImgItem.image = NSImage(systemSymbolName: "photo.badge.plus", accessibilityDescription: "Insert Image")
        menu.insertItem(insertImgItem, at: idx); idx += 1

        if canImportImage(from: NSPasteboard.general) {
            let pasteImgItem = NSMenuItem(title: "Paste Image", action: #selector(handlePasteImageMenu(_:)), keyEquivalent: "")
            pasteImgItem.target = self
            pasteImgItem.image = NSImage(systemSymbolName: "doc.on.clipboard", accessibilityDescription: "Paste Image")
            menu.insertItem(pasteImgItem, at: idx); idx += 1
        }

        let checklistItem = NSMenuItem(title: "Insert Checklist Item", action: #selector(handleInsertChecklistMenu(_:)), keyEquivalent: "")
        checklistItem.target = self
        checklistItem.image = NSImage(systemSymbolName: "checklist", accessibilityDescription: "Insert Checklist Item")
        menu.insertItem(checklistItem, at: idx); idx += 1
        menu.insertItem(NSMenuItem.separator(), at: idx)

        // Note window & styling actions below native editing items
        menu.addItem(NSMenuItem.separator())

        let styleItem = NSMenuItem(title: "Style & Paper", action: nil, keyEquivalent: "")
        styleItem.image = NSImage(systemSymbolName: "paintpalette", accessibilityDescription: "Style")
        let styleMenu = NSMenu()

        let paperMenu = NSMenu()
        let paperPresets: [(String, String?)] = [
            ("Global Default", nil), ("Yellow", "#FFF4D6"), ("White", "#F7F8FA"),
            ("Blue", "#EAF3FF"), ("Green", "#EAF5EC"), ("Pink", "#FCEAF1"),
            ("Lavender", "#F1ECFA"), ("Dark Glass", "#1F2228")
        ]
        for (name, hex) in paperPresets {
            let item = NSMenuItem(title: name, action: #selector(handlePaperColorMenu(_:)), keyEquivalent: "")
            item.target = self
            item.representedObject = hex ?? ""
            paperMenu.addItem(item)
        }
        let paperRoot = NSMenuItem(title: "Paper Color", action: nil, keyEquivalent: "")
        paperRoot.submenu = paperMenu
        styleMenu.addItem(paperRoot)

        let textColorMenu = NSMenu()
        let colorPresets: [(String, String)] = [
            ("Charcoal", "#242424"), ("White", "#FFFFFF"), ("Blue", "#174EA6"),
            ("Red", "#A12622"), ("Green", "#28623A"), ("Purple", "#633B83"), ("Amber", "#B45309")
        ]
        for (name, hex) in colorPresets {
            let item = NSMenuItem(title: name, action: #selector(handleTextColorMenu(_:)), keyEquivalent: "")
            item.target = self
            item.representedObject = hex
            textColorMenu.addItem(item)
        }
        let colorRoot = NSMenuItem(title: "Text Color", action: nil, keyEquivalent: "")
        colorRoot.submenu = textColorMenu
        styleMenu.addItem(colorRoot)

        let fontMenu = NSMenu()
        for font in ["Avenir Next", "Helvetica Neue", "Georgia", "Menlo", "Noteworthy", "SF Mono"] {
            let item = NSMenuItem(title: font, action: #selector(handleFontMenu(_:)), keyEquivalent: "")
            item.target = self
            item.representedObject = font
            fontMenu.addItem(item)
        }
        let fontRoot = NSMenuItem(title: "Font", action: nil, keyEquivalent: "")
        fontRoot.submenu = fontMenu
        styleMenu.addItem(fontRoot)

        let sizeMenu = NSMenu()
        for sz in [12.0, 14.0, 16.0, 18.0, 20.0, 24.0, 28.0, 32.0] {
            let item = NSMenuItem(title: "\(Int(sz)) pt", action: #selector(handleFontSizeMenu(_:)), keyEquivalent: "")
            item.target = self
            item.representedObject = NSNumber(value: sz)
            sizeMenu.addItem(item)
        }
        let sizeRoot = NSMenuItem(title: "Font Size", action: nil, keyEquivalent: "")
        sizeRoot.submenu = sizeMenu
        styleMenu.addItem(sizeRoot)

        if noteHasImages {
            let photoMenu = NSMenu()
            for (title, ratio) in [("Small (40%)", 0.40), ("Medium (60%)", 0.60), ("Large (76%)", 0.76), ("Fit Note (90%)", 0.90)] {
                let item = NSMenuItem(title: title, action: #selector(handlePhotoSizeMenu(_:)), keyEquivalent: "")
                item.target = self
                item.representedObject = NSNumber(value: ratio)
                photoMenu.addItem(item)
            }
            let photoRoot = NSMenuItem(title: "Photo Size", action: nil, keyEquivalent: "")
            photoRoot.submenu = photoMenu
            styleMenu.addItem(photoRoot)

            let removePhotos = NSMenuItem(title: "Remove All Photos", action: #selector(handleRemoveAllPhotosMenu(_:)), keyEquivalent: "")
            removePhotos.target = self
            styleMenu.addItem(NSMenuItem.separator())
            styleMenu.addItem(removePhotos)
        }

        styleItem.submenu = styleMenu
        menu.addItem(styleItem)

        let pinItem = NSMenuItem(title: noteIsPinned ? "Unpin Note" : "Pin Above Other Apps", action: #selector(handleTogglePinMenu(_:)), keyEquivalent: "")
        pinItem.target = self
        pinItem.image = NSImage(systemSymbolName: noteIsPinned ? "pin.slash" : "pin", accessibilityDescription: "Pin")
        menu.addItem(pinItem)

        let collapseItem = NSMenuItem(title: noteIsCollapsed ? "Expand Note" : "Collapse to Title Bar", action: #selector(handleToggleCollapseMenu(_:)), keyEquivalent: "")
        collapseItem.target = self
        collapseItem.image = NSImage(systemSymbolName: noteIsCollapsed ? "chevron.down" : "chevron.up", accessibilityDescription: "Collapse")
        menu.addItem(collapseItem)

        let freezeItem = NSMenuItem(title: "Freeze Note", action: #selector(handleToggleFreezeMenu(_:)), keyEquivalent: "")
        freezeItem.target = self
        freezeItem.image = NSImage(systemSymbolName: "snowflake", accessibilityDescription: "Freeze")
        menu.addItem(freezeItem)

        let exportItem = NSMenuItem(title: "Export Note… (PDF / PNG / JPEG)", action: #selector(handleExportMenu(_:)), keyEquivalent: "")
        exportItem.target = self
        exportItem.image = NSImage(systemSymbolName: "square.and.arrow.up", accessibilityDescription: "Export")
        menu.addItem(exportItem)

        let dupItem = NSMenuItem(title: "Duplicate Note", action: #selector(handleDuplicateMenu(_:)), keyEquivalent: "")
        dupItem.target = self
        dupItem.image = NSImage(systemSymbolName: "plus.square.on.square", accessibilityDescription: "Duplicate")
        menu.addItem(dupItem)

        let managerItem = NSMenuItem(title: "Notes Manager…", action: #selector(handleOpenManagerMenu(_:)), keyEquivalent: "")
        managerItem.target = self
        managerItem.image = NSImage(systemSymbolName: "sidebar.left", accessibilityDescription: "Notes Manager")
        menu.addItem(managerItem)

        menu.addItem(NSMenuItem.separator())
        let trashItem = NSMenuItem(title: "Move to Trash", action: #selector(handleTrashMenu(_:)), keyEquivalent: "")
        trashItem.target = self
        trashItem.image = NSImage(systemSymbolName: "trash", accessibilityDescription: "Move to Trash")
        menu.addItem(trashItem)

        return menu
    }

    @objc private func handleTogglePinMenu(_ sender: Any?) { onTogglePin?() }
    @objc private func handleToggleCollapseMenu(_ sender: Any?) { onToggleCollapse?() }
    @objc private func handleToggleFreezeMenu(_ sender: Any?) { onToggleFreeze?() }
    @objc private func handleExportMenu(_ sender: Any?) { onExportNote?() }
    @objc private func handleDuplicateMenu(_ sender: Any?) { onDuplicateNote?() }
    @objc private func handleOpenManagerMenu(_ sender: Any?) { onOpenManager?() }
    @objc private func handleTrashMenu(_ sender: Any?) { onTrashNote?() }
    @objc private func handleRemoveAllPhotosMenu(_ sender: Any?) { onRemoveAllPhotos?() }
    @objc private func handleFontMenu(_ sender: NSMenuItem) { if let f = sender.representedObject as? String { onSetFont?(f) } }
    @objc private func handleFontSizeMenu(_ sender: NSMenuItem) { if let n = sender.representedObject as? NSNumber { onSetFontSize?(n.doubleValue) } }
    @objc private func handleTextColorMenu(_ sender: NSMenuItem) { if let hex = sender.representedObject as? String { onSetTextColor?(hex) } }
    @objc private func handlePaperColorMenu(_ sender: NSMenuItem) {
        if let hex = sender.representedObject as? String { onSetPaperColor?(hex.isEmpty ? nil : hex) }
    }
    @objc private func handlePhotoSizeMenu(_ sender: NSMenuItem) { if let n = sender.representedObject as? NSNumber { onSetPhotoSize?(n.doubleValue) } }

    @objc private func handleInsertImageMenu(_ sender: Any?) {
        onInsertImageRequested?()
    }

    @objc private func handlePasteImageMenu(_ sender: Any?) {
        let pb = NSPasteboard.general
        let urls = NoteImageDrop.imageURLs(from: pb)
        if !urls.isEmpty {
            onImageURLsDropped?(urls)
            return
        }
        if let data = NoteImageDrop.imageData(from: pb) {
            onImageDataDropped?(data)
        }
    }

    @objc private func handleInsertChecklistMenu(_ sender: Any?) {
        guard !noteIsFrozen else { return }
        let prefix = (string.isEmpty || string.hasSuffix("\n")) ? "☐ " : "\n☐ "
        insertText(prefix, replacementRange: selectedRange())
        onTextMutated?(string)
    }

    override func mouseDown(with event: NSEvent) {
        if !noteIsFrozen && event.clickCount == 1 {
            let point = convert(event.locationInWindow, from: nil)
            let charIndex = characterIndexForInsertion(at: point)
            let ns = string as NSString
            if charIndex < ns.length {
                let lineRange = ns.lineRange(for: NSRange(location: charIndex, length: 0))
                let offsetInLine = charIndex - lineRange.location
                // Click on the checkbox prefix area (first 7 characters of line) toggles the checkbox
                if offsetInLine <= 7,
                   let toggled = NoteChecklist.toggleCheckbox(in: string, atCharacterIndex: charIndex) {
                    string = toggled
                    setSelectedRange(NSRange(location: min(charIndex, (toggled as NSString).length), length: 0))
                    onTextMutated?(toggled)
                    return
                }
            }
        }
        super.mouseDown(with: event)
    }

    override func insertNewline(_ sender: Any?) {
        if !noteIsFrozen {
            let ns = string as NSString
            let sel = selectedRange()
            if sel.length == 0, sel.location <= ns.length {
                let lineRange = ns.lineRange(for: NSRange(location: max(min(sel.location, ns.length) - 1, 0), length: 0))
                let line = ns.substring(with: lineRange).replacingOccurrences(of: "\n", with: "")
                if let prefix = NoteChecklist.continuationPrefix(forLine: line) {
                    if line.trimmingCharacters(in: .whitespacesAndNewlines) == prefix.trimmingCharacters(in: .whitespacesAndNewlines) {
                        // Empty checklist line: clear prefix instead of looping endlessly
                        replaceCharacters(in: lineRange, with: "\n")
                        onTextMutated?(string)
                        return
                    }
                    super.insertNewline(sender)
                    insertText(prefix, replacementRange: selectedRange())
                    onTextMutated?(string)
                    return
                }
            }
        }
        super.insertNewline(sender)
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
        guard !noteIsFrozen else { return [] }
        if canImportImage(from: sender.draggingPasteboard) || hasImageFilePromises(in: sender.draggingPasteboard) {
            onDragHighlightChanged?(true)
            return .copy
        }
        return super.draggingEntered(sender)
    }

    override func draggingUpdated(_ sender: NSDraggingInfo) -> NSDragOperation {
        guard !noteIsFrozen else { return [] }
        if canImportImage(from: sender.draggingPasteboard) || hasImageFilePromises(in: sender.draggingPasteboard) {
            return .copy
        }
        return super.draggingUpdated(sender)
    }

    override func draggingExited(_ sender: NSDraggingInfo?) {
        onDragHighlightChanged?(false)
        super.draggingExited(sender)
    }

    override func prepareForDragOperation(_ sender: NSDraggingInfo) -> Bool {
        if !noteIsFrozen && (canImportImage(from: sender.draggingPasteboard) || hasImageFilePromises(in: sender.draggingPasteboard)) {
            return true
        }
        return super.prepareForDragOperation(sender)
    }

    override func performDragOperation(_ sender: NSDraggingInfo) -> Bool {
        onDragHighlightChanged?(false)
        guard !noteIsFrozen else { return false }
        let pasteboard = sender.draggingPasteboard

        let urls = NoteImageDrop.imageURLs(from: pasteboard)
        if !urls.isEmpty {
            onImageURLsDropped?(urls)
            return true
        }

        if let receivers = pasteboard.readObjects(forClasses: [NSFilePromiseReceiver.self], options: nil) as? [NSFilePromiseReceiver],
           !receivers.isEmpty {
            let destDir = FileManager.default.temporaryDirectory.appendingPathComponent("Floats-Drop-\(UUID().uuidString)", isDirectory: true)
            try? FileManager.default.createDirectory(at: destDir, withIntermediateDirectories: true)
            for receiver in receivers {
                receiver.receivePromisedFiles(atDestination: destDir, options: [:], operationQueue: filePromiseQueue) { [weak self] fileURL, error in
                    guard error == nil, let data = try? Data(contentsOf: fileURL), NSImage(data: data) != nil else { return }
                    DispatchQueue.main.async {
                        self?.onImageDataDropped?(data)
                    }
                    try? FileManager.default.removeItem(at: fileURL)
                }
            }
            return true
        }

        if let data = NoteImageDrop.imageData(from: pasteboard) {
            onImageDataDropped?(data)
            return true
        }

        return super.performDragOperation(sender)
    }

    private func canImportImage(from pasteboard: NSPasteboard) -> Bool {
        !NoteImageDrop.imageURLs(from: pasteboard).isEmpty
            || NoteImageDrop.imageData(from: pasteboard) != nil
    }

    private func hasImageFilePromises(in pasteboard: NSPasteboard) -> Bool {
        guard let receivers = pasteboard.readObjects(forClasses: [NSFilePromiseReceiver.self], options: nil) as? [NSFilePromiseReceiver] else {
            return false
        }
        return receivers.contains { receiver in
            receiver.fileTypes.contains { UTType($0)?.conforms(to: .image) == true }
        }
    }
}

private struct NoteTextEditor: NSViewRepresentable {
    @Binding var text: String
    let fontName: String
    let fontSize: Double
    let textColorHex: String
    let isFrozen: Bool
    let isPinned: Bool
    let isCollapsed: Bool
    let hasImages: Bool
    let onImageURLsDropped: ([URL]) -> Void
    let onImageDataDropped: (Data) -> Void
    let onInsertImageRequested: () -> Void
    let onDragHighlightChanged: (Bool) -> Void
    let onTogglePin: () -> Void
    let onToggleCollapse: () -> Void
    let onToggleFreeze: () -> Void
    let onExportNote: () -> Void
    let onDuplicateNote: () -> Void
    let onOpenManager: () -> Void
    let onTrashNote: () -> Void
    let onRemoveAllPhotos: () -> Void
    let onSetFont: (String) -> Void
    let onSetFontSize: (Double) -> Void
    let onSetTextColor: (String) -> Void
    let onSetPaperColor: (String?) -> Void
    let onSetPhotoSize: (Double) -> Void

    func makeCoordinator() -> Coordinator { Coordinator(self) }

    func makeNSView(context: Context) -> NSScrollView {
        let textView = DropAwareTextView(frame: .zero)
        textView.delegate = context.coordinator
        textView.isRichText = false
        textView.importsGraphics = false
        textView.allowsUndo = true
        textView.isAutomaticLinkDetectionEnabled = true
        textView.isAutomaticDataDetectionEnabled = true
        textView.minSize = NSSize(width: 0, height: 0)
        textView.maxSize = NSSize(width: CGFloat.greatestFiniteMagnitude, height: CGFloat.greatestFiniteMagnitude)
        textView.isVerticallyResizable = true
        textView.isHorizontallyResizable = false
        textView.autoresizingMask = [.width]
        textView.textContainer?.containerSize = NSSize(width: 0, height: CGFloat.greatestFiniteMagnitude)
        textView.textContainer?.widthTracksTextView = true
        textView.textContainerInset = NSSize(width: 6, height: 6)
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
        textView.onTextMutated = { newText in coordinator.parent.text = newText }
        textView.noteIsPinned = isPinned
        textView.noteIsCollapsed = isCollapsed
        textView.noteHasImages = hasImages
        textView.onInsertImageRequested = { coordinator.parent.onInsertImageRequested() }
        textView.onDragHighlightChanged = { highlighted in coordinator.parent.onDragHighlightChanged(highlighted) }
        textView.onTogglePin = { coordinator.parent.onTogglePin() }
        textView.onToggleCollapse = { coordinator.parent.onToggleCollapse() }
        textView.onToggleFreeze = { coordinator.parent.onToggleFreeze() }
        textView.onExportNote = { coordinator.parent.onExportNote() }
        textView.onDuplicateNote = { coordinator.parent.onDuplicateNote() }
        textView.onOpenManager = { coordinator.parent.onOpenManager() }
        textView.onTrashNote = { coordinator.parent.onTrashNote() }
        textView.onRemoveAllPhotos = { coordinator.parent.onRemoveAllPhotos() }
        textView.onSetFont = { f in coordinator.parent.onSetFont(f) }
        textView.onSetFontSize = { s in coordinator.parent.onSetFontSize(s) }
        textView.onSetTextColor = { c in coordinator.parent.onSetTextColor(c) }
        textView.onSetPaperColor = { p in coordinator.parent.onSetPaperColor(p) }
        textView.onSetPhotoSize = { r in coordinator.parent.onSetPhotoSize(r) }
    }

    final class Coordinator: NSObject, NSTextViewDelegate {
        var parent: NoteTextEditor
        init(_ parent: NoteTextEditor) { self.parent = parent }

        func textDidChange(_ notification: Notification) {
            guard !parent.isFrozen,
                  let textView = notification.object as? NSTextView else { return }
            parent.text = textView.string
        }

        func textView(_ textView: NSTextView, clickedOnLink link: Any, at charIndex: Int) -> Bool {
            if let url = link as? URL {
                NSWorkspace.shared.open(url)
                return true
            }
            if let str = link as? String, let url = URL(string: str) {
                NSWorkspace.shared.open(url)
                return true
            }
            return false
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

@MainActor
private final class NoteHoverState: ObservableObject {
    @Published var isHovering = false
    @Published var isDropTargeted = false
}

struct FloatNoteView: View {
    @ObservedObject var store: NoteStore
    @StateObject private var hoverState = NoteHoverState()
    let noteID: UUID
    let trashNote: () -> Void
    let duplicateNote: () -> Void
    let toggleCollapse: () -> Void
    let openManager: () -> Void
    let exportNote: () -> Void

    @AppStorage("Floats.translucentNotes") private var translucentNotes = true
    @AppStorage("Floats.noteOpacity") private var noteOpacity = 0.94
    @AppStorage("Floats.noteBackgroundHex") private var noteBackgroundHex = "#FFF4D6"
    @AppStorage("Floats.noteCornerRadius") private var noteCornerRadius = 16.0

    private var note: FloatNote { store.note(id: noteID) ?? FloatNote(id: noteID) }
    private var activeBgHex: String { note.backgroundHex ?? noteBackgroundHex }
    private var isLightPaper: Bool { NSColor.isLightHex(activeBgHex) }
    private var adaptiveMutedColor: Color { isLightPaper ? Color.black.opacity(0.45) : Color.white.opacity(0.55) }
    private var adaptiveIconColor: Color { isLightPaper ? Color.black.opacity(0.62) : Color.white.opacity(0.75) }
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
        VStack(spacing: 0) {
            // Subtle auto-hiding hover header (always visible when collapsed)
            headerBar

            if !note.isCollapsed {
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
                                    isPinned: note.isPinned,
                                    isCollapsed: note.isCollapsed,
                                    hasImages: !note.imageFilenames.isEmpty,
                                    onImageURLsDropped: importImageURLs,
                                    onImageDataDropped: importImageData,
                                    onInsertImageRequested: choosePhotos,
                                    onDragHighlightChanged: { highlighted in
                                        withAnimation(.easeInOut(duration: 0.12)) {
                                            hoverState.isDropTargeted = highlighted
                                        }
                                    },
                                    onTogglePin: { var c = note; c.isPinned.toggle(); store.update(c) },
                                    onToggleCollapse: toggleCollapse,
                                    onToggleFreeze: { var c = note; c.isFrozen.toggle(); store.update(c) },
                                    onExportNote: exportNote,
                                    onDuplicateNote: duplicateNote,
                                    onOpenManager: openManager,
                                    onTrashNote: trashNote,
                                    onRemoveAllPhotos: { store.removeAllImages(from: noteID) },
                                    onSetFont: { f in var c = note; c.fontName = f; store.update(c) },
                                    onSetFontSize: { s in var c = note; c.fontSize = s; store.update(c) },
                                    onSetTextColor: { hex in var c = note; c.colorHex = hex; store.update(c) },
                                    onSetPaperColor: { hex in
                                        var c = note
                                        c.backgroundHex = hex
                                        if hex == "#1F2228" && c.colorHex == "#242424" { c.colorHex = "#F5F6F8" }
                                        store.update(c)
                                    },
                                    onSetPhotoSize: { r in var c = note; c.imageSizeRatio = r; store.update(c) }
                                )
                                if note.text.isEmpty {
                                    Text(note.isFrozen ? "Frozen — unfreeze from the menu bar" : "Write a note…")
                                        .font(.custom(note.fontName, size: note.fontSize))
                                        .foregroundStyle(adaptiveMutedColor)
                                        .padding(.horizontal, 10)
                                        .padding(.top, 6)
                                        .allowsHitTesting(false)
                                }
                            }
                            .frame(height: editorHeight(width: contentWidth, availableHeight: viewport.size.height))


                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(.horizontal, 8)
                        .padding(.bottom, 8)
                    }
                    .background(Color.clear)
                }
            }
        }
        .background {
            ZStack {
                if translucentNotes {
                    RoundedRectangle(cornerRadius: noteCornerRadius, style: .continuous)
                        .fill(.regularMaterial)
                        .opacity(1 - noteOpacity)
                }
                RoundedRectangle(cornerRadius: noteCornerRadius, style: .continuous)
                    .fill(Color(hex: activeBgHex).opacity(noteOpacity))
            }
            .ignoresSafeArea()
        }
        .clipShape(RoundedRectangle(cornerRadius: noteCornerRadius, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: noteCornerRadius, style: .continuous)
                .stroke(isLightPaper ? Color.black.opacity(0.14) : Color.white.opacity(0.16), lineWidth: 0.75)
                .allowsHitTesting(false)
        }
        .ignoresSafeArea()
        .onHover { hovering in
            withAnimation(.easeInOut(duration: 0.16)) {
                hoverState.isHovering = hovering
            }
        }
        .overlay {
            if hoverState.isDropTargeted && !note.isFrozen {
                RoundedRectangle(cornerRadius: 10)
                    .stroke(Color.accentColor, style: StrokeStyle(lineWidth: 2.5, dash: [6, 4]))
                    .padding(4)
                    .allowsHitTesting(false)
            }
        }
        .onDrop(of: [UTType.image, UTType.fileURL, UTType.png, UTType.jpeg, UTType.tiff, UTType.heic], isTargeted: $hoverState.isDropTargeted, perform: handleDrop)
        .onPasteCommand(of: [.image, .fileURL], perform: importImages)
        .contextMenu {
            if !note.isFrozen {
                Button("Insert Image…", systemImage: "photo.badge.plus", action: choosePhotos)
                Button("Insert Checklist Item", systemImage: "checklist") {
                    var changed = note
                    let prefix = changed.text.isEmpty || changed.text.hasSuffix("\n") ? "☐ " : "\n☐ "
                    changed.text += prefix
                    store.update(changed)
                }
                Divider()
                Button(note.isCollapsed ? "Expand Note" : "Collapse to Title Bar", systemImage: note.isCollapsed ? "chevron.down" : "chevron.up", action: toggleCollapse)
                Button(note.isPinned ? "Unpin Note" : "Pin Above Other Apps", systemImage: note.isPinned ? "pin.slash" : "pin") {
                    var changed = note; changed.isPinned.toggle(); store.update(changed)
                }
                if !note.imageFilenames.isEmpty {
                    Menu("Photo Size") {
                        Button("Small (40%)") { var c = note; c.imageSizeRatio = 0.40; store.update(c) }
                        Button("Medium (60%)") { var c = note; c.imageSizeRatio = 0.60; store.update(c) }
                        Button("Large (76%)") { var c = note; c.imageSizeRatio = 0.76; store.update(c) }
                        Button("Fit Note (90%)") { var c = note; c.imageSizeRatio = 0.90; store.update(c) }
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
                Button("Freeze Note", systemImage: "snowflake") {
                    var changed = note; changed.isFrozen = true; store.update(changed)
                }
                Button("Duplicate Note", systemImage: "plus.square.on.square", action: duplicateNote)
                Button("Export… (PDF / PNG / JPEG)", systemImage: "square.and.arrow.up", action: exportNote)
                Button("Notes Manager…", systemImage: "sidebar.left", action: openManager)
                Divider()
                if !note.imageFilenames.isEmpty {
                    Button("Remove All Photos", systemImage: "photo.badge.minus") {
                        store.removeAllImages(from: noteID)
                    }
                }
                Button("Move to Trash", role: .destructive, action: trashNote)
            } else {
                Button("Unfreeze Note", systemImage: "lock.open") {
                    var changed = note; changed.isFrozen = false; store.update(changed)
                }
            }
        }
        .background(NoteWindowFreezeBehavior(isFrozen: note.isFrozen))
        .frame(minWidth: note.isCollapsed ? 240 : 290, minHeight: note.isCollapsed ? 38 : 230)
    }

    private var headerBar: some View {
        HStack(spacing: 6) {
            Spacer().frame(width: 62)

            if note.isCollapsed {
                Text(note.title)
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(Color(hex: note.colorHex).opacity(0.9))
                    .lineLimit(1)
            }

            Spacer()
        }
        .frame(height: 30)
        .contentShape(Rectangle())
        .onTapGesture(count: 2) {
            if !note.isFrozen { toggleCollapse() }
        }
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
            return max(max(100, availableHeight - 40), calculated)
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
                    if !note.isFrozen && hoverState.isHovering {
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

// MARK: - Consolidated Export Dialog (PDF / PNG / JPEG)
@MainActor
private final class ExportFormatPickerDelegate: NSObject {
    weak var savePanel: NSSavePanel?
    let baseName: String
    var selectedFormatIndex = 0 // 0: PDF, 1: PNG, 2: JPEG

    init(savePanel: NSSavePanel, baseName: String) {
        self.savePanel = savePanel
        self.baseName = baseName
    }

    @objc func formatChanged(_ sender: NSPopUpButton) {
        selectedFormatIndex = sender.indexOfSelectedItem
        switch selectedFormatIndex {
        case 0:
            savePanel?.allowedContentTypes = [.pdf]
            savePanel?.nameFieldStringValue = "\(baseName).pdf"
        case 1:
            savePanel?.allowedContentTypes = [.png]
            savePanel?.nameFieldStringValue = "\(baseName).png"
        default:
            savePanel?.allowedContentTypes = [.jpeg]
            savePanel?.nameFieldStringValue = "\(baseName).jpg"
        }
    }
}

@MainActor
func exportNoteWithFormatPicker(_ note: FloatNote, window: NSWindow?, store: NoteStore) {
    activateFloatsApp()
    let panel = NSSavePanel()
    let rawTitle = note.title.trimmingCharacters(in: .whitespacesAndNewlines)
    let safeTitle = rawTitle.isEmpty ? "Float Note" : rawTitle.replacingOccurrences(of: "/", with: "-")
    panel.title = "Export Note"
    panel.allowedContentTypes = [.pdf]
    panel.nameFieldStringValue = "\(safeTitle).pdf"

    let accessory = NSView(frame: NSRect(x: 0, y: 0, width: 280, height: 36))
    let label = NSTextField(labelWithString: "Format:")
    label.frame = NSRect(x: 8, y: 8, width: 58, height: 20)
    let popup = NSPopUpButton(frame: NSRect(x: 70, y: 5, width: 200, height: 26), pullsDown: false)
    popup.addItems(withTitles: ["PDF Document (.pdf)", "PNG Image (.png)", "JPEG Image (.jpg)"])

    let delegate = ExportFormatPickerDelegate(savePanel: panel, baseName: safeTitle)
    popup.target = delegate
    popup.action = #selector(ExportFormatPickerDelegate.formatChanged(_:))
    accessory.addSubview(label)
    accessory.addSubview(popup)
    panel.accessoryView = accessory

    guard panel.runModal() == .OK, let url = panel.url else { return }
    switch delegate.selectedFormatIndex {
    case 0:
        writeNotesAsPDF([note], to: url, store: store)
    case 1:
        writeNoteAsImage(note, window: window, to: url, asJPEG: false)
    default:
        writeNoteAsImage(note, window: window, to: url, asJPEG: true)
    }
}

@MainActor
private func writeNoteAsImage(_ note: FloatNote, window: NSWindow?, to url: URL, asJPEG: Bool) {
    let view: NSView
    if let contentView = window?.contentView, !note.isCollapsed {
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
func importJSONBackupPanel(store: NoteStore, onImported: () -> Void) {
    activateFloatsApp()
    let panel = NSOpenPanel()
    panel.title = "Restore JSON Backup"
    panel.prompt = "Choose Backup"
    panel.allowedContentTypes = [.json]
    panel.allowsMultipleSelection = false
    panel.canChooseDirectories = false
    guard panel.runModal() == .OK, let url = panel.url else { return }

    let alert = NSAlert()
    alert.alertStyle = .informational
    alert.messageText = "How would you like to restore this backup?"
    alert.informativeText = "Merge adds backup notes alongside your current notes. Replace overwrites your current active notes."
    alert.addButton(withTitle: "Merge Notes")
    alert.addButton(withTitle: "Replace All Notes")
    alert.addButton(withTitle: "Cancel")
    let choice = alert.runModal()
    guard choice == .alertFirstButtonReturn || choice == .alertSecondButtonReturn else { return }
    let replace = (choice == .alertSecondButtonReturn)

    do {
        let count = try store.importJSONBackup(from: url, replaceExisting: replace)
        onImported()
        let done = NSAlert()
        done.messageText = "Backup Restored"
        done.informativeText = "Restored \(count) note(s) from \(url.lastPathComponent)."
        done.runModal()
    } catch {
        let err = NSAlert()
        err.alertStyle = .warning
        err.messageText = "Could Not Restore Backup"
        err.informativeText = error.localizedDescription
        err.runModal()
    }
}

@MainActor
private func writeNotesAsPDF(_ notes: [FloatNote], to url: URL, store: NoteStore) {
    guard !notes.isEmpty else { return }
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
