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
        if urls.isEmpty, let items = pasteboard.pasteboardItems {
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
}

final class DropAwareTextView: NSTextView {
    var noteIsFrozen = false
    var noteIsPinned = true
    var noteIsCollapsed = false
    var noteHasImages = false
    var noteDockedEdge: NoteDockEdge?
    var timerIsActive = false
    var timerIsPaused = false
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
    var onStartTimer: ((Int) -> Void)?
    var onCustomTimer: (() -> Void)?
    var onToggleTimerPause: (() -> Void)?
    var onStopTimer: (() -> Void)?
    var onDockLeft: (() -> Void)?
    var onDockRight: (() -> Void)?
    var onUndock: (() -> Void)?

    private let filePromiseQueue = OperationQueue()

    private static let inlineCodeRegex = try? NSRegularExpression(pattern: #"`([^`\n]+)`"#)

    func applySmartInlineFormatting(baseFont: NSFont, baseColor: NSColor, isLightPaper: Bool) {
        guard !hasMarkedText(), let storage = textStorage else { return }
        let fullStr = storage.string as NSString
        let fullRange = NSRange(location: 0, length: fullStr.length)
        guard fullRange.length > 0 else { return }

        let savedSelection = selectedRange()
        storage.beginEditing()

        // Reset base attributes cleanly
        storage.setAttributes([
            .font: baseFont,
            .foregroundColor: baseColor
        ], range: fullRange)

        let mutedColor = baseColor.withAlphaComponent(0.45)
        let codeBg = isLightPaper ? NSColor.black.withAlphaComponent(0.08) : NSColor.white.withAlphaComponent(0.14)
        let monoFont = NSFont.monospacedSystemFont(ofSize: max(baseFont.pointSize - 1, 10), weight: .regular)
        let h1Font = NSFont(descriptor: baseFont.fontDescriptor.withSymbolicTraits(.bold), size: baseFont.pointSize + 4) ?? NSFont.boldSystemFont(ofSize: baseFont.pointSize + 4)
        let h2Font = NSFont(descriptor: baseFont.fontDescriptor.withSymbolicTraits(.bold), size: baseFont.pointSize + 2) ?? NSFont.boldSystemFont(ofSize: baseFont.pointSize + 2)
        let boldFont = NSFont(descriptor: baseFont.fontDescriptor.withSymbolicTraits(.bold), size: baseFont.pointSize) ?? NSFont.boldSystemFont(ofSize: baseFont.pointSize)

        // Line-by-line styling (# Headings, - bullets, ☑ checked strikethrough)
        var pos = 0
        while pos < fullStr.length {
            let lineRange = fullStr.lineRange(for: NSRange(location: pos, length: 0))
            let line = fullStr.substring(with: lineRange)
            let trimmed = line.drop(while: { $0 == " " || $0 == "\t" })
            let leadLen = line.count - trimmed.count

            if trimmed.hasPrefix("# ") {
                storage.addAttribute(.font, value: h1Font, range: lineRange)
                let hashRange = NSRange(location: lineRange.location + leadLen, length: min(2, lineRange.length - leadLen))
                storage.addAttribute(.foregroundColor, value: mutedColor, range: hashRange)
            } else if trimmed.hasPrefix("## ") {
                storage.addAttribute(.font, value: h2Font, range: lineRange)
                let hashRange = NSRange(location: lineRange.location + leadLen, length: min(3, lineRange.length - leadLen))
                storage.addAttribute(.foregroundColor, value: mutedColor, range: hashRange)
            } else if trimmed.hasPrefix("☑ ") || trimmed.hasPrefix("- [x] ") || trimmed.hasPrefix("- [X] ") {
                storage.addAttribute(.strikethroughStyle, value: NSUnderlineStyle.single.rawValue, range: lineRange)
                storage.addAttribute(.foregroundColor, value: mutedColor, range: lineRange)
            } else if trimmed.hasPrefix("- ") || trimmed.hasPrefix("• ") {
                let bulletRange = NSRange(location: lineRange.location + leadLen, length: min(2, lineRange.length - leadLen))
                storage.addAttribute(.font, value: boldFont, range: bulletRange)
                storage.addAttribute(.foregroundColor, value: NSColor.systemOrange, range: bulletRange)
            }
            pos = NSMaxRange(lineRange)
        }

        // Inline `code` spans
        if let regex = Self.inlineCodeRegex {
            let matches = regex.matches(in: storage.string, range: fullRange)
            for match in matches {
                storage.addAttribute(.font, value: monoFont, range: match.range)
                storage.addAttribute(.backgroundColor, value: codeBg, range: match.range)
            }
        }

        storage.endEditing()
        let len = (storage.string as NSString).length
        let loc = min(savedSelection.location, len)
        setSelectedRange(NSRange(location: loc, length: min(savedSelection.length, len - loc)))
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        var types: [NSPasteboard.PasteboardType] = [
            .fileURL,
            NSPasteboard.PasteboardType("NSFilenamesPboardType"),
            .tiff, .png,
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

        menu.addItem(NSMenuItem.separator())

        let styleItem = NSMenuItem(title: "Style & Paper", action: nil, keyEquivalent: "")
        styleItem.image = NSImage(systemSymbolName: "paintpalette", accessibilityDescription: "Style")
        let styleMenu = NSMenu()

        let paperMenu = NSMenu()
        for (name, hex) in [
            ("Global Default", nil), ("Yellow", "#FFF4D6"), ("White", "#F7F8FA"),
            ("Blue", "#EAF3FF"), ("Green", "#EAF5EC"), ("Pink", "#FCEAF1"),
            ("Lavender", "#F1ECFA"), ("Dark Glass", "#1F2228")
        ] as [(String, String?)] {
            let item = NSMenuItem(title: name, action: #selector(handlePaperColorMenu(_:)), keyEquivalent: "")
            item.target = self
            item.representedObject = hex ?? ""
            paperMenu.addItem(item)
        }
        let paperRoot = NSMenuItem(title: "Paper Color", action: nil, keyEquivalent: "")
        paperRoot.submenu = paperMenu
        styleMenu.addItem(paperRoot)

        let textColorMenu = NSMenu()
        for (name, hex) in [
            ("Charcoal", "#242424"), ("White", "#FFFFFF"), ("Blue", "#174EA6"),
            ("Red", "#A12622"), ("Green", "#28623A"), ("Purple", "#633B83"), ("Amber", "#B45309")
        ] {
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

        // Focus Timer Submenu
        let timerRoot = NSMenuItem(title: "Focus Timer", action: nil, keyEquivalent: "")
        timerRoot.image = NSImage(systemSymbolName: "timer", accessibilityDescription: "Focus Timer")
        let timerMenu = NSMenu()
        for (title, secs) in [("5 Minutes", 300), ("15 Minutes", 900), ("25 Minutes (Pomodoro)", 1500), ("45 Minutes", 2700)] {
            let item = NSMenuItem(title: title, action: #selector(handleStartTimerMenu(_:)), keyEquivalent: "")
            item.target = self
            item.representedObject = NSNumber(value: secs)
            timerMenu.addItem(item)
        }
        let customTimerItem = NSMenuItem(title: "Custom Timer…", action: #selector(handleCustomTimerMenu(_:)), keyEquivalent: "")
        customTimerItem.target = self
        timerMenu.addItem(customTimerItem)
        if timerIsActive {
            timerMenu.addItem(NSMenuItem.separator())
            let pauseItem = NSMenuItem(title: timerIsPaused ? "Resume Timer" : "Pause Timer", action: #selector(handleToggleTimerPauseMenu(_:)), keyEquivalent: "")
            pauseItem.target = self
            timerMenu.addItem(pauseItem)
            let stopItem = NSMenuItem(title: "Stop Timer", action: #selector(handleStopTimerMenu(_:)), keyEquivalent: "")
            stopItem.target = self
            timerMenu.addItem(stopItem)
        }
        timerRoot.submenu = timerMenu
        menu.addItem(timerRoot)

        // Edge-Docking Peek Submenu
        let dockRoot = NSMenuItem(title: "Edge Peek Dock", action: nil, keyEquivalent: "")
        dockRoot.image = NSImage(systemSymbolName: "rectangle.lefthalf.inset.filled.arrow.left", accessibilityDescription: "Edge Dock")
        let dockMenu = NSMenu()
        let dockL = NSMenuItem(title: "Dock to Left Edge", action: #selector(handleDockLeftMenu(_:)), keyEquivalent: "")
        dockL.target = self; dockL.state = (noteDockedEdge == .left) ? .on : .off
        dockMenu.addItem(dockL)
        let dockR = NSMenuItem(title: "Dock to Right Edge", action: #selector(handleDockRightMenu(_:)), keyEquivalent: "")
        dockR.target = self; dockR.state = (noteDockedEdge == .right) ? .on : .off
        dockMenu.addItem(dockR)
        if noteDockedEdge != nil {
            dockMenu.addItem(NSMenuItem.separator())
            let undock = NSMenuItem(title: "Undock Note", action: #selector(handleUndockMenu(_:)), keyEquivalent: "")
            undock.target = self
            dockMenu.addItem(undock)
        }
        dockRoot.submenu = dockMenu
        menu.addItem(dockRoot)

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

    @objc private func handleInsertImageMenu(_ sender: Any?) { onInsertImageRequested?() }
    @objc private func handlePasteImageMenu(_ sender: Any?) {
        let pb = NSPasteboard.general
        let urls = NoteImageDrop.imageURLs(from: pb)
        if !urls.isEmpty { onImageURLsDropped?(urls); return }
        if let data = NoteImageDrop.imageData(from: pb) { onImageDataDropped?(data) }
    }
    @objc private func handleInsertChecklistMenu(_ sender: Any?) {
        guard !noteIsFrozen else { return }
        let prefix = (string.isEmpty || string.hasSuffix("\n")) ? "☐ " : "\n☐ "
        insertText(prefix, replacementRange: selectedRange())
        onTextMutated?(string)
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
    @objc private func handleStartTimerMenu(_ sender: NSMenuItem) { if let n = sender.representedObject as? NSNumber { onStartTimer?(n.intValue) } }
    @objc private func handleCustomTimerMenu(_ sender: Any?) { onCustomTimer?() }
    @objc private func handleToggleTimerPauseMenu(_ sender: Any?) { onToggleTimerPause?() }
    @objc private func handleStopTimerMenu(_ sender: Any?) { onStopTimer?() }
    @objc private func handleDockLeftMenu(_ sender: Any?) { onDockLeft?() }
    @objc private func handleDockRightMenu(_ sender: Any?) { onDockRight?() }
    @objc private func handleUndockMenu(_ sender: Any?) { onUndock?() }

    override func mouseDown(with event: NSEvent) {
        if !noteIsFrozen && event.clickCount == 1 {
            let point = convert(event.locationInWindow, from: nil)
            let charIndex = characterIndexForInsertion(at: point)
            let ns = string as NSString
            if charIndex < ns.length {
                let lineRange = ns.lineRange(for: NSRange(location: charIndex, length: 0))
                if charIndex - lineRange.location <= 7,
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
        if !urls.isEmpty { onImageURLsDropped?(urls); return }
        if let data = NoteImageDrop.imageData(from: pasteboard) { onImageDataDropped?(data); return }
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
        if canImportImage(from: sender.draggingPasteboard) || hasImageFilePromises(in: sender.draggingPasteboard) { return .copy }
        return super.draggingUpdated(sender)
    }

    override func draggingExited(_ sender: NSDraggingInfo?) {
        onDragHighlightChanged?(false)
        super.draggingExited(sender)
    }

    override func prepareForDragOperation(_ sender: NSDraggingInfo) -> Bool {
        if !noteIsFrozen && (canImportImage(from: sender.draggingPasteboard) || hasImageFilePromises(in: sender.draggingPasteboard)) { return true }
        return super.prepareForDragOperation(sender)
    }

    override func performDragOperation(_ sender: NSDraggingInfo) -> Bool {
        onDragHighlightChanged?(false)
        guard !noteIsFrozen else { return false }
        let pasteboard = sender.draggingPasteboard
        let urls = NoteImageDrop.imageURLs(from: pasteboard)
        if !urls.isEmpty { onImageURLsDropped?(urls); return true }

        if let receivers = pasteboard.readObjects(forClasses: [NSFilePromiseReceiver.self], options: nil) as? [NSFilePromiseReceiver], !receivers.isEmpty {
            let destDir = FileManager.default.temporaryDirectory.appendingPathComponent("Floats-Drop-\(UUID().uuidString)", isDirectory: true)
            try? FileManager.default.createDirectory(at: destDir, withIntermediateDirectories: true)
            for receiver in receivers {
                receiver.receivePromisedFiles(atDestination: destDir, options: [:], operationQueue: filePromiseQueue) { [weak self] fileURL, error in
                    guard error == nil, let data = try? Data(contentsOf: fileURL), NSImage(data: data) != nil else { return }
                    DispatchQueue.main.async { self?.onImageDataDropped?(data) }
                    try? FileManager.default.removeItem(at: fileURL)
                }
            }
            return true
        }
        if let data = NoteImageDrop.imageData(from: pasteboard) { onImageDataDropped?(data); return true }
        return super.performDragOperation(sender)
    }

    private func canImportImage(from pasteboard: NSPasteboard) -> Bool {
        !NoteImageDrop.imageURLs(from: pasteboard).isEmpty || NoteImageDrop.imageData(from: pasteboard) != nil
    }

    private func hasImageFilePromises(in pasteboard: NSPasteboard) -> Bool {
        guard let receivers = pasteboard.readObjects(forClasses: [NSFilePromiseReceiver.self], options: nil) as? [NSFilePromiseReceiver] else { return false }
        return receivers.contains { $0.fileTypes.contains { UTType($0)?.conforms(to: .image) == true } }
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
    let isLightPaper: Bool
    let dockedEdge: NoteDockEdge?
    let timerIsActive: Bool
    let timerIsPaused: Bool
    let enablesOwnScrolling: Bool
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
    let onStartTimer: (Int) -> Void
    let onCustomTimer: () -> Void
    let onToggleTimerPause: () -> Void
    let onStopTimer: () -> Void
    let onDockLeft: () -> Void
    let onDockRight: () -> Void
    let onUndock: () -> Void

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
        textView.textContainerInset = NSSize(width: 8, height: 6)
        textView.drawsBackground = false
        textView.backgroundColor = .clear

        let scrollView = NSScrollView()
        scrollView.drawsBackground = false
        scrollView.contentView.drawsBackground = false
        scrollView.hasVerticalScroller = enablesOwnScrolling
        scrollView.autohidesScrollers = true
        scrollView.hasHorizontalScroller = false
        scrollView.verticalScrollElasticity = enablesOwnScrolling ? .automatic : .none
        scrollView.borderType = .noBorder
        scrollView.documentView = textView
        update(textView, scrollView: scrollView, coordinator: context.coordinator)
        return scrollView
    }

    func updateNSView(_ scrollView: NSScrollView, context: Context) {
        context.coordinator.parent = self
        guard let textView = scrollView.documentView as? DropAwareTextView else { return }
        update(textView, scrollView: scrollView, coordinator: context.coordinator)
    }

    private func update(_ textView: DropAwareTextView, scrollView: NSScrollView, coordinator: Coordinator) {
        scrollView.hasVerticalScroller = enablesOwnScrolling
        scrollView.verticalScrollElasticity = enablesOwnScrolling ? .automatic : .none

        if !textView.hasMarkedText() && textView.string != text {
            let previousSelection = textView.selectedRange()
            textView.string = text
            let len = (text as NSString).length
            let loc = min(previousSelection.location, len)
            let selLen = min(previousSelection.length, len - loc)
            textView.setSelectedRange(NSRange(location: loc, length: selLen))
        }
        textView.noteIsFrozen = isFrozen
        textView.noteIsPinned = isPinned
        textView.noteIsCollapsed = isCollapsed
        textView.noteHasImages = hasImages
        textView.noteDockedEdge = dockedEdge
        textView.timerIsActive = timerIsActive
        textView.timerIsPaused = timerIsPaused
        textView.isEditable = !isFrozen
        textView.isSelectable = true
        let targetFont = NSFont(name: fontName, size: CGFloat(fontSize)) ?? .systemFont(ofSize: CGFloat(fontSize))
        let targetColor = NSColor(hex: textColorHex)
        let styleChanged = (textView.font != targetFont || textView.textColor != targetColor)
        if styleChanged {
            textView.font = targetFont
            textView.textColor = targetColor
            textView.insertionPointColor = targetColor
        }
        if styleChanged || !textView.string.isEmpty {
            textView.applySmartInlineFormatting(baseFont: targetFont, baseColor: targetColor, isLightPaper: isLightPaper)
        }
        textView.onImageURLsDropped = { urls in coordinator.parent.onImageURLsDropped(urls) }
        textView.onImageDataDropped = { data in coordinator.parent.onImageDataDropped(data) }
        textView.onTextMutated = { newText in coordinator.parent.text = newText }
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
        textView.onStartTimer = { s in coordinator.parent.onStartTimer(s) }
        textView.onCustomTimer = { coordinator.parent.onCustomTimer() }
        textView.onToggleTimerPause = { coordinator.parent.onToggleTimerPause() }
        textView.onStopTimer = { coordinator.parent.onStopTimer() }
        textView.onDockLeft = { coordinator.parent.onDockLeft() }
        textView.onDockRight = { coordinator.parent.onDockRight() }
        textView.onUndock = { coordinator.parent.onUndock() }
    }

    final class Coordinator: NSObject, NSTextViewDelegate {
        var parent: NoteTextEditor
        init(_ parent: NoteTextEditor) { self.parent = parent }

        func textDidChange(_ notification: Notification) {
            guard !parent.isFrozen, let textView = notification.object as? DropAwareTextView else { return }
            let font = NSFont(name: parent.fontName, size: CGFloat(parent.fontSize)) ?? .systemFont(ofSize: CGFloat(parent.fontSize))
            let color = NSColor(hex: parent.textColorHex)
            textView.applySmartInlineFormatting(baseFont: font, baseColor: color, isLightPaper: parent.isLightPaper)
            parent.text = textView.string
        }

        func textView(_ textView: NSTextView, clickedOnLink link: Any, at charIndex: Int) -> Bool {
            if let url = link as? URL { NSWorkspace.shared.open(url); return true }
            if let str = link as? String, let url = URL(string: str) { NSWorkspace.shared.open(url); return true }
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
        override func viewDidMoveToWindow() { super.viewDidMoveToWindow(); applyFreezeState() }
        func applyFreezeState() {
            guard let window else { return }
            window.isMovable = !isFrozen
            window.isMovableByWindowBackground = !isFrozen
            if isFrozen { window.styleMask.remove(.resizable) } else { window.styleMask.insert(.resizable) }
            window.standardWindowButton(.closeButton)?.isEnabled = !isFrozen
        }
        override func hitTest(_ point: NSPoint) -> NSView? { nil }
    }
}

@MainActor
final class NoteTimerState: ObservableObject {
    @Published var totalSeconds: Int = 0
    @Published var remainingSeconds: Int = 0
    @Published var isRunning: Bool = false
    @Published var isPaused: Bool = false
    @Published var isFinished: Bool = false
    @Published var glowBright: Bool = false

    private var ticker: Timer?
    private var pulseTicker: Timer?

    var isActive: Bool { isRunning || isPaused || isFinished }
    var progress: Double {
        guard totalSeconds > 0 else { return 0 }
        return Double(remainingSeconds) / Double(totalSeconds)
    }
    var formattedRemaining: String {
        let mins = remainingSeconds / 60
        let secs = remainingSeconds % 60
        return String(format: "%02d:%02d", mins, secs)
    }

    func start(seconds: Int) {
        stop()
        guard seconds > 0 else { return }
        totalSeconds = seconds
        remainingSeconds = seconds
        isRunning = true
        isPaused = false
        isFinished = false
        startTicker()
    }

    func togglePause() {
        guard isRunning || isPaused else { return }
        if isPaused {
            isPaused = false
            isRunning = true
            startTicker()
        } else {
            isPaused = true
            isRunning = false
            ticker?.invalidate()
            ticker = nil
        }
    }

    func stop() {
        ticker?.invalidate()
        ticker = nil
        pulseTicker?.invalidate()
        pulseTicker = nil
        totalSeconds = 0
        remainingSeconds = 0
        isRunning = false
        isPaused = false
        isFinished = false
        glowBright = false
    }

    func dismissGlow() {
        stop()
    }

    private func startTicker() {
        ticker?.invalidate()
        ticker = Timer.scheduledTimer(withTimeInterval: 1.0, repeats: true) { [weak self] _ in
            Task { @MainActor in
                guard let self, self.isRunning else { return }
                if self.remainingSeconds > 1 {
                    self.remainingSeconds -= 1
                } else {
                    self.remainingSeconds = 0
                    self.isRunning = false
                    self.isFinished = true
                    self.ticker?.invalidate()
                    self.ticker = nil
                    NSSound(named: NSSound.Name("Glass"))?.play()
                    self.startGlowPulse()
                }
            }
        }
    }

    private func startGlowPulse() {
        pulseTicker?.invalidate()
        glowBright = true
        pulseTicker = Timer.scheduledTimer(withTimeInterval: 0.75, repeats: true) { [weak self] _ in
            Task { @MainActor in
                guard let self, self.isFinished else { return }
                withAnimation(.easeInOut(duration: 0.70)) {
                    self.glowBright.toggle()
                }
            }
        }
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
    @StateObject private var timerState = NoteTimerState()
    let noteID: UUID
    let trashNote: () -> Void
    let duplicateNote: () -> Void
    let toggleCollapse: () -> Void
    let dockNote: (NoteDockEdge) -> Void
    let undockNote: () -> Void
    let onPeekHoverChanged: (Bool) -> Void
    let openManager: () -> Void
    let exportNote: () -> Void

    @AppStorage("Floats.translucentNotes") private var translucentNotes = true
    @AppStorage("Floats.noteOpacity") private var noteOpacity = 0.94
    @AppStorage("Floats.noteBackgroundHex") private var noteBackgroundHex = "#FFF4D6"
    @AppStorage("Floats.noteCornerRadius") private var noteCornerRadius = 16.0

    private var note: FloatNote { store.note(id: noteID) ?? FloatNote(id: noteID) }
    private var activeBgHex: String { note.backgroundHex ?? noteBackgroundHex }
    private var isLightPaper: Bool { NSColor.isLightHex(activeBgHex) }
    private var effectiveTextHex: String {
        let inkIsLight = NSColor.isLightHex(note.colorHex)
        if !isLightPaper && !inkIsLight { return "#F5F6F8" }
        if isLightPaper && inkIsLight { return "#242424" }
        return note.colorHex
    }
    private var adaptiveMutedColor: Color { isLightPaper ? Color.black.opacity(0.42) : Color.white.opacity(0.52) }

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
            headerBar

            if !note.isCollapsed {
                if note.imageFilenames.isEmpty {
                    // Ultra-fast zero-overhead path: native NSScrollView handles scrolling directly (no per-keystroke CoreText height recalculation!)
                    ZStack(alignment: .topLeading) {
                        editorView(enablesOwnScrolling: true)
                        if note.text.isEmpty {
                            Text(note.isFrozen ? "Frozen — right-click to unfreeze" : "Write a note…")
                                .font(.custom(note.fontName, size: note.fontSize))
                                .foregroundStyle(adaptiveMutedColor)
                                .padding(.horizontal, 12)
                                .padding(.top, 6)
                                .allowsHitTesting(false)
                        }
                    }
                    .padding(.horizontal, 6)
                    .padding(.bottom, 8)
                } else {
                    GeometryReader { viewport in
                        let contentWidth = max(viewport.size.width - 16, 80)
                        let imageMaxHeight = max(viewport.size.height * CGFloat(note.imageSizeRatio), 60)

                        ScrollView(.vertical, showsIndicators: true) {
                            VStack(alignment: .leading, spacing: 6) {
                                ForEach(note.imageFilenames, id: \.self) { filename in
                                    imageCard(filename, maxWidth: contentWidth, maxHeight: imageMaxHeight)
                                }

                                ZStack(alignment: .topLeading) {
                                    editorView(enablesOwnScrolling: false)
                                    if note.text.isEmpty {
                                        Text(note.isFrozen ? "Frozen — right-click to unfreeze" : "Write a note…")
                                            .font(.custom(note.fontName, size: note.fontSize))
                                            .foregroundStyle(adaptiveMutedColor)
                                            .padding(.horizontal, 12)
                                            .padding(.top, 6)
                                            .allowsHitTesting(false)
                                    }
                                }
                                .frame(height: editorHeight(width: contentWidth))
                            }
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .padding(.horizontal, 8)
                            .padding(.bottom, 8)
                        }
                    }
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
                // Subtle tactile top paper sheen
                RoundedRectangle(cornerRadius: noteCornerRadius, style: .continuous)
                    .fill(
                        LinearGradient(
                            colors: [Color.white.opacity(isLightPaper ? 0.20 : 0.06), Color.clear],
                            startPoint: .top,
                            endPoint: .center
                        )
                    )
            }
            .ignoresSafeArea()
        }
        .clipShape(RoundedRectangle(cornerRadius: noteCornerRadius, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: noteCornerRadius, style: .continuous)
                .stroke(isLightPaper ? Color.black.opacity(0.14) : Color.white.opacity(0.16), lineWidth: 0.75)
                .allowsHitTesting(false)
        }
        .overlay {
            if timerState.isFinished {
                RoundedRectangle(cornerRadius: noteCornerRadius, style: .continuous)
                    .stroke(
                        LinearGradient(
                            colors: [Color(hex: "#FBBF24"), Color(hex: "#F97316"), Color(hex: "#FB7185")],
                            startPoint: .topLeading,
                            endPoint: .bottomTrailing
                        ),
                        lineWidth: timerState.glowBright ? 3.8 : 2.0
                    )
                    .shadow(color: Color(hex: "#F59E0B").opacity(timerState.glowBright ? 0.95 : 0.35), radius: timerState.glowBright ? 16 : 6)
                    .allowsHitTesting(false)
            }
        }
        .overlay {
            if hoverState.isDropTargeted && !note.isFrozen {
                RoundedRectangle(cornerRadius: noteCornerRadius, style: .continuous)
                    .stroke(Color.accentColor, style: StrokeStyle(lineWidth: 2.5, dash: [6, 4]))
                    .padding(4)
                    .allowsHitTesting(false)
            }
        }
        .ignoresSafeArea()
        .onHover { hovering in
            hoverState.isHovering = hovering
            onPeekHoverChanged(hovering)
        }
        .onDrop(of: [UTType.image, UTType.fileURL, UTType.png, UTType.jpeg, UTType.tiff, UTType.heic], isTargeted: $hoverState.isDropTargeted, perform: handleDrop)
        .onPasteCommand(of: [.image, .fileURL], perform: importImages)
        .contextMenu {
            if !note.isFrozen {
                Button("Insert Image…", systemImage: "photo.badge.plus", action: choosePhotos)
                Button("Insert Checklist Item", systemImage: "checklist") {
                    var changed = note
                    changed.text += (changed.text.isEmpty || changed.text.hasSuffix("\n")) ? "☐ " : "\n☐ "
                    store.update(changed)
                }
                Divider()
                Button(note.isCollapsed ? "Expand Note" : "Collapse to Title Bar", systemImage: note.isCollapsed ? "chevron.down" : "chevron.up", action: toggleCollapse)
                Button(note.isPinned ? "Unpin Note" : "Pin Above Other Apps", systemImage: note.isPinned ? "pin.slash" : "pin") {
                    var changed = note; changed.isPinned.toggle(); store.update(changed)
                }
                Menu("Style & Paper") {
                    Menu("Paper Color") {
                        ForEach(paperColors, id: \.0) { p in
                            Button(p.0) {
                                var c = note; c.backgroundHex = p.1
                                if p.1 == "#1F2228" && c.colorHex == "#242424" { c.colorHex = "#F5F6F8" }
                                store.update(c)
                            }
                        }
                    }
                    Menu("Text Color") {
                        ForEach(colors, id: \.0) { c in
                            Button(c.0) { var changed = note; changed.colorHex = c.1; store.update(changed) }
                        }
                    }
                    Menu("Font") {
                        ForEach(fonts, id: \.self) { f in
                            Button(f) { var changed = note; changed.fontName = f; store.update(changed) }
                        }
                    }
                    Menu("Font Size") {
                        ForEach(sizes, id: \.self) { s in
                            Button("\(Int(s)) pt") { var changed = note; changed.fontSize = s; store.update(changed) }
                        }
                    }
                }
                Divider()
                Button("Freeze Note", systemImage: "snowflake") { var c = note; c.isFrozen = true; store.update(c) }
                Button("Duplicate Note", systemImage: "plus.square.on.square", action: duplicateNote)
                Button("Export… (PDF / PNG / JPEG)", systemImage: "square.and.arrow.up", action: exportNote)
                Button("Notes Manager…", systemImage: "sidebar.left", action: openManager)
                Divider()
                if !note.imageFilenames.isEmpty {
                    Button("Remove All Photos", systemImage: "photo.badge.minus") { store.removeAllImages(from: noteID) }
                }
                Button("Move to Trash", role: .destructive, action: trashNote)
            } else {
                Button("Unfreeze Note", systemImage: "lock.open") { var c = note; c.isFrozen = false; store.update(c) }
            }
        }
        .background(NoteWindowFreezeBehavior(isFrozen: note.isFrozen))
        .frame(minWidth: 150, minHeight: note.isCollapsed ? 36 : 84)
    }

    private func editorView(enablesOwnScrolling: Bool) -> some View {
        NoteTextEditor(
            text: Binding(
                get: { note.text },
                set: { var changed = note; changed.text = $0; store.update(changed, debounce: true) }
            ),
            fontName: note.fontName,
            fontSize: note.fontSize,
            textColorHex: effectiveTextHex,
            isFrozen: note.isFrozen,
            isPinned: note.isPinned,
            isCollapsed: note.isCollapsed,
            hasImages: !note.imageFilenames.isEmpty,
            isLightPaper: isLightPaper,
            dockedEdge: note.dockedEdge,
            timerIsActive: timerState.isActive,
            timerIsPaused: timerState.isPaused,
            enablesOwnScrolling: enablesOwnScrolling,
            onImageURLsDropped: importImageURLs,
            onImageDataDropped: importImageData,
            onInsertImageRequested: choosePhotos,
            onDragHighlightChanged: { highlighted in
                withAnimation(.easeInOut(duration: 0.12)) { hoverState.isDropTargeted = highlighted }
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
            onSetPhotoSize: { r in var c = note; c.imageSizeRatio = r; store.update(c) },
            onStartTimer: { secs in timerState.start(seconds: secs) },
            onCustomTimer: promptCustomTimer,
            onToggleTimerPause: { timerState.togglePause() },
            onStopTimer: { timerState.stop() },
            onDockLeft: { dockNote(.left) },
            onDockRight: { dockNote(.right) },
            onUndock: undockNote
        )
    }

    private var headerBar: some View {
        VStack(spacing: 0) {
            if timerState.isActive {
                GeometryReader { geo in
                    ZStack(alignment: .leading) {
                        Rectangle().fill(Color.primary.opacity(0.08))
                        Rectangle()
                            .fill(
                                LinearGradient(
                                    colors: timerState.isFinished
                                        ? [Color(hex: "#FBBF24"), Color(hex: "#FB7185")]
                                        : [Color(hex: "#38BDF8"), Color(hex: "#F59E0B")],
                                    startPoint: .leading,
                                    endPoint: .trailing
                                )
                            )
                            .frame(width: timerState.isFinished ? geo.size.width : max(geo.size.width * timerState.progress, 0))
                            .shadow(color: Color(hex: "#F59E0B").opacity(0.75), radius: 5)
                            .animation(.linear(duration: 0.9), value: timerState.remainingSeconds)
                    }
                }
                .frame(height: 3)
            }

            HStack(spacing: 6) {
                Spacer().frame(width: 62)
                if note.isCollapsed {
                    Text(note.title)
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(Color(hex: effectiveTextHex).opacity(0.9))
                        .lineLimit(1)
                }
                Spacer()

                if timerState.isFinished {
                    Button {
                        timerState.dismissGlow()
                    } label: {
                        HStack(spacing: 4) {
                            Image(systemName: "bell.fill").font(.system(size: 9))
                            Text("Time's Up").font(.system(size: 10, weight: .bold))
                        }
                        .foregroundStyle(.white)
                        .padding(.horizontal, 8)
                        .padding(.vertical, 3)
                        .background(Capsule().fill(Color(hex: "#F97316")))
                        .shadow(color: Color(hex: "#F59E0B").opacity(0.8), radius: 6)
                    }
                    .buttonStyle(.plain)
                    .padding(.trailing, 10)
                } else if timerState.isRunning || timerState.isPaused {
                    Button {
                        timerState.togglePause()
                    } label: {
                        HStack(spacing: 4) {
                            Image(systemName: timerState.isPaused ? "play.fill" : "timer")
                                .font(.system(size: 9))
                            Text(timerState.formattedRemaining)
                                .font(.system(size: 10, weight: .semibold, design: .monospaced))
                        }
                        .foregroundStyle(Color(hex: effectiveTextHex).opacity(0.85))
                        .padding(.horizontal, 7)
                        .padding(.vertical, 2)
                        .background(Capsule().fill(isLightPaper ? Color.black.opacity(0.08) : Color.white.opacity(0.14)))
                    }
                    .buttonStyle(.plain)
                    .help(timerState.isPaused ? "Click to resume timer" : "Click to pause timer")
                    .padding(.trailing, 10)
                }
            }
            .frame(height: 28)
        }
        .contentShape(Rectangle())
        .onTapGesture(count: 2) {
            if !note.isFrozen { toggleCollapse() }
        }
    }

    private func editorHeight(width: CGFloat) -> CGFloat {
        let font = NSFont(name: note.fontName, size: CGFloat(note.fontSize)) ?? .systemFont(ofSize: CGFloat(note.fontSize))
        let sample = note.text.isEmpty ? " " : note.text + "\n"
        let attrString = NSAttributedString(string: sample, attributes: [.font: font])
        let framesetter = CTFramesetterCreateWithAttributedString(attrString as CFAttributedString)
        let fitSize = CTFramesetterSuggestFrameSizeWithConstraints(framesetter, CFRangeMake(0, 0), nil, CGSize(width: max(width - 16, 80), height: .greatestFiniteMagnitude), nil)
        return max(64, ceil(fitSize.height) + 24)
    }

    @ViewBuilder
    private func imageCard(_ filename: String, maxWidth: CGFloat, maxHeight: CGFloat) -> some View {
        if let image = store.image(for: filename) {
            Image(nsImage: image)
                .resizable()
                .scaledToFit()
                .frame(maxWidth: maxWidth, maxHeight: maxHeight)
                .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                .frame(maxWidth: .infinity)
                .overlay(alignment: .topTrailing) {
                    if !note.isFrozen && hoverState.isHovering {
                        Button { store.removeImage(filename, from: noteID) } label: {
                            Image(systemName: "xmark")
                                .font(.caption.weight(.bold))
                                .padding(7)
                                .background(.regularMaterial, in: Circle())
                        }
                        .buttonStyle(.plain)
                        .padding(8)
                    }
                }
        }
    }

    @MainActor
    private func promptCustomTimer() {
        activateFloatsApp()
        let alert = NSAlert()
        alert.messageText = "Start Focus Timer"
        alert.informativeText = "Enter minutes (e.g. 10) or seconds with 's' (e.g. 15s):"
        let field = NSTextField(frame: NSRect(x: 0, y: 0, width: 180, height: 24))
        field.stringValue = "10"
        alert.accessoryView = field
        alert.addButton(withTitle: "Start")
        alert.addButton(withTitle: "Cancel")
        guard alert.runModal() == .alertFirstButtonReturn else { return }
        let raw = field.stringValue.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        if raw.hasSuffix("s"), let s = Int(raw.dropLast()), s > 0 {
            timerState.start(seconds: s)
        } else if let mins = Int(raw), mins > 0 {
            timerState.start(seconds: mins * 60)
        }
    }

    @MainActor
    private func choosePhotos() {
        guard !note.isFrozen else { return }
        activateFloatsApp()
        let panel = NSOpenPanel()
        panel.title = "Insert Image into Note"
        panel.prompt = "Insert Image"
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
                provider.loadFileRepresentation(forTypeIdentifier: fileURLType) { url, _ in
                    if let url, let data = try? Data(contentsOf: url), NSImage(data: data) != nil {
                        Task { @MainActor in _ = noteStore.attachImageData(data, to: targetNoteID) }
                        return
                    }
                    provider.loadItem(forTypeIdentifier: fileURLType, options: nil) { item, _ in
                        guard let url = NoteImageDrop.fileURL(from: item) else { return }
                        let hasAccess = url.startAccessingSecurityScopedResource()
                        defer { if hasAccess { url.stopAccessingSecurityScopedResource() } }
                        guard let data = try? Data(contentsOf: url), NSImage(data: data) != nil else { return }
                        Task { @MainActor in _ = noteStore.attachImageData(data, to: targetNoteID) }
                    }
                }
                continue
            }
            if let concreteImageType = provider.registeredTypeIdentifiers.first(where: { UTType($0)?.conforms(to: .image) == true }) {
                provider.loadDataRepresentation(forTypeIdentifier: concreteImageType) { data, _ in
                    guard let data, NSImage(data: data) != nil else { return }
                    Task { @MainActor in _ = noteStore.attachImageData(data, to: targetNoteID) }
                }
            }
        }
    }
}

// MARK: - Consolidated Export Dialog (PDF / PNG / JPEG) & JSON Backup
@MainActor
private final class ExportFormatPickerDelegate: NSObject {
    weak var savePanel: NSSavePanel?
    let baseName: String
    var selectedFormatIndex = 0
    init(savePanel: NSSavePanel, baseName: String) { self.savePanel = savePanel; self.baseName = baseName }

    @objc func formatChanged(_ sender: NSPopUpButton) {
        selectedFormatIndex = sender.indexOfSelectedItem
        switch selectedFormatIndex {
        case 0: savePanel?.allowedContentTypes = [.pdf]; savePanel?.nameFieldStringValue = "\(baseName).pdf"
        case 1: savePanel?.allowedContentTypes = [.png]; savePanel?.nameFieldStringValue = "\(baseName).png"
        default: savePanel?.allowedContentTypes = [.jpeg]; savePanel?.nameFieldStringValue = "\(baseName).jpg"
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
    case 0: writeNotesAsPDF([note], to: url, store: store)
    case 1: writeNoteAsImage(note, window: window, to: url, asJPEG: false)
    default: writeNoteAsImage(note, window: window, to: url, asJPEG: true)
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
    let data = asJPEG
        ? rep.representation(using: .jpeg, properties: [.compressionFactor: 0.90])
        : rep.representation(using: .png, properties: [:])
    guard let data else { return }
    try? data.write(to: url, options: .atomic)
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
    try? store.exportJSONBackup(to: url)
}

@MainActor
func importJSONBackupPanel(store: NoteStore, onImported: () -> Void) {
    activateFloatsApp()
    let panel = NSOpenPanel()
    panel.title = "Restore JSON Backup"
    panel.prompt = "Choose Backup"
    panel.allowedContentTypes = [.json]
    panel.allowsMultipleSelection = false
    guard panel.runModal() == .OK, let url = panel.url else { return }

    let alert = NSAlert()
    alert.messageText = "How would you like to restore this backup?"
    alert.informativeText = "Merge adds backup notes alongside your current notes. Replace overwrites active notes."
    alert.addButton(withTitle: "Merge Notes")
    alert.addButton(withTitle: "Replace All Notes")
    alert.addButton(withTitle: "Cancel")
    let choice = alert.runModal()
    guard choice == .alertFirstButtonReturn || choice == .alertSecondButtonReturn else { return }
    if let count = try? store.importJSONBackup(from: url, replaceExisting: choice == .alertSecondButtonReturn) {
        onImported()
        let done = NSAlert()
        done.messageText = "Backup Restored"
        done.informativeText = "Restored \(count) note(s)."
        done.runModal()
    }
}

@MainActor
private func writeNotesAsPDF(_ notes: [FloatNote], to url: URL, store: NoteStore) {
    guard !notes.isEmpty else { return }
    let document = PDFDocument()
    let pageWidth: CGFloat = 612, pageHeight: CGFloat = 792, marginX: CGFloat = 42, marginY: CGFloat = 48
    let contentWidth = pageWidth - marginX * 2, contentHeight = pageHeight - marginY * 2

    for note in notes {
        if !note.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            let font = NSFont(name: note.fontName, size: CGFloat(note.fontSize)) ?? .systemFont(ofSize: CGFloat(note.fontSize))
            let textStorage = NSTextStorage(string: note.text, attributes: [.font: font, .foregroundColor: NSColor(hex: note.colorHex)])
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
                        NSGraphicsContext.saveGraphicsState()
                        NSGraphicsContext.current = NSGraphicsContext(cgContext: pdfCtx, flipped: false)
                        pdfCtx.saveGState()
                        pdfCtx.translateBy(x: marginX, y: pageHeight - marginY)
                        pdfCtx.scaleBy(x: 1.0, y: -1.0)
                        layoutManager.drawGlyphs(forGlyphRange: glyphRange, at: .zero)
                        pdfCtx.restoreGState()
                        NSGraphicsContext.restoreGraphicsState()
                        pdfCtx.endPage()
                        pdfCtx.closePDF()
                        if let page = PDFDocument(data: pageData as Data)?.page(at: 0) {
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
            if let image = store.image(for: filename), let page = PDFPage(image: image) {
                document.insert(page, at: document.pageCount)
            }
        }
    }
    try? FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
    _ = document.write(to: url)
}
