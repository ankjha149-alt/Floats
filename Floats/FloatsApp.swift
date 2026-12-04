import AppKit
import SwiftUI

@main
struct FloatsApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate

    var body: some Scene {
        MenuBarExtra("Floats", systemImage: "note.text") {
            FloatsMenu(appDelegate: appDelegate, store: appDelegate.store)
        }
        .menuBarExtraStyle(.window)
    }
}

private struct FloatsMenu: View {
    @ObservedObject var appDelegate: AppDelegate
    @ObservedObject var store: NoteStore

    private var activeNote: FloatNote? {
        appDelegate.activeNote
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text("Floats")
                    .font(.headline)
                Spacer()
                Button("New Note", systemImage: "plus", action: appDelegate.newNote)
                    .buttonStyle(.borderedProminent)
            }

            HStack(spacing: 8) {
                Button("Show All", systemImage: "eye", action: appDelegate.showAllNotes)
                    .frame(maxWidth: .infinity)
                Button("Hide All", systemImage: "eye.slash", action: appDelegate.hideAllNotes)
                    .frame(maxWidth: .infinity)
            }

            Button("Notes Manager…", systemImage: "sidebar.left", action: appDelegate.showManagerWindow)
                .frame(maxWidth: .infinity, alignment: .leading)

            Divider()

            if let activeNote {
                Text("Active: \(activeNote.title)")
                    .font(.caption.weight(.semibold))
                    .lineLimit(1)

                HStack(spacing: 8) {
                    Button(activeNote.isPinned ? "Unpin" : "Pin", systemImage: activeNote.isPinned ? "pin.slash" : "pin", action: appDelegate.toggleActiveNotePin)
                        .disabled(activeNote.isFrozen)
                        .frame(maxWidth: .infinity)
                    Button(activeNote.isFrozen ? "Unfreeze" : "Freeze", systemImage: activeNote.isFrozen ? "lock.open" : "snowflake", action: appDelegate.toggleActiveNoteFreeze)
                        .frame(maxWidth: .infinity)
                }

                HStack(spacing: 8) {
                    Button("Add Photo…", systemImage: "photo.badge.plus", action: appDelegate.addPhotoToActiveNote)
                        .disabled(activeNote.isFrozen)
                        .frame(maxWidth: .infinity)
                    Menu {
                        Button("Export as PDF…", action: appDelegate.exportActiveNoteAsPDF)
                        Button("Export as PNG…", action: appDelegate.exportActiveNoteAsPNG)
                        Button("Export as JPEG…", action: appDelegate.exportActiveNoteAsJPEG)
                    } label: {
                        Label("Export", systemImage: "square.and.arrow.up")
                            .frame(maxWidth: .infinity)
                    }
                    .frame(maxWidth: .infinity)
                }
            } else {
                Label("Focus a note window to pin, freeze, add photos, or export.", systemImage: "cursorarrow.click")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            Divider()

            Button("Export JSON Backup…", systemImage: "externaldrive.badge.plus", action: appDelegate.exportJSONBackup)
                .frame(maxWidth: .infinity, alignment: .leading)

            Button("Settings & App Doctor…", systemImage: "gearshape", action: appDelegate.showSettingsWindow)
                .frame(maxWidth: .infinity, alignment: .leading)

            Button("Quit Floats", systemImage: "power", action: appDelegate.quitApp)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
        .padding(14)
        .frame(width: 300)
    }
}
