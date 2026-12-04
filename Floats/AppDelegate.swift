import AppKit
import Carbon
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

// MARK: - Lightweight Carbon Global Hotkey Manager (No Accessibility permission required)
@MainActor
final class GlobalHotKeyManager {
    private var hotKeyRefs: [EventHotKeyRef] = []
    private var eventHandlerRef: EventHandlerRef?
    private var onNewNote: (() -> Void)?
    private var onOpenManager: (() -> Void)?

    private static weak var sharedInstance: GlobalHotKeyManager?

    func register(onNewNote: @escaping () -> Void, onOpenManager: @escaping () -> Void) {
        unregister()
        self.onNewNote = onNewNote
        self.onOpenManager = onOpenManager
        Self.sharedInstance = self

        var eventSpec = EventTypeSpec(
            eventClass: OSType(kEventClassKeyboard),
            eventKind: UInt32(kEventHotKeyPressed)
        )
        let status = InstallEventHandler(
            GetApplicationEventTarget(),
            { _, eventRef, _ -> OSStatus in
                guard let eventRef else { return OSStatus(eventNotHandledErr) }
                var hotKeyID = EventHotKeyID()
                let err = GetEventParameter(
                    eventRef,
                    EventParamName(kEventParamDirectObject),
                    EventParamType(typeEventHotKeyID),
                    nil,
                    MemoryLayout<EventHotKeyID>.size,
                    nil,
                    &hotKeyID
                )
                guard err == noErr else { return err }
                Task { @MainActor in
                    if hotKeyID.id == 1 {
                        GlobalHotKeyManager.sharedInstance?.onNewNote?()
                    } else if hotKeyID.id == 2 {
                        GlobalHotKeyManager.sharedInstance?.onOpenManager?()
                    }
                }
                return noErr
            },
            1,
            &eventSpec,
            nil,
            &eventHandlerRef
        )
        guard status == noErr else { return }

        let sig: OSType = 0x464C5453 // 'FLTS'
        let modifiers = UInt32(cmdKey | shiftKey)

        // Cmd+Shift+N (kVK_ANSI_N = 45)
        var ref1: EventHotKeyRef?
        let id1 = EventHotKeyID(signature: sig, id: 1)
        if RegisterEventHotKey(UInt32(kVK_ANSI_N), modifiers, id1, GetApplicationEventTarget(), 0, &ref1) == noErr,
           let ref1 {
            hotKeyRefs.append(ref1)
        }

        // Cmd+Shift+F (kVK_ANSI_F = 3)
        var ref2: EventHotKeyRef?
        let id2 = EventHotKeyID(signature: sig, id: 2)
        if RegisterEventHotKey(UInt32(kVK_ANSI_F), modifiers, id2, GetApplicationEventTarget(), 0, &ref2) == noErr,
           let ref2 {
            hotKeyRefs.append(ref2)
        }
    }

