import AppKit
import SwiftUI

@main
struct FloatsApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate

    var body: some Scene {
        MenuBarExtra {
            FloatsMenu(appDelegate: appDelegate, store: appDelegate.store)
        } label: {
            MenuBarIconLabel(appDelegate: appDelegate)
        }
        .menuBarExtraStyle(.window)
    }
}

private struct MenuBarIconLabel: View {
    @ObservedObject var appDelegate: AppDelegate

    var body: some View {
        HStack(spacing: 3) {
            Image(systemName: "note.text")
            if appDelegate.openNoteWindowCount > 0 {
                Text("\(appDelegate.openNoteWindowCount)")
                    .monospacedDigit()
            }
        }
        .accessibilityLabel("Floats, \(appDelegate.openNoteWindowCount) open note window\(appDelegate.openNoteWindowCount == 1 ? "" : "s")")
    }
}

private struct FloatsMenu: View {
    @ObservedObject var appDelegate: AppDelegate
    @ObservedObject var store: NoteStore

    private var selectedNote: FloatNote? {
        appDelegate.activeNote
    }

    private var sortedNotes: [FloatNote] {
        store.notes.sorted { a, b in
            let aOpen = appDelegate.openWindowIDs.contains(a.id)
            let bOpen = appDelegate.openWindowIDs.contains(b.id)
            if aOpen != bOpen { return aOpen }
            return a.updatedAt > b.updatedAt
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            // Minimal Header
            HStack(spacing: 8) {
                Text("Floats")
                    .font(.headline)
                Text("\(appDelegate.openNoteWindowCount) open")
                    .font(.caption2.weight(.medium))
                    .foregroundStyle(.secondary)
                    .padding(.horizontal, 6)
                    .padding(.vertical, 2)
                    .background(Capsule().fill(Color.primary.opacity(0.08)))
                Spacer()
                Button(action: appDelegate.newNote) {
                    Label("New", systemImage: "plus")
                        .font(.caption.weight(.semibold))
                }
                .buttonStyle(.borderedProminent)
                .controlSize(.small)
                .help("New Note (⌘⇧N)")
            }

            // Active & Background Windows Selector
            if !sortedNotes.isEmpty {
                ScrollView(.vertical, showsIndicators: false) {
                    VStack(spacing: 3) {
                        ForEach(sortedNotes) { note in
                            windowRow(for: note)
                        }
                    }
                }
                .frame(maxHeight: 184)
            } else {
                Text("No notes yet — click + New to start.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, alignment: .center)
                    .padding(.vertical, 14)
            }

            // Compact Action Bar for Selected Note
            if let note = selectedNote {
                Divider()
                HStack(spacing: 4) {
                    iconAction(
                        systemName: appDelegate.openWindowIDs.contains(note.id) ? "eye.slash" : "eye",
                        help: appDelegate.openWindowIDs.contains(note.id) ? "Send to Background" : "Bring to Front"
                    ) {
                        if appDelegate.openWindowIDs.contains(note.id) {
                            appDelegate.hideNote(note.id)
                        } else {
                            appDelegate.showNote(note.id)
                        }
                    }

                    iconAction(
                        systemName: note.isPinned ? "pin.fill" : "pin",
                        tint: note.isPinned ? .orange : nil,
                        disabled: note.isFrozen,
                        help: note.isPinned ? "Unpin Note" : "Pin on Top"
                    ) {
                        appDelegate.togglePin(for: note.id)
                    }

                    iconAction(
                        systemName: note.isCollapsed ? "chevron.down" : "chevron.up",
                        disabled: note.isFrozen,
                        help: note.isCollapsed ? "Expand Note" : "Collapse Note"
                    ) {
                        appDelegate.toggleCollapse(id: note.id)
                    }

                    iconAction(
                        systemName: note.isFrozen ? "snowflake" : "lock.open",
                        tint: note.isFrozen ? .cyan : nil,
                        help: note.isFrozen ? "Unfreeze Note" : "Freeze Note"
                    ) {
                        appDelegate.toggleFreeze(for: note.id)
                    }

                    iconAction(
                        systemName: "photo.badge.plus",
                        disabled: note.isFrozen,
                        help: "Insert Image…"
                    ) {
                        appDelegate.addPhoto(to: note.id)
                    }

                    iconAction(
                        systemName: "square.and.arrow.up",
                        help: "Export Note…"
                    ) {
                        appDelegate.exportNote(id: note.id)
                    }

                    Spacer(minLength: 4)

                    iconAction(
                        systemName: "trash",
                        tint: .red.opacity(0.85),
                        disabled: note.isFrozen,
                        help: note.isFrozen ? "Unfreeze before deleting" : "Move to Trash"
                    ) {
                        appDelegate.moveNoteToTrash(note.id)
                    }
                }
            }

            Divider()

            // Minimal Footer Bar
            HStack(spacing: 6) {
                Button(action: appDelegate.openNoteWindowCount > 0 ? appDelegate.hideAllNotes : appDelegate.showAllNotes) {
                    Label(appDelegate.openNoteWindowCount > 0 ? "Hide All" : "Show All",
                          systemImage: appDelegate.openNoteWindowCount > 0 ? "eye.slash" : "eye")
                        .font(.caption)
                }
                .buttonStyle(.borderless)
                .foregroundStyle(.secondary)

                Spacer()

                Button(action: appDelegate.showManagerWindow) {
                    Image(systemName: "sidebar.left")
                }
                .buttonStyle(.borderless)
                .foregroundStyle(.secondary)
                .help("Notes Manager (⌘⇧F)")

                Button(action: appDelegate.showSettingsWindow) {
                    Image(systemName: "gearshape")
                }
                .buttonStyle(.borderless)
                .foregroundStyle(.secondary)
                .help("Settings & App Doctor")

                Button(action: appDelegate.quitApp) {
                    Image(systemName: "power")
                }
                .buttonStyle(.borderless)
                .foregroundStyle(.secondary)
                .help("Quit Floats")
            }
        }
        .padding(12)
        .frame(width: 288)
    }

    private func windowRow(for note: FloatNote) -> some View {
        let isOpen = appDelegate.openWindowIDs.contains(note.id)
        let isSelected = (selectedNote?.id == note.id)

        return HStack(spacing: 8) {
            // Color swatch + active/background status dot
            ZStack(alignment: .bottomTrailing) {
                RoundedRectangle(cornerRadius: 4, style: .continuous)
                    .fill(Color(hex: note.backgroundHex ?? "#FFF4D6"))
                    .frame(width: 16, height: 16)
                    .overlay(
                        RoundedRectangle(cornerRadius: 4, style: .continuous)
                            .stroke(Color.primary.opacity(0.18), lineWidth: 0.75)
                    )
                Circle()
                    .fill(isOpen ? Color.green : Color.secondary.opacity(0.45))
                    .frame(width: 6, height: 6)
                    .offset(x: 2, y: 2)
            }

            VStack(alignment: .leading, spacing: 1) {
                Text(note.title)
                    .font(.caption.weight(isSelected ? .semibold : .regular))
                    .lineLimit(1)
                Text(isOpen ? "Active window" : "In background")
                    .font(.system(size: 9.5))
                    .foregroundStyle(.secondary)
            }

            Spacer(minLength: 4)

            if note.isPinned {
                Image(systemName: "pin.fill")
                    .font(.system(size: 9))
                    .foregroundStyle(.orange.opacity(0.85))
            }
            if note.isFrozen {
                Image(systemName: "snowflake")
                    .font(.system(size: 9))
                    .foregroundStyle(.cyan)
            }
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 6)
        .background(
            RoundedRectangle(cornerRadius: 7, style: .continuous)
                .fill(isSelected ? Color.accentColor.opacity(0.16) : Color.primary.opacity(0.03))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 7, style: .continuous)
                .stroke(isSelected ? Color.accentColor.opacity(0.45) : Color.clear, lineWidth: 1)
        )
        .contentShape(Rectangle())
        .onTapGesture {
            appDelegate.selectNote(note.id)
        }
        .onTapGesture(count: 2) {
            appDelegate.showNote(note.id)
        }
    }

    private func iconAction(
        systemName: String,
        tint: Color? = nil,
        disabled: Bool = false,
        help: String,
        action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            Image(systemName: systemName)
                .font(.system(size: 12, weight: .medium))
                .foregroundStyle(disabled ? Color.secondary.opacity(0.35) : (tint ?? Color.primary.opacity(0.85)))
                .frame(width: 28, height: 26)
                .background(
                    RoundedRectangle(cornerRadius: 6, style: .continuous)
                        .fill(Color.primary.opacity(0.05))
                )
        }
        .buttonStyle(.plain)
        .disabled(disabled)
        .help(help)
    }
}
