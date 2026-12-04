import AppKit
import Foundation
import SwiftUI

enum NoteDockEdge: String, Codable, Equatable {
    case left
    case right
}

struct NoteWindowFrame: Codable, Equatable {
    var x: Double
    var y: Double
    var width: Double
    var height: Double

    var nsRect: NSRect {
        NSRect(x: x, y: y, width: width, height: height)
    }

    init(x: Double, y: Double, width: Double, height: Double) {
        self.x = x
        self.y = y
        self.width = width
        self.height = height
    }

    init(rect: NSRect) {
        self.x = rect.origin.x
        self.y = rect.origin.y
        self.width = rect.size.width
        self.height = rect.size.height
    }
}

struct FloatNote: Codable, Identifiable, Equatable {
    var id: UUID
    var text: String
    var fontName: String
    var fontSize: Double
    var colorHex: String
    var backgroundHex: String?
    var imageFilenames: [String]
    var imageSizeRatio: Double
    var isFrozen: Bool
    var isPinned: Bool
    var isCollapsed: Bool
    var windowFrame: NoteWindowFrame?
    var dockedEdge: NoteDockEdge?
    var deletedAt: Date?
    var createdAt: Date
    var updatedAt: Date

    init(
        id: UUID = UUID(),
        text: String = "",
        fontName: String = "Avenir Next",
        fontSize: Double = 16,
        colorHex: String = "#242424",
        backgroundHex: String? = nil,
        imageFilenames: [String] = [],
        imageSizeRatio: Double = 0.72,
        isFrozen: Bool = false,
        isPinned: Bool = true,
        isCollapsed: Bool = false,
        windowFrame: NoteWindowFrame? = nil,
        dockedEdge: NoteDockEdge? = nil,
        deletedAt: Date? = nil,
        createdAt: Date = Date(),
        updatedAt: Date = Date()
    ) {
        self.id = id
        self.text = text
        self.fontName = fontName
        self.fontSize = min(max(fontSize, 10), 36)
        self.colorHex = colorHex
        self.backgroundHex = backgroundHex
        self.imageFilenames = imageFilenames
        self.imageSizeRatio = min(max(imageSizeRatio, 0.35), 1.0)
        self.isFrozen = isFrozen
        self.isPinned = isPinned
        self.isCollapsed = isCollapsed
        self.windowFrame = windowFrame
        self.dockedEdge = dockedEdge
        self.deletedAt = deletedAt
        self.createdAt = createdAt
        self.updatedAt = updatedAt
    }

    private enum CodingKeys: String, CodingKey {
        case id, text, textBelowPhotos, fontName, fontSize, colorHex, backgroundHex
        case imageFilenames, imageSizeRatio, isFrozen, isPinned, isCollapsed
        case windowFrame, dockedEdge, deletedAt, createdAt, updatedAt
    }