    func unregister() {
        for ref in hotKeyRefs {
            UnregisterEventHotKey(ref)
        }
        hotKeyRefs.removeAll()
        if let eventHandlerRef {
            RemoveEventHandler(eventHandlerRef)
            self.eventHandlerRef = nil
        }
    }
}

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate, NSWindowDelegate, ObservableObject {
    let store = NoteStore()
    @Published private(set) var activeNoteID: UUID?
    @Published private(set) var openNoteWindowCount: Int = 0
    @Published private(set) var openWindowIDs: Set<UUID> = []
    private var noteWindows: [UUID: NSWindow] = [:]
    private var settingsWindow: NSWindow?
    private var managerWindow: NSWindow?
    private var preferencesObserver: NSObjectProtocol?
    private var settingsPaneObserver: NSObjectProtocol?
    private var storeObserver: AnyCancellable?
    private let hotKeyManager = GlobalHotKeyManager()
    private var isAnimatingCollapse = Set<UUID>()

    func applicationDidFinishLaunching(_ notification: Notification) {
        preferencesObserver = NotificationCenter.default.addObserver(
            forName: UserDefaults.didChangeNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor in
                self?.refreshNoteWindowPreferences()
                self?.syncGlobalHotKeys()
            }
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

        syncGlobalHotKeys()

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
        hotKeyManager.unregister()
        store.flush()
        if let preferencesObserver { NotificationCenter.default.removeObserver(preferencesObserver) }
        if let settingsPaneObserver { NotificationCenter.default.removeObserver(settingsPaneObserver) }
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { false }

    private func syncGlobalHotKeys() {
        let enabled = (UserDefaults.standard.object(forKey: "Floats.globalHotkeysEnabled") as? Bool) ?? true
        if enabled {
            hotKeyManager.register(
                onNewNote: { [weak self] in self?.newNote() },
                onOpenManager: { [weak self] in self?.showManagerWindow() }
            )
        } else {
            hotKeyManager.unregister()
        }
    }

    private func updateOpenWindowCount() {
        let visibleIDs = Set(noteWindows.compactMap { $0.value.isVisible ? $0.key : nil })
        openWindowIDs = visibleIDs
        openNoteWindowCount = visibleIDs.count
    }

    func selectNote(_ id: UUID) {
        activeNoteID = id
        if let window = noteWindows[id], window.isVisible {
            window.makeKeyAndOrderFront(nil)
            activateFloatsApp()
        }
    }

    func hideNote(_ id: UUID) {
        store.flush()
        if let window = noteWindows[id] {
            window.orderOut(nil)
        }
        updateOpenWindowCount()
    }

    func togglePin(for id: UUID) {
        guard var note = store.note(id: id), !note.isFrozen else { return }
        note.isPinned.toggle()
        store.update(note)
        refreshNoteWindowPreferences()
    }

    func toggleFreeze(for id: UUID) {
        guard var note = store.note(id: id) else { return }
        note.isFrozen.toggle()
        store.update(note)
    }

    func addPhoto(to id: UUID) {
        guard let note = store.note(id: id), !note.isFrozen else { return }
        activateFloatsApp()
        let panel = NSOpenPanel()
        panel.title = "Insert Image into Note"
        panel.prompt = "Insert Image"
        panel.allowedContentTypes = [.image]
        panel.allowsMultipleSelection = true
        panel.canChooseDirectories = false
        panel.canChooseFiles = true
        guard panel.runModal() == .OK else { return }
        importImages(panel.urls, to: note.id)
    }

    func exportNote(id: UUID) {
        guard let note = store.note(id: id) else { return }
        exportNoteWithFormatPicker(note, window: noteWindows[id], store: store)
    }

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
        updateOpenWindowCount()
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

    func windowDidMove(_ notification: Notification) {
        persistFrame(from: notification)
    }

    func windowDidResize(_ notification: Notification) {
        persistFrame(from: notification)
    }

    private func persistFrame(from notification: Notification) {
        guard let win = notification.object as? NSWindow,
              let id = noteWindows.first(where: { $0.value === win })?.key,
              !isAnimatingCollapse.contains(id),
              let note = store.note(id: id) else { return }
        if note.isCollapsed {
            // Preserve the expanded height while still updating x/y/width if dragged while collapsed
            var saved = note.windowFrame ?? NoteWindowFrame(rect: win.frame)
            let topY = win.frame.maxY
            saved.x = win.frame.origin.x
            saved.width = win.frame.size.width
            saved.y = topY - saved.height
            store.updateWindowFrame(id: id, frame: saved)
        } else {
            store.updateWindowFrame(id: id, frame: NoteWindowFrame(rect: win.frame))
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
        updateOpenWindowCount()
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

    func toggleActiveNoteCollapse() {
        guard let note = activeNote, !note.isFrozen else { return }
        toggleCollapse(id: note.id)
    }

    func toggleCollapse(id: UUID) {
        guard let note = store.note(id: id), !note.isFrozen else { return }
        let nextCollapsed = !note.isCollapsed
        if let window = noteWindows[id] {
            isAnimatingCollapse.insert(id)
            let currentFrame = window.frame
            if nextCollapsed {
                // Save full expanded frame before collapsing
                store.updateWindowFrame(id: id, frame: NoteWindowFrame(rect: currentFrame))
                store.setCollapsed(id: id, collapsed: true)
                window.minSize = NSSize(width: 240, height: 38)
                let collapsedHeight: CGFloat = 38
                let targetFrame = NSRect(
                    x: currentFrame.origin.x,
                    y: currentFrame.maxY - collapsedHeight,
                    width: currentFrame.width,
                    height: collapsedHeight
                )
                window.setFrame(targetFrame, display: true, animate: true)
            } else {
                store.setCollapsed(id: id, collapsed: false)
                window.minSize = NSSize(width: 290, height: 230)
                let expandedHeight = max(CGFloat(note.windowFrame?.height ?? 340), 230)
                let targetFrame = NSRect(
                    x: currentFrame.origin.x,
                    y: currentFrame.maxY - expandedHeight,
                    width: max(currentFrame.width, 290),
                    height: expandedHeight
                )
                window.setFrame(targetFrame, display: true, animate: true)
            }
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) { [weak self] in
                self?.isAnimatingCollapse.remove(id)
            }
        } else {
            store.setCollapsed(id: id, collapsed: nextCollapsed)
        }
    }

    func toggleActiveNoteFreeze() {
        guard var note = activeNote else { return }
        note.isFrozen.toggle()
        store.update(note)
    }

    func exportActiveNote() {
        guard let note = activeNote else { return }
        exportNoteWithFormatPicker(note, window: noteWindows[note.id], store: store)
    }

    func exportJSONBackup() {
        exportJSONBackupPanel(store: store)
    }

    func importJSONBackup() {
        importJSONBackupPanel(store: store) { [weak self] in
            self?.showAllNotes()
        }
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
        for (id, win) in noteWindows {
            if !screens.contains(where: { $0.visibleFrame.intersects(win.frame) }) {
                let clamped = initialNoteFrame(index: idx)
                win.setFrame(clamped, display: true, animate: true)
                store.updateWindowFrame(id: id, frame: NoteWindowFrame(rect: clamped))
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
            styleMask: [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView],
            backing: .buffered,
            defer: false
        )
        window.title = "Floats — Notes Manager"
        window.titlebarAppearsTransparent = true
        window.titleVisibility = .hidden
        window.isMovableByWindowBackground = true
        window.minSize = NSSize(width: 780, height: 520)
        window.isReleasedWhenClosed = false
        window.delegate = self
        window.contentView = NSHostingView(rootView: NotesManagerView(
            store: store,
            newNote: { [weak self] in self?.newNote() },
            showNote: { [weak self] id in self?.showNote(id) },
            trashNote: { [weak self] id in self?.moveNoteToTrash(id) },
            duplicateNote: { [weak self] id in self?.duplicateNote(id) },
            exportNote: { [weak self] note in
                guard let self else { return }
                exportNoteWithFormatPicker(note, window: self.noteWindows[note.id], store: self.store)
            },
            exportBackup: { [weak self] in self?.exportJSONBackup() },
            importBackup: { [weak self] in self?.importJSONBackup() }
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
            contentRect: NSRect(x: 0, y: 0, width: 740, height: 520),
            styleMask: [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView],
            backing: .buffered,
            defer: false
        )
        window.title = "Floats — \(pane.title)"
        window.titlebarAppearsTransparent = true
        window.titleVisibility = .hidden
        window.isMovableByWindowBackground = true
        window.minSize = NSSize(width: 720, height: 490)
        window.isReleasedWhenClosed = false
        window.delegate = self
        window.contentView = NSHostingView(rootView: FloatsSettingsView(
            store: store,
            offScreenCount: { [weak self] in self?.offScreenWindowCount() ?? 0 },
            fixOffScreenWindows: { [weak self] in self?.moveAllNotesOnScreen() },
            exportBackup: { [weak self] in self?.exportJSONBackup() },
            importBackup: { [weak self] in self?.importJSONBackup() }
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
            updateOpenWindowCount()
            activateFloatsApp()
            return
        }

        let defaultRect = initialNoteFrame(index: noteWindows.count)
        var startRect = note.windowFrame?.nsRect ?? defaultRect
        if note.isCollapsed {
            startRect = NSRect(x: startRect.origin.x, y: startRect.maxY - 38, width: max(startRect.width, 240), height: 38)
        }
        if !NSScreen.screens.contains(where: { $0.visibleFrame.intersects(startRect) }) {
            startRect = defaultRect
        }

        let window = NSWindow(contentRect: startRect, styleMask: [.titled, .closable, .miniaturizable, .resizable], backing: .buffered, defer: false)
        window.title = note.title
        window.isMovableByWindowBackground = true
        applyNoteWindowPreferences(to: window, note: note)
        window.minSize = note.isCollapsed ? NSSize(width: 240, height: 38) : NSSize(width: 290, height: 230)
        window.isReleasedWhenClosed = false
        window.isOpaque = false
        window.backgroundColor = .clear
        window.hasShadow = true
        window.titlebarAppearsTransparent = true
        window.titleVisibility = .hidden
        window.styleMask.insert(.fullSizeContentView)
        window.delegate = self
        window.contentView = NSHostingView(rootView: FloatNoteView(
            store: store,
            noteID: id,
            trashNote: { [weak self] in self?.moveNoteToTrash(id) },
            duplicateNote: { [weak self] in self?.duplicateNote(id) },
            toggleCollapse: { [weak self] in self?.toggleCollapse(id: id) },
            openManager: { [weak self] in self?.showManagerWindow() },
            exportNote: { [weak self] in
                guard let self, let n = self.store.note(id: id) else { return }
                exportNoteWithFormatPicker(n, window: self.noteWindows[id], store: self.store)
            }
        ))
        noteWindows[id] = window
        window.makeKeyAndOrderFront(nil)
        activeNoteID = id
        updateOpenWindowCount()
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

    func duplicateNote(_ id: UUID) {
        guard let newID = store.duplicateNote(id: id) else { return }
        showNote(newID)
    }

    func moveNoteToTrash(_ id: UUID) {
        guard let note = store.note(id: id), !note.isFrozen else { return }
        if let window = noteWindows.removeValue(forKey: id) {
            window.delegate = nil
            window.close()
        }
        UserDefaults.standard.removeObject(forKey: "NSWindow Frame Floats.Note.\(id.uuidString)")
        store.moveToTrash(id: id)
        updateOpenWindowCount()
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
