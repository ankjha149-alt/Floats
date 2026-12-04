import AppKit
import SwiftUI

enum ManagerScope: String, CaseIterable {
    case all = "All"
    case pinned = "Pinned"
    case trash = "Trash"
}

@MainActor
final class NotesManagerState: ObservableObject {
    @Published var searchText = ""
    @Published var scope: ManagerScope = .all
    @Published var selectedColorFilter: String? = nil
    @Published var selectedTagFilter: String? = nil
    @Published var selectedNoteID: UUID?
}

struct NotesManagerView: View {
    @ObservedObject var store: NoteStore
    @StateObject private var ui = NotesManagerState()
    let newNote: () -> Void
    let showNote: (UUID) -> Void
    let trashNote: (UUID) -> Void
    let duplicateNote: (UUID) -> Void
    let exportNote: (FloatNote) -> Void
    let exportBackup: () -> Void
    let importBackup: () -> Void

    @AppStorage("Floats.noteCornerRadius") private var noteCornerRadius = 16.0
    @AppStorage("Floats.noteBackgroundHex") private var defaultBgHex = "#FFF4D6"

    private let fonts = ["Avenir Next", "Helvetica Neue", "Georgia", "Menlo", "Noteworthy", "SF Mono"]
    private let textColors: [(String, String)] = [
        ("Charcoal", "#242424"), ("White", "#FFFFFF"), ("Blue", "#174EA6"),
        ("Red", "#A12622"), ("Green", "#28623A"), ("Purple", "#633B83"), ("Amber", "#B45309")
    ]
    private let paperPresets: [(String, String?)] = [
        ("Default", nil), ("Yellow", "#FFF4D6"), ("White", "#F7F8FA"),
        ("Blue", "#EAF3FF"), ("Green", "#EAF5EC"), ("Pink", "#FCEAF1"),
        ("Lavender", "#F1ECFA"), ("Dark", "#1F2228")
    ]
    private let filterSwatches: [String] = ["#FFF4D6", "#F7F8FA", "#EAF3FF", "#EAF5EC", "#FCEAF1", "#F1ECFA", "#1F2228"]
    private let sizes: [Double] = [12, 14, 16, 18, 20, 24, 28, 32]

    private var filteredNotes: [FloatNote] {
        let base: [FloatNote]
        switch ui.scope {
        case .all:
            base = store.notes.sorted { $0.updatedAt > $1.updatedAt }
        case .pinned:
            base = store.notes.filter(\.isPinned).sorted { $0.updatedAt > $1.updatedAt }
        case .trash:
            base = store.trashedNotes.sorted { ($0.deletedAt ?? $0.updatedAt) > ($1.deletedAt ?? $1.updatedAt) }
        }

        let q = ui.searchText.trimmingCharacters(in: .whitespacesAndNewlines)
        return base.filter { note in
            if !q.isEmpty && !note.text.localizedCaseInsensitiveContains(q) && !note.title.localizedCaseInsensitiveContains(q) {
                return false
            }
            if ui.scope != .trash {
                if let colorFilter = ui.selectedColorFilter, (note.backgroundHex ?? defaultBgHex) != colorFilter {
                    return false
                }
                if let tagFilter = ui.selectedTagFilter, !note.tags.contains(tagFilter) {
                    return false
                }
            }
            return true
        }
    }

    private var selectedNote: FloatNote? {
        if let id = ui.selectedNoteID, let n = filteredNotes.first(where: { $0.id == id }) { return n }
        return filteredNotes.first
    }