    init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        id = try values.decode(UUID.self, forKey: .id)
        let mainText = try values.decodeIfPresent(String.self, forKey: .text) ?? ""
        let belowText = try values.decodeIfPresent(String.self, forKey: .textBelowPhotos) ?? ""
        text = !belowText.isEmpty ? (mainText.isEmpty ? belowText : "\(mainText)\n\n\(belowText)") : mainText
        fontName = try values.decodeIfPresent(String.self, forKey: .fontName) ?? "Avenir Next"
        let rawSize = try values.decodeIfPresent(Double.self, forKey: .fontSize) ?? 16
        fontSize = rawSize.isFinite ? min(max(rawSize, 10), 36) : 16
        colorHex = try values.decodeIfPresent(String.self, forKey: .colorHex) ?? "#242424"
        backgroundHex = try values.decodeIfPresent(String.self, forKey: .backgroundHex)
        imageFilenames = try values.decodeIfPresent([String].self, forKey: .imageFilenames) ?? []
        let rawRatio = try values.decodeIfPresent(Double.self, forKey: .imageSizeRatio) ?? 0.72
        imageSizeRatio = rawRatio.isFinite ? min(max(rawRatio, 0.35), 1.0) : 0.72
        isFrozen = try values.decodeIfPresent(Bool.self, forKey: .isFrozen) ?? false
        isPinned = try values.decodeIfPresent(Bool.self, forKey: .isPinned) ?? true
        isCollapsed = try values.decodeIfPresent(Bool.self, forKey: .isCollapsed) ?? false
        windowFrame = try values.decodeIfPresent(NoteWindowFrame.self, forKey: .windowFrame)
        dockedEdge = try values.decodeIfPresent(NoteDockEdge.self, forKey: .dockedEdge)
        deletedAt = try values.decodeIfPresent(Date.self, forKey: .deletedAt)
        createdAt = try values.decodeIfPresent(Date.self, forKey: .createdAt) ?? Date()
        updatedAt = try values.decodeIfPresent(Date.self, forKey: .updatedAt) ?? createdAt
    }

    func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(id, forKey: .id)
        try container.encode(text, forKey: .text)
        try container.encode(fontName, forKey: .fontName)
        try container.encode(fontSize, forKey: .fontSize)
        try container.encode(colorHex, forKey: .colorHex)
        try container.encodeIfPresent(backgroundHex, forKey: .backgroundHex)
        try container.encode(imageFilenames, forKey: .imageFilenames)
        try container.encode(imageSizeRatio, forKey: .imageSizeRatio)
        try container.encode(isFrozen, forKey: .isFrozen)
        try container.encode(isPinned, forKey: .isPinned)
        try container.encode(isCollapsed, forKey: .isCollapsed)
        try container.encodeIfPresent(windowFrame, forKey: .windowFrame)
        try container.encodeIfPresent(dockedEdge, forKey: .dockedEdge)
        try container.encodeIfPresent(deletedAt, forKey: .deletedAt)
        try container.encode(createdAt, forKey: .createdAt)
        try container.encode(updatedAt, forKey: .updatedAt)
    }

    var title: String {
        let firstLine = text.components(separatedBy: .newlines).first?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        if !firstLine.isEmpty { return String(firstLine.prefix(48)) }
        if !imageFilenames.isEmpty { return "Photo Note" }
        return "New Note"
    }

    var tags: [String] {
        var found: [String] = []
        guard let regex = Self.tagRegex else { return [] }
        let nsText = text as NSString
        let matches = regex.matches(in: text, range: NSRange(location: 0, length: nsText.length))
        for match in matches where match.numberOfRanges > 1 {
            let tag = nsText.substring(with: match.range(at: 1)).lowercased()
            if !found.contains(tag) { found.append(tag) }
        }
        return found
    }

    private static let tagRegex = try? NSRegularExpression(pattern: #"(?:^|\s)(#[A-Za-z0-9_-]{2,24})"#)
}

enum NoteChecklist {
    static func toggleCheckbox(in text: String, atCharacterIndex index: Int) -> String? {
        let ns = text as NSString
        guard index >= 0 && index <= ns.length else { return nil }
        let lineRange = ns.lineRange(for: NSRange(location: min(index, max(ns.length - 1, 0)), length: 0))
        let line = ns.substring(with: lineRange)

        let pairs: [(String, String)] = [
            ("☐ ", "☑ "), ("☑ ", "☐ "),
            ("- [ ] ", "- [x] "), ("- [x] ", "- [ ] "), ("- [X] ", "- [ ] "),
            ("[ ] ", "[x] "), ("[x] ", "[ ] "), ("[X] ", "[ ] ")
        ]

        let trimmedLeadingCount = line.prefix(while: { $0 == " " || $0 == "\t" }).count
        let contentStart = line.index(line.startIndex, offsetBy: trimmedLeadingCount)
        let rest = String(line[contentStart...])

        for (from, to) in pairs {
            if rest.hasPrefix(from) {
                let prefix = String(line[..<contentStart])
                let updatedLine = prefix + to + rest.dropFirst(from.count)
                return ns.replacingCharacters(in: lineRange, with: updatedLine)
            }
        }
        return nil
    }

    static func continuationPrefix(forLine line: String) -> String? {
        let leading = String(line.prefix(while: { $0 == " " || $0 == "\t" }))
        let rest = line.dropFirst(leading.count)
        if rest.hasPrefix("☐ ") || rest.hasPrefix("☑ ") { return leading + "☐ " }
        if rest.hasPrefix("- [ ] ") || rest.hasPrefix("- [x] ") || rest.hasPrefix("- [X] ") { return leading + "- [ ] " }
        if rest.hasPrefix("[ ] ") || rest.hasPrefix("[x] ") || rest.hasPrefix("[X] ") { return leading + "[ ] " }
        return nil
    }
}

