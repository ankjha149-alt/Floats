import Foundation
import AppKit
import UniformTypeIdentifiers

@main
@MainActor
struct NoteStoreStressTests {
    static func main() async throws {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("Floats-NoteStore-Checks-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let preferencesSuite = "Floats-NoteStore-Preferences-\(UUID().uuidString)"
        let preferences = try require(UserDefaults(suiteName: preferencesSuite), "isolated preferences created")
        defer { preferences.removePersistentDomain(forName: preferencesSuite) }

        let legacyFile = root.appendingPathComponent("legacy.json")
        let legacyID = UUID()
        let legacyJSON = "[{\"id\":\"\(legacyID.uuidString)\",\"text\":\"kept from v1\",\"fontName\":\"Avenir Next\",\"fontSize\":16,\"colorHex\":\"#242424\"}]"
        try Data(legacyJSON.utf8).write(to: legacyFile)
        let legacyStore = NoteStore(storageURL: legacyFile, preferences: preferences)
        try expect(legacyStore.note(id: legacyID)?.imageFilenames.isEmpty == true, "old saved notes load without image fields")
        try expect(legacyStore.note(id: legacyID)?.isFrozen == false, "old saved notes default to unfrozen")

        var assertions = 2
        for iteration in 1...100 {
            let file = root.appendingPathComponent("case-\(iteration).json")
            let store = NoteStore(storageURL: file, preferences: preferences)
            let font = ["Avenir Next", "Georgia", "Menlo"][iteration % 3]
            let textColor = ["#242424", "#174EA6", "#633B83"][iteration % 3]
            let fontSize = Double(12 + iteration % 21)
            preferences.set(font, forKey: "Floats.defaultFont")
            preferences.set(textColor, forKey: "Floats.defaultTextColor")
            preferences.set(fontSize, forKey: "Floats.defaultFontSize")
            let firstID = store.addNote()
            let secondID = store.addNote()
            try expect(firstID != secondID, "notes receive independent identifiers")
            try expect(store.note(id: firstID)?.fontName == font && store.note(id: firstID)?.colorHex == textColor && store.note(id: firstID)?.fontSize == fontSize, "new notes use saved default appearance")

            let rawPath = "/tmp/Floats Drop Tests/photo \(iteration).png"
            let expectedURL = URL(fileURLWithPath: rawPath).standardizedFileURL
            try expect(NoteImageDrop.fileURL(from: rawPath as NSString)?.standardizedFileURL == expectedURL, "plain Finder file path becomes a file URL")
            try expect(NoteImageDrop.fileURL(from: expectedURL as NSURL)?.standardizedFileURL == expectedURL, "NSURL file representation is accepted")
            try expect(NoteImageDrop.fileURL(from: expectedURL.absoluteString as NSString)?.standardizedFileURL == expectedURL, "file URL string is decoded")
            try expect(NoteImageDrop.fileURL(from: Data(rawPath.utf8) as NSData)?.standardizedFileURL == expectedURL, "raw file path data is decoded")
            let dragPasteboard = NSPasteboard(name: NSPasteboard.Name("Floats-Drop-\(UUID().uuidString)"))
            dragPasteboard.clearContents()
            try expect(dragPasteboard.writeObjects([expectedURL as NSURL]), "image file URL is placed on a drag pasteboard")
            try expect(NoteImageDrop.imageURLs(from: dragPasteboard).first?.standardizedFileURL == expectedURL, "image file URL is extracted from a drag pasteboard")

            let firstText = "First note case \(iteration): alpha stays here"
            let secondText = "Second note case \(iteration): beta stays separate"
            var first = try require(store.note(id: firstID), "first note created")
            first.text = firstText
            store.update(first)
            var second = try require(store.note(id: secondID), "second note created")
            second.text = secondText
            store.update(second)

            let firstImage = try require(samplePNG(red: UInt8(iteration)), "first sample photo encoded")
            let secondImage = try require(samplePNG(red: UInt8(255 - iteration)), "second sample photo encoded")
            dragPasteboard.clearContents()
            let pngType = NSPasteboard.PasteboardType(UTType.png.identifier)
            try expect(dragPasteboard.setData(firstImage, forType: pngType), "image data is placed on a drag pasteboard")
            try expect(NoteImageDrop.imageData(from: dragPasteboard) != nil, "image data is read from a drag pasteboard")
            let firstFilename = try require(store.attachImageData(firstImage, to: firstID), "first photo attached")
            let secondFilename = try require(store.attachImageData(secondImage, to: secondID), "second photo attached")
            let cachedImage = store.image(for: firstFilename)
            try expect(cachedImage != nil, "attached photo is available from the image cache")
            try expect(cachedImage === store.image(for: firstFilename), "repeated photo reads reuse the cached image")

            try expect(store.notes.count == 2, "two notes stored")
            try expect(store.note(id: firstID)?.text == firstText, "first note keeps its own text")
            try expect(store.note(id: secondID)?.text == secondText, "second note keeps its own text")
            try expect(store.note(id: firstID)?.text != store.note(id: secondID)?.text, "note contents do not mirror")
            try expect(firstFilename != secondFilename, "photos receive independent files")
            try expect(FileManager.default.fileExists(atPath: store.imageURL(for: firstFilename).path), "first photo is saved")
            try expect(FileManager.default.fileExists(atPath: store.imageURL(for: secondFilename).path), "second photo is saved")
            try expect(store.note(id: firstID)?.imageFilenames == [firstFilename], "first note holds its own photo")
            try expect(store.note(id: secondID)?.imageFilenames == [secondFilename], "second note holds its own photo")
            let provider = try require(NSItemProvider(contentsOf: store.imageURL(for: firstFilename)), "Finder-style photo provider created")
            try expect(NoteImageDrop.supports(provider), "photo provider is accepted as a file drop")
            let imageType = try require(provider.registeredTypeIdentifiers.first { UTType($0)?.conforms(to: .image) == true }, "photo provider exposes an image type")
            let imageRepresentation = await dataRepresentation(from: provider, typeIdentifier: imageType)
            try expect(imageRepresentation.flatMap(NSImage.init(data:)) != nil, "image drop representation contains image data")

            let fileProvider = NSItemProvider()
            let fileURL = store.imageURL(for: firstFilename)
            fileProvider.registerFileRepresentation(forTypeIdentifier: UTType.fileURL.identifier, fileOptions: [], visibility: .all) { completion in
                completion(fileURL, false, nil)
                return nil
            }
            try expect(NoteImageDrop.supports(fileProvider), "Finder file-url provider is accepted as a drop")
            let fileRepresentation = await fileRepresentationData(from: fileProvider)
            try expect(fileRepresentation.flatMap(NSImage.init(data:)) != nil, "file-url drop representation contains image data")

            var frozenNote = try require(store.note(id: firstID), "first note remains available to freeze")
            frozenNote.isFrozen = true
            store.update(frozenNote)
            try expect(store.note(id: firstID)?.isFrozen == true, "freeze state is saved")
            let frozenReload = NoteStore(storageURL: file, preferences: preferences)
            try expect(frozenReload.note(id: firstID)?.isFrozen == true, "freeze state persists after reload")
            var blockedEdit = try require(store.note(id: firstID), "frozen note can be inspected")
            blockedEdit.text = "This edit must be rejected"
            store.update(blockedEdit)
            try expect(store.note(id: firstID)?.text == firstText, "frozen note rejects text edits")
            try expect(store.attachImageData(firstImage, to: firstID) == nil, "frozen note rejects new photos")
            store.removeImage(firstFilename, from: firstID)
            try expect(store.note(id: firstID)?.imageFilenames == [firstFilename], "frozen note rejects photo removal")
            store.delete(id: firstID)
            try expect(store.note(id: firstID)?.isFrozen == true, "frozen note rejects deletion")
            var unfrozenNote = try require(store.note(id: firstID), "frozen note remains available to unfreeze")
            unfrozenNote.isFrozen = false
            store.update(unfrozenNote)
            try expect(store.note(id: firstID)?.isFrozen == false, "unfreeze action is allowed")
            unfrozenNote = try require(store.note(id: firstID), "unfrozen note remains available")
            unfrozenNote.fontSize += 1
            store.update(unfrozenNote)
            try expect(store.note(id: firstID)?.fontSize == fontSize + 1, "unfrozen note accepts edits again")

            let reloaded = NoteStore(storageURL: file, preferences: preferences)
            try expect(reloaded.note(id: firstID)?.text == firstText, "first note persists")
            try expect(reloaded.note(id: secondID)?.text == secondText, "second note persists")
            try expect(reloaded.note(id: firstID)?.imageFilenames == [firstFilename], "first photo reference persists")
            try expect(reloaded.note(id: secondID)?.imageFilenames == [secondFilename], "second photo reference persists")

            reloaded.delete(id: secondID)
            try expect(reloaded.notes.count == 1, "deleting one note leaves the other")
            try expect(reloaded.note(id: firstID)?.text == firstText, "remaining note stays intact")
            try expect(FileManager.default.fileExists(atPath: reloaded.imageURL(for: firstFilename).path), "other note's photo stays saved")
            try expect(!FileManager.default.fileExists(atPath: reloaded.imageURL(for: secondFilename).path), "deleted note's photo is removed")
            reloaded.delete(id: firstID)
            try expect(reloaded.notes.isEmpty, "both notes can be deleted")
            try expect(!FileManager.default.fileExists(atPath: reloaded.imageURL(for: firstFilename).path), "deleted note's photo is cleaned up")

            let batchID = reloaded.addNote()
            let batchFirst = try require(reloaded.attachImageData(firstImage, to: batchID), "first batch photo attached")
            let batchSecond = try require(reloaded.attachImageData(secondImage, to: batchID), "second batch photo attached")
            try expect(reloaded.note(id: batchID)?.imageFilenames.count == 2, "batch-removal note holds both photos")
            reloaded.removeAllImages(from: batchID)
            try expect(reloaded.note(id: batchID)?.imageFilenames.isEmpty == true, "batch removal clears photo references together")
            try expect(!FileManager.default.fileExists(atPath: reloaded.imageURL(for: batchFirst).path), "batch removal deletes the first photo")
            try expect(!FileManager.default.fileExists(atPath: reloaded.imageURL(for: batchSecond).path), "batch removal deletes the second photo")
            reloaded.delete(id: batchID)

            assertions += 47
            print("PASS \(iteration)/100")
        }
        print("PASS: 100 cases, \(assertions) assertions")
    }

    private static func samplePNG(red: UInt8) -> Data? {
        guard let bitmap = NSBitmapImageRep(
            bitmapDataPlanes: nil,
            pixelsWide: 3,
            pixelsHigh: 2,
            bitsPerSample: 8,
            samplesPerPixel: 4,
            hasAlpha: true,
            isPlanar: false,
            colorSpaceName: .deviceRGB,
            bytesPerRow: 0,
            bitsPerPixel: 0
        ) else { return nil }
        for x in 0..<3 {
            for y in 0..<2 {
                bitmap.setColor(NSColor(deviceRed: CGFloat(red) / 255, green: 0.35, blue: 0.72, alpha: 1), atX: x, y: y)
            }
        }
        return bitmap.representation(using: .png, properties: [:])
    }

    private static func fileRepresentationData(from provider: NSItemProvider) async -> Data? {
        await withCheckedContinuation { (continuation: CheckedContinuation<Data?, Never>) in
            provider.loadFileRepresentation(forTypeIdentifier: UTType.fileURL.identifier) { url, _ in
                guard let url else {
                    continuation.resume(returning: nil)
                    return
                }
                continuation.resume(returning: try? Data(contentsOf: url))
            }
        }
    }

    private static func dataRepresentation(from provider: NSItemProvider, typeIdentifier: String) async -> Data? {
        await withCheckedContinuation { (continuation: CheckedContinuation<Data?, Never>) in
            provider.loadDataRepresentation(forTypeIdentifier: typeIdentifier) { data, _ in
                continuation.resume(returning: data)
            }
        }
    }

    private static func require<T>(_ value: T?, _ message: String) throws -> T {
        guard let value else { throw CheckFailure(message) }
        return value
    }

    private static func expect(_ condition: Bool, _ message: String) throws {
        guard condition else { throw CheckFailure(message) }
    }
}

private struct CheckFailure: Error, CustomStringConvertible {
    let description: String
    init(_ description: String) { self.description = description }
}