    var body: some View {
        HStack(spacing: 0) {
            // Frosted Glass Sidebar
            VStack(spacing: 0) {
                Spacer().frame(height: 30)

                // Sidebar Header
                HStack(spacing: 8) {
                    Text("Notes")
                        .font(.title3.weight(.bold))
                    Text("\(store.notes.count)")
                        .font(.caption2.weight(.semibold))
                        .foregroundStyle(.secondary)
                        .padding(.horizontal, 7)
                        .padding(.vertical, 2)
                        .background(Capsule().fill(Color.primary.opacity(0.08)))
                    Spacer()
                    Button(action: newNote) {
                        Image(systemName: "plus")
                            .font(.system(size: 12, weight: .bold))
                            .frame(width: 26, height: 24)
                    }
                    .buttonStyle(.borderedProminent)
                    .controlSize(.small)
                    .help("New Note (⌘⇧N)")
                }
                .padding(.horizontal, 14)
                .padding(.bottom, 10)

                // Search Pill
                HStack(spacing: 7) {
                    Image(systemName: "magnifyingglass")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    TextField("Search notes or #tags…", text: $ui.searchText)
                        .textFieldStyle(.plain)
                        .font(.subheadline)
                    if !ui.searchText.isEmpty {
                        Button { ui.searchText = "" } label: {
                            Image(systemName: "xmark.circle.fill")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                        .buttonStyle(.plain)
                    }
                }
                .padding(.horizontal, 10)
                .padding(.vertical, 7)
                .background(RoundedRectangle(cornerRadius: 9, style: .continuous).fill(Color.primary.opacity(0.07)))
                .padding(.horizontal, 12)
                .padding(.bottom, 10)

                // Scope Tabs
                HStack(spacing: 4) {
                    scopePill(.all, label: "All")
                    scopePill(.pinned, label: "Pinned")
                    scopePill(.trash, label: "Trash (\(store.trashedNotes.count))")
                }
                .padding(3)
                .background(RoundedRectangle(cornerRadius: 9, style: .continuous).fill(Color.primary.opacity(0.06)))
                .padding(.horizontal, 12)
                .padding(.bottom, 10)

                // Color & Tag Filters
                if ui.scope != .trash {
                    VStack(alignment: .leading, spacing: 7) {
                        HStack(spacing: 7) {
                            Button {
                                ui.selectedColorFilter = nil
                            } label: {
                                Text("Any")
                                    .font(.caption2.weight(ui.selectedColorFilter == nil ? .semibold : .regular))
                                    .padding(.horizontal, 7)
                                    .padding(.vertical, 3)
                                    .background(Capsule().fill(ui.selectedColorFilter == nil ? Color.accentColor.opacity(0.22) : Color.primary.opacity(0.05)))
                            }
                            .buttonStyle(.plain)

                            ForEach(filterSwatches, id: \.self) { hex in
                                Button {
                                    ui.selectedColorFilter = (ui.selectedColorFilter == hex) ? nil : hex
                                } label: {
                                    Circle()
                                        .fill(Color(hex: hex))
                                        .frame(width: 15, height: 15)
                                        .overlay(
                                            Circle().stroke(
                                                ui.selectedColorFilter == hex ? Color.accentColor : Color.primary.opacity(0.25),
                                                lineWidth: ui.selectedColorFilter == hex ? 2 : 0.8
                                            )
                                        )
                                }
                                .buttonStyle(.plain)
                            }
                        }

                        if !store.allTags.isEmpty {
                            ScrollView(.horizontal, showsIndicators: false) {
                                HStack(spacing: 5) {
                                    ForEach(store.allTags, id: \.self) { tag in
                                        Button {
                                            ui.selectedTagFilter = (ui.selectedTagFilter == tag) ? nil : tag
                                        } label: {
                                            Text(tag)
                                                .font(.caption2)
                                                .padding(.horizontal, 8)
                                                .padding(.vertical, 3)
                                                .background(Capsule().fill(ui.selectedTagFilter == tag ? Color.accentColor.opacity(0.25) : Color.primary.opacity(0.07)))
                                        }
                                        .buttonStyle(.plain)
                                    }
                                }
                            }
                        }
                    }
                    .padding(.horizontal, 12)
                    .padding(.bottom, 10)
                }

                Divider().opacity(0.6)

                // Note Cards List
                if filteredNotes.isEmpty {
                    VStack(spacing: 10) {
                        Image(systemName: ui.scope == .trash ? "trash" : "note.text")
                            .font(.system(size: 28))
                            .foregroundStyle(.secondary.opacity(0.7))
                        Text(ui.scope == .trash ? "Trash is Empty" : "No Matching Notes")
                            .font(.subheadline.weight(.medium))
                            .foregroundStyle(.secondary)
                        if ui.scope != .trash {
                            Button("Create Note", action: newNote)
                                .buttonStyle(.borderedProminent)
                                .controlSize(.small)
                        }
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                } else {
                    ScrollView(.vertical, showsIndicators: false) {
                        LazyVStack(spacing: 6) {
                            ForEach(filteredNotes) { note in
                                noteListCard(note)
                            }
                        }
                        .padding(10)
                    }
                }

                Divider().opacity(0.6)

                // Sidebar Footer
                HStack(spacing: 8) {
                    if ui.scope == .trash {
                        Button(role: .destructive) {
                            store.emptyTrash()
                            ui.selectedNoteID = nil
                        } label: {
                            Label("Empty Trash", systemImage: "trash")
                                .font(.caption)
                        }
                        .buttonStyle(.borderless)
                        .disabled(store.trashedNotes.isEmpty)
                    } else {
                        Menu {
                            Button("Export JSON Backup…", action: exportBackup)
                            Button("Restore JSON Backup…", action: importBackup)
                        } label: {
                            Label("Backup & Restore", systemImage: "externaldrive")
                                .font(.caption)
                        }
                        .menuStyle(.borderlessButton)
                        .fixedSize()
                    }
                    Spacer()
                }
                .padding(.horizontal, 12)
                .padding(.vertical, 10)
            }
            .frame(width: 274)
            .background(.ultraThinMaterial)

            Divider()

            // Detail Studio Canvas
            if let note = selectedNote {
                detailCanvas(for: note)
            } else {
                VStack(spacing: 12) {
                    Image(systemName: ui.scope == .trash ? "trash" : "note.text")
                        .font(.system(size: 40))
                        .foregroundStyle(.secondary.opacity(0.6))
                    Text(ui.scope == .trash ? "Deleted notes stay recoverable for 30 days." : "Select a note to view, edit, or customize.")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .background(Color(nsColor: .windowBackgroundColor))
            }
        }
        .ignoresSafeArea()
        .frame(minWidth: 780, minHeight: 520)
        .onAppear {
            if ui.selectedNoteID == nil { ui.selectedNoteID = filteredNotes.first?.id }
        }
    }

    private func scopePill(_ scope: ManagerScope, label: String) -> some View {
        let selected = (ui.scope == scope)
        return Button {
            withAnimation(.easeInOut(duration: 0.14)) {
                ui.scope = scope
                ui.selectedNoteID = filteredNotes.first?.id
            }
        } label: {
            Text(label)
                .font(.caption.weight(selected ? .semibold : .regular))
                .foregroundStyle(selected ? .primary : .secondary)
                .frame(maxWidth: .infinity)
                .padding(.vertical, 5)
                .background(
                    RoundedRectangle(cornerRadius: 7, style: .continuous)
                        .fill(selected ? Color.primary.opacity(0.12) : Color.clear)
                )
        }
        .buttonStyle(.plain)
    }

    private func noteListCard(_ note: FloatNote) -> some View {
        let isSelected = (selectedNote?.id == note.id)
        let bgHex = note.backgroundHex ?? defaultBgHex

        return HStack(spacing: 10) {
            RoundedRectangle(cornerRadius: 4, style: .continuous)
                .fill(Color(hex: bgHex))
                .frame(width: 6, height: 36)
                .overlay(
                    RoundedRectangle(cornerRadius: 4, style: .continuous)
                        .stroke(Color.primary.opacity(0.15), lineWidth: 0.5)
                )

            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 5) {
                    Text(note.title)
                        .font(.subheadline.weight(isSelected ? .semibold : .medium))
                        .lineLimit(1)
                    Spacer(minLength: 4)
                    if note.isPinned && ui.scope != .trash {
                        Image(systemName: "pin.fill").font(.system(size: 9)).foregroundStyle(.orange)
                    }
                    if note.isFrozen && ui.scope != .trash {
                        Image(systemName: "snowflake").font(.system(size: 9)).foregroundStyle(.cyan)
                    }
                }

                HStack(spacing: 6) {
                    if !note.imageFilenames.isEmpty {
                        Label("\(note.imageFilenames.count)", systemImage: "photo")
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                    }
                    let ts = (ui.scope == .trash ? note.deletedAt : note.updatedAt) ?? note.updatedAt
                    Text(ts.formatted(date: .abbreviated, time: .shortened))
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                }
            }
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 8)
        .background(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .fill(isSelected ? Color.accentColor.opacity(0.16) : Color.primary.opacity(0.035))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .stroke(isSelected ? Color.accentColor.opacity(0.45) : Color.primary.opacity(0.05), lineWidth: 1)
        )
        .contentShape(Rectangle())
        .onTapGesture { ui.selectedNoteID = note.id }
        .onTapGesture(count: 2) { if ui.scope != .trash { showNote(note.id) } }
    }

    private func detailCanvas(for note: FloatNote) -> some View {
        let paperHex = note.backgroundHex ?? defaultBgHex
        let isLight = NSColor.isLightHex(paperHex)

        return ScrollView(.vertical, showsIndicators: false) {
            VStack(alignment: .leading, spacing: 18) {
                // Header & Primary Actions
                HStack(alignment: .center, spacing: 10) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(note.title)
                            .font(.title2.weight(.bold))
                            .lineLimit(1)
                        if ui.scope == .trash, let deletedAt = note.deletedAt {
                            Text("Deleted \(deletedAt.formatted(date: .abbreviated, time: .shortened)) · auto-clears in 30 days")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        } else {
                            Text("Updated \(note.updatedAt.formatted(date: .abbreviated, time: .shortened))")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                    }

                    Spacer()

                    if ui.scope == .trash {
                        Button("Restore") {
                            store.restoreFromTrash(id: note.id)
                            ui.scope = .all
                            ui.selectedNoteID = note.id
                        }
                        .buttonStyle(.borderedProminent)

                        Button("Delete Forever", role: .destructive) {
                            store.permanentlyDeleteFromTrash(id: note.id)
                            ui.selectedNoteID = filteredNotes.first(where: { $0.id != note.id })?.id
                        }
                        .buttonStyle(.bordered)
                    } else {
                        Button("Open Window") { showNote(note.id) }
                            .buttonStyle(.borderedProminent)

                        Button { duplicateNote(note.id) } label: {
                            Image(systemName: "plus.square.on.square")
                        }
                        .buttonStyle(.bordered)
                        .help("Duplicate Note")

                        Button { exportNote(note) } label: {
                            Image(systemName: "square.and.arrow.up")
                        }
                        .buttonStyle(.bordered)
                        .help("Export Note (PDF / PNG / JPEG)")

                        Button(role: .destructive) {
                            trashNote(note.id)
                            if ui.selectedNoteID == note.id { ui.selectedNoteID = filteredNotes.first(where: { $0.id != note.id })?.id }
                        } label: {
                            Image(systemName: "trash")
                        }
                        .buttonStyle(.bordered)
                        .disabled(note.isFrozen)
                        .help(note.isFrozen ? "Unfreeze before deleting" : "Move to Trash")
                    }
                }
                .padding(.top, 26)

                // Centerpiece Floating Note Preview Card
                VStack(alignment: .leading, spacing: 12) {
                    HStack(spacing: 6) {
                        Circle().fill(Color(hex: "#FF5F56")).frame(width: 9, height: 9)
                        Circle().fill(Color(hex: "#FFBD2E")).frame(width: 9, height: 9)
                        Circle().fill(Color(hex: "#27C93F")).frame(width: 9, height: 9)
                        Spacer()
                        if note.isPinned {
                            Label("Pinned", systemImage: "pin.fill")
                                .font(.caption2.weight(.medium))
                                .foregroundStyle(.orange)
                        }
                        if note.isFrozen {
                            Label("Frozen", systemImage: "snowflake")
                                .font(.caption2.weight(.medium))
                                .foregroundStyle(.cyan)
                        }
                    }

                    if let firstImg = note.imageFilenames.first, let nsImg = store.image(for: firstImg) {
                        Image(nsImage: nsImg)
                            .resizable()
                            .scaledToFit()
                            .frame(maxHeight: 190)
                            .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                    }

                    if ui.scope == .trash || note.isFrozen {
                        Text(note.text.isEmpty ? "Empty note" : note.text)
                            .font(.custom(note.fontName, size: min(note.fontSize, 19)))
                            .foregroundStyle(Color(hex: note.colorHex).opacity(note.text.isEmpty ? 0.5 : 1.0))
                            .frame(maxWidth: .infinity, minHeight: 150, alignment: .topLeading)
                    } else {
                        ZStack(alignment: .topLeading) {
                            TextEditor(text: Binding(
                                get: { note.text },
                                set: { var updated = note; updated.text = $0; store.update(updated, debounce: true) }
                            ))
                            .font(.custom(note.fontName, size: min(note.fontSize, 19)))
                            .foregroundStyle(Color(hex: note.colorHex))
                            .scrollContentBackground(.hidden)
                            .frame(minHeight: 165)

                            if note.text.isEmpty {
                                Text("Start typing here or open the floating window…")
                                    .font(.custom(note.fontName, size: min(note.fontSize, 19)))
                                    .foregroundStyle(isLight ? Color.black.opacity(0.4) : Color.white.opacity(0.45))
                                    .padding(.leading, 5)
                                    .allowsHitTesting(false)
                            }
                        }
                    }
                }
                .padding(18)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(
                    RoundedRectangle(cornerRadius: noteCornerRadius, style: .continuous)
                        .fill(Color(hex: paperHex))
                )
                .overlay(
                    RoundedRectangle(cornerRadius: noteCornerRadius, style: .continuous)
                        .stroke(isLight ? Color.black.opacity(0.14) : Color.white.opacity(0.16), lineWidth: 1)
                )
                .shadow(color: Color.black.opacity(0.22), radius: 14, y: 6)

                // Visual Styling Studio Card
                if ui.scope != .trash {
                    VStack(alignment: .leading, spacing: 14) {
                        HStack {
                            Text("PAPER & INK")
                                .font(.caption2.weight(.semibold))
                                .foregroundStyle(.secondary)
                                .tracking(0.6)
                            Spacer()
                            HStack(spacing: 14) {
                                Toggle("Pin on top", isOn: Binding(
                                    get: { note.isPinned },
                                    set: { var n = note; n.isPinned = $0; store.update(n) }
                                ))
                                .toggleStyle(.switch)
                                .controlSize(.mini)
                                .disabled(note.isFrozen)

                                Toggle("Freeze", isOn: Binding(
                                    get: { note.isFrozen },
                                    set: { var n = note; n.isFrozen = $0; store.update(n) }
                                ))
                                .toggleStyle(.switch)
                                .controlSize(.mini)
                            }
                        }

                        // Paper Swatches
                        HStack(spacing: 8) {
                            Text("Paper")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                                .frame(width: 44, alignment: .leading)
                            ForEach(paperPresets, id: \.0) { preset in
                                let selected = (note.backgroundHex == preset.1)
                                Button {
                                    var n = note
                                    n.backgroundHex = preset.1
                                    if preset.1 == "#1F2228" && n.colorHex == "#242424" { n.colorHex = "#F5F6F8" }
                                    store.update(n)
                                } label: {
                                    Circle()
                                        .fill(Color(hex: preset.1 ?? defaultBgHex))
                                        .frame(width: 20, height: 20)
                                        .overlay(
                                            Circle().stroke(selected ? Color.accentColor : Color.primary.opacity(0.25), lineWidth: selected ? 2.2 : 0.8)
                                        )
                                }
                                .buttonStyle(.plain)
                                .help(preset.0)
                            }
                            Spacer()
                        }
                        .disabled(note.isFrozen)

                        // Text Ink Swatches + Font/Size
                        HStack(spacing: 8) {
                            Text("Ink")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                                .frame(width: 44, alignment: .leading)
                            ForEach(textColors, id: \.0) { c in
                                let selected = (note.colorHex.uppercased() == c.1.uppercased())
                                Button {
                                    var n = note; n.colorHex = c.1; store.update(n)
                                } label: {
                                    Circle()
                                        .fill(Color(hex: c.1))
                                        .frame(width: 18, height: 18)
                                        .overlay(
                                            Circle().stroke(selected ? Color.accentColor : Color.primary.opacity(0.25), lineWidth: selected ? 2.2 : 0.8)
                                        )
                                }
                                .buttonStyle(.plain)
                                .help(c.0)
                            }
                            Spacer()

                            Menu(note.fontName) {
                                ForEach(fonts, id: \.self) { f in
                                    Button(f) { var n = note; n.fontName = f; store.update(n) }
                                }
                            }
                            .controlSize(.small)

                            Menu("\(Int(note.fontSize)) pt") {
                                ForEach(sizes, id: \.self) { s in
                                    Button("\(Int(s)) pt") { var n = note; n.fontSize = s; store.update(n) }
                                }
                            }
                            .controlSize(.small)
                        }
                        .disabled(note.isFrozen)
                    }
                    .padding(16)
                    .background(
                        RoundedRectangle(cornerRadius: 14, style: .continuous)
                            .fill(Color.primary.opacity(0.045))
                    )
                    .overlay(
                        RoundedRectangle(cornerRadius: 14, style: .continuous)
                            .stroke(Color.primary.opacity(0.08), lineWidth: 1)
                    )
                }
            }
            .padding(.horizontal, 24)
            .padding(.bottom, 24)
        }
        .background(Color(nsColor: .windowBackgroundColor))
    }
}