struct FloatsBackupArchive: Codable {
    let schemaVersion: Int
    let exportedAt: Date
    let appVersion: String
    let notes: [FloatNote]
}

@MainActor
final class NoteStore: ObservableObject {
    @Published private(set) var notes: [FloatNote] = []
    @Published private(set) var trashedNotes: [FloatNote] = []

    private let fileURL: URL
    private let trashFileURL: URL
    private let imageDirectory: URL
    private let preferences: UserDefaults
    private let imageCache = NSCache<NSString, NSImage>()
    private let ioQueue = DispatchQueue(label: "floats.storage.io", qos: .utility)
    private var pendingSaveWorkItem: DispatchWorkItem?
    private var hasUnsavedChanges = false

    init(storageURL: URL? = nil, preferences: UserDefaults = .standard) {
        self.preferences = preferences
        imageCache.countLimit = 48
        imageCache.totalCostLimit = 64 * 1024 * 1024

        if let storageURL {
            fileURL = storageURL
            trashFileURL = storageURL.deletingLastPathComponent().appendingPathComponent("trash.json")
            imageDirectory = storageURL.deletingLastPathComponent().appendingPathComponent("Floats-Images", isDirectory: true)
            try? FileManager.default.createDirectory(at: imageDirectory, withIntermediateDirectories: true)
            load()
            return
        }
        let support = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first!
        let folder = support.appendingPathComponent("Floats", isDirectory: true)
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        fileURL = folder.appendingPathComponent("notes.json")
        trashFileURL = folder.appendingPathComponent("trash.json")
        imageDirectory = folder.appendingPathComponent("Images", isDirectory: true)
        try? FileManager.default.createDirectory(at: imageDirectory, withIntermediateDirectories: true)
        load()
    }

    func note(id: UUID) -> FloatNote? {
        notes.first { $0.id == id }
    }

    var allTags: [String] {
        var set = Set<String>()
        for n in notes {
            for t in n.tags { set.insert(t) }
        }
        return set.sorted()
    }

    @discardableResult
    func addNote() -> UUID {
        let keepOnTop = (preferences.object(forKey: "Floats.keepNotesOnTop") as? Bool) ?? true
        let note = FloatNote(
            fontName: preferences.string(forKey: "Floats.defaultFont") ?? "Avenir Next",
            fontSize: preferences.object(forKey: "Floats.defaultFontSize") as? Double ?? 16,
            colorHex: preferences.string(forKey: "Floats.defaultTextColor") ?? "#242424",
            isPinned: keepOnTop
        )
        notes.insert(note, at: 0)
        saveAsync()
        return note.id
    }

    func update(_ updated: FloatNote, debounce: Bool = false) {
        guard let index = notes.firstIndex(where: { $0.id == updated.id }) else { return }
        let current = notes[index]
        if current.isFrozen {
            var onlyUnfreeze = current
            onlyUnfreeze.isFrozen = false
            onlyUnfreeze.updatedAt = updated.updatedAt
            guard updated == onlyUnfreeze else { return }
        }
        var candidate = updated
        candidate.fontSize = candidate.fontSize.isFinite ? min(max(candidate.fontSize, 10), 36) : 16
        candidate.imageSizeRatio = candidate.imageSizeRatio.isFinite ? min(max(candidate.imageSizeRatio, 0.35), 1.0) : 0.72
        guard current != candidate else { return }
        candidate.updatedAt = Date()
        notes[index] = candidate
        if debounce {
            scheduleSave()
        } else {
            saveAsync()
        }
    }

    func updateWindowFrame(id: UUID, frame: NoteWindowFrame) {
        guard let index = notes.firstIndex(where: { $0.id == id }) else { return }
        if notes[index].windowFrame == frame { return }
        notes[index].windowFrame = frame
        scheduleSave()
    }

    func setDockedEdge(id: UUID, edge: NoteDockEdge?) {
        guard let index = notes.firstIndex(where: { $0.id == id }) else { return }
        if notes[index].dockedEdge == edge { return }
        notes[index].dockedEdge = edge
        saveAsync()
    }

    func setCollapsed(id: UUID, collapsed: Bool) {
        guard let index = notes.firstIndex(where: { $0.id == id }) else { return }
        guard !notes[index].isFrozen else { return }
        if notes[index].isCollapsed == collapsed { return }
        notes[index].isCollapsed = collapsed
        saveAsync()
    }

