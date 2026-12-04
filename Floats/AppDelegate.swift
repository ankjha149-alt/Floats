import AppKit
import Combine
import SwiftUI

@MainActor
func activateFloatsApp() {
    if #available(macOS 14.0, *) {
        NSApp.activate()
    } else {
        NSApp.activate(ignoringOtherApps: true)
    }
}

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate, NSWindowDelegate, ObservableObject {
    let store = NoteStore()
    @Published private(set) var activeNoteID: UUID?
    private var noteWindows: [UUID: NSWindow] = [:]
    private var settingsWindow: NSWindow?
    private var managerWindow: NSWindow?
    private var preferencesObserver: NSObjectProtocol?
    private var settingsPaneObserver: NSObjectProtocol?
    private var storeObserver: AnyCancellable?

    func applicationDidFinishLaunching(_ notification: Notification) {
        preferencesObserver = NotificationCenter.default.addObserver(
            forName: UserDefaults.didChangeNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor in self?.refreshNoteWindowPreferences() }
        }

        settingsPaneObserver = NotificationCenter.default.addObserver(
            forName: .floatsSettingsPaneChanged,
            object: nil,
            queue: .main
        ) { [weak self] notification in
            guard let rawValue = notification.object as? String,
                  let pane = FloatsSettingsPane(rawValue: rawValue) else { return }
            Task { @MainActor in self?.settingsWindow?.title = "Floats — \(pane.title)" }
        }

        storeObserver = store.$notes.sink { [weak self] _ in
            Task { @MainActor in self?.refreshNoteWindowPreferences() }
        }

        DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            if self.store.notes.isEmpty {
                self.newNote()
            } else {
                self.showAllNotes()
            }
        }
    }

    func applicationWillTerminate(_ notification: Notification) {
        store.flush()
        if let preferencesObserver { NotificationCenter.default.removeObserver(preferencesObserver) }
        if let settingsPaneObserver { NotificationCenter.default.removeObserver(settingsPaneObserver) }
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { false }

    func windowWillClose(_ notification: Notification) {
        guard let closedWindow = notification.object as? NSWindow else { return }
        if closedWindow === settingsWindow {
            settingsWindow = nil
            return
        }
        if closedWindow === managerWindow {
            managerWindow = nil
            return
        }
        store.flush()
        guard let closedID = noteWindows.first(where: { $0.value === closedWindow })?.key else { return }
        noteWindows.removeValue(forKey: closedID)
        if activeNoteID == closedID {
            activeNoteID = noteWindows.first(where: { $0.value.isVisible })?.key
        }
    }

    func windowDidBecomeKey(_ notification: Notification) {
        guard let activeWindow = notification.object as? NSWindow else { return }
        if let id = noteWindows.first(where: { $0.value === activeWindow })?.key {
            activeNoteID = id
        }
    }

    @objc func newNote() {
        let id = store.addNote()
        showNote(id)
        activeNoteID = id
    }

    @objc func quitApp() {
        store.flush()
        NSApp.terminate(nil)
    }

    func showAllNotes() {
        for note in store.notes { showNote(note.id) }
        if activeNoteID == nil {
            activeNoteID = store.notes.first?.id
        }
    }

    func hideAllNotes() {
        store.flush()
        noteWindows.values.forEach { $0.orderOut(nil) }
        activeNoteID = nil
    }

    func addPhotoToActiveNote() {
        guard let note = activeNote, !note.isFrozen else { return }
        activateFloatsApp()
        let panel = NSOpenPanel()
        panel.title = "Add Photos to Active Note"
        panel.prompt = "Add Photos"
        panel.allowedContentTypes = [.image]
        panel.allowsMultipleSelection = true
        panel.canChooseDirectories = false
        panel.canChooseFiles = true
        guard panel.runModal() == .OK else { return }
        importImages(panel.urls, to: note.id)
    }

    func toggleActiveNotePin() {
        guard var note = activeNote, !note.isFrozen else { return }
        note.isPinned.toggle()
        store.update(note)
        refreshNoteWindowPreferences()
    }

    func toggleActiveNoteFreeze() {
        guard var note = activeNote else { return }
        note.isFrozen.toggle()
        store.update(note)
    }

    func exportActiveNoteAsPDF() {
        guard let note = activeNote else { return }
        exportNotesAsPDF([note], store: store)
    }

    func exportActiveNoteAsPNG() {
        guard let note = activeNote else { return }
        exportNoteAsImage(note, window: noteWindows[note.id], store: store, asJPEG: false)
    }

    func exportActiveNoteAsJPEG() {
        guard let note = activeNote else { return }
        exportNoteAsImage(note, window: noteWindows[note.id], store: store, asJPEG: true)
    }

    func exportJSONBackup() {
        exportJSONBackupPanel(store: store)
    }

    var activeNote: FloatNote? {
        if let activeNoteID, let note = store.note(id: activeNoteID) {
            return note
        }
        if let keyWindow = NSApp.keyWindow,
           let id = noteWindows.first(where: { $0.value === keyWindow })?.key,
           let note = store.note(id: id) {
            return note
        }
        if let visibleID = noteWindows.first(where: { $0.value.isVisible })?.key,
           let note = store.note(id: visibleID) {
            return note
        }
        return store.notes.first
    }

    func offScreenWindowCount() -> Int {
        let screens = NSScreen.screens
        guard !screens.isEmpty else { return 0 }
        return noteWindows.values.filter { win in
            win.isVisible && !screens.contains(where: { $0.visibleFrame.intersects(win.frame) })
        }.count
    }

    func moveAllNotesOnScreen() {
        let screens = NSScreen.screens
        var idx = 0
        for (_, win) in noteWindows {
            if !screens.contains(where: { $0.visibleFrame.intersects(win.frame) }) {
                win.setFrame(initialNoteFrame(index: idx), display: true, animate: true)
                idx += 1
            }
        }
    }

    func showManagerWindow() {
        if let managerWindow {
            activateFloatsApp()
            managerWindow.makeKeyAndOrderFront(nil)
            return
        }
        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 820, height: 540),
            styleMask: [.titled, .closable, .miniaturizable, .resizable],
            backing: .buffered,
            defer: false
        )
        window.title = "Floats — Notes Manager"
        window.minSize = NSSize(width: 760, height: 490)
        window.isReleasedWhenClosed = false
        window.delegate = self
        window.contentView = NSHostingView(rootView: NotesManagerView(
            store: store,
            newNote: { [weak self] in self?.newNote() },
            showNote: { [weak self] id in self?.showNote(id) },
            deleteNote: { [weak self] id in self?.deleteNote(id) },
            exportPDF: { [weak self] note in guard let self else { return }; exportNotesAsPDF([note], store: self.store) },
            exportPNG: { [weak self] note in guard let self else { return }; exportNoteAsImage(note, window: self.noteWindows[note.id], store: self.store, asJPEG: false) },
            exportBackup: { [weak self] in self?.exportJSONBackup() }
        ))
        window.center()
        managerWindow = window
        activateFloatsApp()
        window.makeKeyAndOrderFront(nil)
    }

    func showSettingsWindow() {
        if let settingsWindow {
            activateFloatsApp()
            settingsWindow.makeKeyAndOrderFront(nil)
            return
        }

        let rawPane = UserDefaults.standard.string(forKey: "Floats.settingsPane") ?? FloatsSettingsPane.appearance.rawValue
        let pane = FloatsSettingsPane(rawValue: rawPane) ?? .appearance
        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 860, height: 580),
            styleMask: [.titled, .closable, .miniaturizable, .resizable],
            backing: .buffered,
            defer: false
        )
        window.title = "Floats — \(pane.title)"
        window.minSize = NSSize(width: 760, height: 520)
        window.isReleasedWhenClosed = false
        window.delegate = self
        window.contentView = NSHostingView(rootView: FloatsSettingsView(
            store: store,
            offScreenCount: { [weak self] in self?.offScreenWindowCount() ?? 0 },
            fixOffScreenWindows: { [weak self] in self?.moveAllNotesOnScreen() },
            exportBackup: { [weak self] in self?.exportJSONBackup() }
        ))
        window.center()
        settingsWindow = window
        activateFloatsApp()
        window.makeKeyAndOrderFront(nil)
    }

    func showNote(_ id: UUID) {
        guard let note = store.note(id: id) else { return }
        if let window = noteWindows[id] {
            window.title = note.title
            applyNoteWindowPreferences(to: window, note: note)
            window.makeKeyAndOrderFront(nil)
            activeNoteID = id
            activateFloatsApp()
            return
        }
        let frame = initialNoteFrame(index: noteWindows.count)
        let window = NSWindow(contentRect: frame, styleMask: [.titled, .closable, .miniaturizable, .resizable], backing: .buffered, defer: false)
        window.title = note.title
        window.isMovableByWindowBackground = true
        applyNoteWindowPreferences(to: window, note: note)
        window.minSize = NSSize(width: 290, height: 230)
        window.isReleasedWhenClosed = false
        window.isOpaque = false
        window.backgroundColor = .clear
        window.titlebarAppearsTransparent = true
        window.titleVisibility = .hidden
        window.styleMask.insert(.fullSizeContentView)
        window.setFrameAutosaveName("Floats.Note.\(id.uuidString)")
        if !NSScreen.screens.contains(where: { $0.visibleFrame.intersects(window.frame) }) {
            window.setFrame(frame, display: false)
        }
        window.delegate = self
        window.contentView = NSHostingView(rootView: FloatNoteView(
            store: store,
            noteID: id,
            deleteNote: { [weak self] in self?.deleteNote(id) },
            openManager: { [weak self] in self?.showManagerWindow() },
            exportPDF: { [weak self] in
                guard let self, let n = self.store.note(id: id) else { return }
                exportNotesAsPDF([n], store: self.store)
            },
            exportPNG: { [weak self] in
                guard let self, let n = self.store.note(id: id) else { return }
                exportNoteAsImage(n, window: self.noteWindows[id], store: self.store, asJPEG: false)
            },
            exportJPEG: { [weak self] in
                guard let self, let n = self.store.note(id: id) else { return }
                exportNoteAsImage(n, window: self.noteWindows[id], store: self.store, asJPEG: true)
            }
        ))
        noteWindows[id] = window
        window.makeKeyAndOrderFront(nil)
        activeNoteID = id
        activateFloatsApp()
    }

    private func initialNoteFrame(index: Int) -> NSRect {
        let width: CGFloat = 360
        let height: CGFloat = 340
        let visible = NSScreen.main?.visibleFrame ?? NSRect(x: 0, y: 0, width: 1280, height: 800)
        let offset = CGFloat(index % 8) * 28
        let rawX = visible.minX + 80 + offset
        let rawY = visible.maxY - height - 48 - offset
        let clampedX = min(max(rawX, visible.minX + 16), max(visible.minX + 16, visible.maxX - width - 16))
        let clampedY = min(max(rawY, visible.minY + 16), max(visible.minY + 16, visible.maxY - height - 16))
        return NSRect(x: clampedX, y: clampedY, width: width, height: height)
    }

    private func refreshNoteWindowPreferences() {
        for (id, window) in noteWindows {
            let note = store.note(id: id)
            if let note { window.title = note.title }
            applyNoteWindowPreferences(to: window, note: note)
        }
    }

    private func applyNoteWindowPreferences(to window: NSWindow, note: FloatNote?) {
        let defaults = UserDefaults.standard
        let defaultKeepOnTop = (defaults.object(forKey: "Floats.keepNotesOnTop") as? Bool) ?? true
        let allSpaces = (defaults.object(forKey: "Floats.showNotesOnAllSpaces") as? Bool) ?? true

        let isPinned = note?.isPinned ?? defaultKeepOnTop
        window.level = isPinned ? .floating : .normal
        var behavior: NSWindow.CollectionBehavior = []
        if allSpaces {
            behavior.insert(.canJoinAllSpaces)
            behavior.insert(.fullScreenAuxiliary)
        }
        window.collectionBehavior = behavior
    }

    private func deleteNote(_ id: UUID) {
        guard let note = store.note(id: id), !note.isFrozen else { return }
        if let window = noteWindows.removeValue(forKey: id) {
            window.delegate = nil
            window.close()
        }
        UserDefaults.standard.removeObject(forKey: "NSWindow Frame Floats.Note.\(id.uuidString)")
        store.delete(id: id)
        if activeNoteID == id {
            activeNoteID = noteWindows.first(where: { $0.value.isVisible })?.key ?? store.notes.first?.id
        }
    }

    private func importImages(_ urls: [URL], to noteID: UUID) {
        for url in urls {
            Task.detached(priority: .userInitiated) { [weak store] in
                let hasAccess = url.startAccessingSecurityScopedResource()
                defer { if hasAccess { url.stopAccessingSecurityScopedResource() } }
                guard let data = try? Data(contentsOf: url) else { return }
                await store?.attachImageData(data, to: noteID)
            }
        }
    }
}