    func flush() {
        pendingSaveWorkItem?.cancel()
        pendingSaveWorkItem = nil
        guard hasUnsavedChanges else { return }
        hasUnsavedChanges = false
        let snapshot = notes
        let dest = fileURL
        ioQueue.sync {
            if let data = try? JSONEncoder().encode(snapshot) {
                try? data.write(to: dest, options: .atomic)
            }
        }
    }

    @discardableResult
    func duplicateNote(id: UUID) -> UUID? {
        guard let source = note(id: id) else { return nil }
        var copiedImages: [String] = []
        for filename in source.imageFilenames {
            if let data = try? Data(contentsOf: imageURL(for: filename)) {
                let newName = "\(UUID().uuidString).png"
                if (try? data.write(to: imageURL(for: newName), options: .atomic)) != nil {
                    copiedImages.append(newName)
                }
            }
        }
        let shiftedFrame = source.windowFrame.map {
            NoteWindowFrame(x: $0.x + 28, y: $0.y - 28, width: $0.width, height: $0.height)
        }
        let copy = FloatNote(
            text: source.text,
            fontName: source.fontName,
            fontSize: source.fontSize,
            colorHex: source.colorHex,
            backgroundHex: source.backgroundHex,
            imageFilenames: copiedImages,
            imageSizeRatio: source.imageSizeRatio,
            isFrozen: false,
            isPinned: source.isPinned,
            isCollapsed: false,
            windowFrame: shiftedFrame
        )
        notes.insert(copy, at: 0)
        saveAsync()
        return copy.id
    }

    func delete(id: UUID) {
        if let note = note(id: id) {
            guard !note.isFrozen else { return }
            for filename in note.imageFilenames {
                imageCache.removeObject(forKey: filename as NSString)
                try? FileManager.default.removeItem(at: imageURL(for: filename))
            }
        }
        notes.removeAll { $0.id == id }
        saveAsync()
    }

    func moveToTrash(id: UUID) {
        guard let index = notes.firstIndex(where: { $0.id == id }) else { return }
        guard !notes[index].isFrozen else { return }
        var trashed = notes.remove(at: index)
        trashed.deletedAt = Date()
        trashed.isCollapsed = false
        trashedNotes.insert(trashed, at: 0)
        saveAsync()
        saveTrashAsync()
    }

    func restoreFromTrash(id: UUID) {
        guard let index = trashedNotes.firstIndex(where: { $0.id == id }) else { return }
        var restored = trashedNotes.remove(at: index)
        restored.deletedAt = nil
        restored.updatedAt = Date()
        notes.insert(restored, at: 0)
        saveAsync()
        saveTrashAsync()
    }

    func permanentlyDeleteFromTrash(id: UUID) {
        guard let index = trashedNotes.firstIndex(where: { $0.id == id }) else { return }
        let removed = trashedNotes.remove(at: index)
        for filename in removed.imageFilenames {
            imageCache.removeObject(forKey: filename as NSString)
            try? FileManager.default.removeItem(at: imageURL(for: filename))
        }
        saveTrashAsync()
    }

    func emptyTrash() {
        for note in trashedNotes {
            for filename in note.imageFilenames {
                imageCache.removeObject(forKey: filename as NSString)
                try? FileManager.default.removeItem(at: imageURL(for: filename))
            }
        }
        trashedNotes.removeAll()
        saveTrashAsync()
    }

    func imageURL(for filename: String) -> URL {
        imageDirectory.appendingPathComponent(filename, isDirectory: false)
    }

    func image(for filename: String) -> NSImage? {
        if let cached = imageCache.object(forKey: filename as NSString) {
            return cached
        }
        guard let loaded = NSImage(contentsOf: imageURL(for: filename)) else { return nil }
        imageCache.setObject(loaded, forKey: filename as NSString, cost: estimatedImageCost(loaded))
        return loaded
    }

    @discardableResult
    func attachImageData(_ data: Data, to noteID: UUID) -> String? {
        guard var note = note(id: noteID),
              !note.isFrozen,
              let image = NSImage(data: data),
              let cgImage = image.cgImage(forProposedRect: nil, context: nil, hints: nil) else { return nil }

        // Downscale huge 4K+ images cleanly to max 2048px edge for instant rendering & low RAM
        let maxEdge: CGFloat = 2048
        let origW = CGFloat(cgImage.width)
        let origH = CGFloat(cgImage.height)
        let finalRep: NSBitmapImageRep
        if origW > maxEdge || origH > maxEdge {
            let scale = min(maxEdge / origW, maxEdge / origH)
            let newW = max(Int(origW * scale), 1)
            let newH = max(Int(origH * scale), 1)
            if let rep = NSBitmapImageRep(
                bitmapDataPlanes: nil, pixelsWide: newW, pixelsHigh: newH,
                bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
                colorSpaceName: .calibratedRGB, bytesPerRow: 0, bitsPerPixel: 0
            ) {
                NSGraphicsContext.saveGraphicsState()
                NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
                NSGraphicsContext.current?.imageInterpolation = .high
                image.draw(in: NSRect(x: 0, y: 0, width: newW, height: newH))
                NSGraphicsContext.restoreGraphicsState()
                finalRep = rep
            } else {
                finalRep = NSBitmapImageRep(cgImage: cgImage)
            }
        } else {
            finalRep = NSBitmapImageRep(cgImage: cgImage)
        }

        guard let pngData = finalRep.representation(using: .png, properties: [:]) else { return nil }
        let filename = "\(UUID().uuidString).png"
        let destination = imageURL(for: filename)
        do {
            try pngData.write(to: destination, options: .atomic)
        } catch {
            return nil
        }

        if let savedImage = NSImage(data: pngData) {
            imageCache.setObject(savedImage, forKey: filename as NSString, cost: estimatedImageCost(savedImage))
        }
        note.imageFilenames.append(filename)
        update(note)
        return filename
    }

    func removeImage(_ filename: String, from noteID: UUID) {
        guard var note = note(id: noteID), !note.isFrozen, note.imageFilenames.contains(filename) else { return }
        note.imageFilenames.removeAll { $0 == filename }
        imageCache.removeObject(forKey: filename as NSString)
        try? FileManager.default.removeItem(at: imageURL(for: filename))
        update(note)
    }

    func removeAllImages(from noteID: UUID) {
        guard var note = note(id: noteID), !note.isFrozen, !note.imageFilenames.isEmpty else { return }
        for filename in note.imageFilenames {
            imageCache.removeObject(forKey: filename as NSString)
            try? FileManager.default.removeItem(at: imageURL(for: filename))
        }
        note.imageFilenames.removeAll()
        update(note)
    }

    func exportJSONBackup(to destinationURL: URL) throws {
        flush()
        let appVersion = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "2.2"
        let archive = FloatsBackupArchive(schemaVersion: 2, exportedAt: Date(), appVersion: appVersion, notes: notes)
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        encoder.dateEncodingStrategy = .iso8601
        let data = try encoder.encode(archive)
        try FileManager.default.createDirectory(at: destinationURL.deletingLastPathComponent(), withIntermediateDirectories: true)
        try data.write(to: destinationURL, options: .atomic)
    }

    @discardableResult
    func importJSONBackup(from sourceURL: URL, replaceExisting: Bool) throws -> Int {
        let data = try Data(contentsOf: sourceURL)
        let isoDecoder = JSONDecoder()
        isoDecoder.dateDecodingStrategy = .iso8601
        let defaultDecoder = JSONDecoder()

        let importedNotes: [FloatNote]
        if let archive = try? isoDecoder.decode(FloatsBackupArchive.self, from: data) {
            importedNotes = archive.notes
        } else if let archive = try? defaultDecoder.decode(FloatsBackupArchive.self, from: data) {
            importedNotes = archive.notes
        } else if let rawNotes = try? isoDecoder.decode([FloatNote].self, from: data) {
            importedNotes = rawNotes
        } else {
            importedNotes = try defaultDecoder.decode([FloatNote].self, from: data)
        }

        if replaceExisting {
            notes = importedNotes
        } else {
            var existingIDs = Set(notes.map(\.id))
            var merged = notes
            for var item in importedNotes {
                if existingIDs.contains(item.id) { item.id = UUID() }
                existingIDs.insert(item.id)
                merged.append(item)
            }
            notes = merged
        }
        saveAsync()
        return importedNotes.count
    }

    private func estimatedImageCost(_ image: NSImage) -> Int {
        max(Int(image.size.width), 1) * max(Int(image.size.height), 1) * 4
    }

    private func load() {
        if let data = try? Data(contentsOf: fileURL),
           let saved = try? JSONDecoder().decode([FloatNote].self, from: data) {
            notes = saved
        }
        if let trashData = try? Data(contentsOf: trashFileURL),
           let savedTrash = try? JSONDecoder().decode([FloatNote].self, from: trashData) {
            let cutoff = Date().addingTimeInterval(-30 * 24 * 60 * 60)
            var kept: [FloatNote] = []
            for item in savedTrash {
                if let deletedAt = item.deletedAt, deletedAt < cutoff {
                    for filename in item.imageFilenames {
                        try? FileManager.default.removeItem(at: imageURL(for: filename))
                    }
                } else {
                    kept.append(item)
                }
            }
            trashedNotes = kept
            if kept.count != savedTrash.count { saveTrashAsync() }
        }
    }

    private func scheduleSave() {
        hasUnsavedChanges = true
        pendingSaveWorkItem?.cancel()
        let work = DispatchWorkItem { [weak self] in
            self?.saveBackground()
        }
        pendingSaveWorkItem = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.45, execute: work)
    }

    private func saveBackground() {
        pendingSaveWorkItem?.cancel()
        pendingSaveWorkItem = nil
        hasUnsavedChanges = false
        let snapshot = notes
        let dest = fileURL
        ioQueue.async {
            if let data = try? JSONEncoder().encode(snapshot) {
                try? data.write(to: dest, options: .atomic)
            }
        }
    }

    private func saveAsync() {
        pendingSaveWorkItem?.cancel()
        pendingSaveWorkItem = nil
        hasUnsavedChanges = false
        let snapshot = notes
        let dest = fileURL
        ioQueue.sync {
            if let data = try? JSONEncoder().encode(snapshot) {
                try? data.write(to: dest, options: .atomic)
            }
        }
    }

    private func saveTrashAsync() {
        let snapshot = trashedNotes
        let dest = trashFileURL
        ioQueue.async {
            if let data = try? JSONEncoder().encode(snapshot) {
                try? data.write(to: dest, options: .atomic)
            }
        }
    }
}

extension Color {
    init(hex: String) {
        let clean = hex.trimmingCharacters(in: CharacterSet.alphanumerics.inverted)
        var intVal: UInt64 = 0
        Scanner(string: clean).scanHexInt64(&intVal)
        let a, r, g, b: UInt64
        switch clean.count {
        case 3: (a, r, g, b) = (255, (intVal >> 8) * 17, (intVal >> 4 & 0xF) * 17, (intVal & 0xF) * 17)
        case 6: (a, r, g, b) = (255, intVal >> 16, intVal >> 8 & 0xFF, intVal & 0xFF)
        case 8: (a, r, g, b) = (intVal >> 24, intVal >> 16 & 0xFF, intVal >> 8 & 0xFF, intVal & 0xFF)
        default: (a, r, g, b) = (255, 36, 36, 36)
        }
        self.init(.sRGB, red: Double(r) / 255, green: Double(g) / 255, blue: Double(b) / 255, opacity: Double(a) / 255)
    }
}

extension NSColor {
    convenience init(hex: String) {
        let clean = hex.trimmingCharacters(in: CharacterSet.alphanumerics.inverted)
        var intVal: UInt64 = 0
        Scanner(string: clean).scanHexInt64(&intVal)
        let a, r, g, b: UInt64
        switch clean.count {
        case 3: (a, r, g, b) = (255, (intVal >> 8) * 17, (intVal >> 4 & 0xF) * 17, (intVal & 0xF) * 17)
        case 6: (a, r, g, b) = (255, intVal >> 16, intVal >> 8 & 0xFF, intVal & 0xFF)
        case 8: (a, r, g, b) = (intVal >> 24, intVal >> 16 & 0xFF, intVal >> 8 & 0xFF, intVal & 0xFF)
        default: (a, r, g, b) = (255, 36, 36, 36)
        }
        self.init(srgbRed: CGFloat(r) / 255, green: CGFloat(g) / 255, blue: CGFloat(b) / 255, alpha: CGFloat(a) / 255)
    }

    static func isLightHex(_ hex: String) -> Bool {
        let color = NSColor(hex: hex)
        guard let rgb = color.usingColorSpace(.sRGB) else { return true }
        return (0.2126 * rgb.redComponent + 0.7152 * rgb.greenComponent + 0.0722 * rgb.blueComponent) > 0.55
    }
}
