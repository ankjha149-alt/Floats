import AppKit
import SwiftUI

@MainActor
final class NotesManagerState: ObservableObject {
    @Published var searchText = ""
    @Published var selectedNoteID: UUID?
}

struct NotesManagerView: View {
    @ObservedObject var store: NoteStore
    @StateObject private var ui = NotesManagerState()
    let newNote: () -> Void
    let showNote: (UUID) -> Void
    let deleteNote: (UUID) -> Void
    let exportPDF: (FloatNote) -> Void
    let exportPNG: (FloatNote) -> Void
    let exportBackup: () -> Void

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
    private let sizes: [Double] = [12, 14, 16, 18, 20, 24, 28, 32]

    private var filteredNotes: [FloatNote] {
        let sorted = store.notes.sorted { $0.updatedAt > $1.updatedAt }
        let q = ui.searchText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !q.isEmpty else { return sorted }
        return sorted.filter { $0.text.localizedCaseInsensitiveContains(q) || $0.title.localizedCaseInsensitiveContains(q) }
    }

    private var selectedNote: FloatNote? {
        if let id = ui.selectedNoteID, let n = store.note(id: id) { return n }
        return filteredNotes.first
    }

    var body: some View {
        NavigationSplitView {
            VStack(spacing: 0) {
                HStack(spacing: 8) {
                    Image(systemName: "magnifyingglass").foregroundStyle(.secondary)
                    TextField("Search notes…", text: $ui.searchText).textFieldStyle(.plain)
                    if !ui.searchText.isEmpty {
                        Button { ui.searchText = "" } label: {
                            Image(systemName: "xmark.circle.fill").foregroundStyle(.secondary)
                        }.buttonStyle(.plain)
                    }
                }
                .padding(.horizontal, 10)
                .padding(.vertical, 7)
                .background(RoundedRectangle(cornerRadius: 8).fill(Color.primary.opacity(0.07)))
                .padding(12)

                Divider()

                if filteredNotes.isEmpty {
                    VStack(spacing: 8) {
                        Image(systemName: "tray").font(.title).foregroundStyle(.secondary)
                        Text("No Notes Found").font(.headline)
                        Button("New Note", action: newNote).buttonStyle(.borderedProminent)
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                } else {
                    List(filteredNotes, selection: $ui.selectedNoteID) { note in
                        HStack(spacing: 10) {
                            RoundedRectangle(cornerRadius: 6)
                                .fill(Color(hex: note.backgroundHex ?? "#FFF4D6"))
                                .frame(width: 24, height: 24)
                                .overlay(RoundedRectangle(cornerRadius: 6).stroke(Color.primary.opacity(0.15), lineWidth: 1))
                            VStack(alignment: .leading, spacing: 2) {
                                Text(note.title).font(.headline).lineLimit(1)
                                HStack(spacing: 6) {
                                    if !note.imageFilenames.isEmpty {
                                        Label("\(note.imageFilenames.count)", systemImage: "photo").font(.caption2)
                                    }
                                    if note.isPinned {
                                        Image(systemName: "pin.fill").font(.caption2).foregroundStyle(.orange)
                                    }
                                    if note.isFrozen {
                                        Image(systemName: "snowflake").font(.caption2).foregroundStyle(.cyan)
                                    }
                                    Text(note.updatedAt.formatted(date: .abbreviated, time: .shortened))
                                        .font(.caption2).foregroundStyle(.secondary)
                                }
                            }
                            Spacer()
                        }
                        .padding(.vertical, 3)
                        .tag(note.id)
                        .onTapGesture(count: 2) { showNote(note.id) }
                    }
                    .listStyle(.sidebar)
                }

                Divider()
                HStack {
                    Button(action: newNote) { Label("New", systemImage: "plus") }
                    Spacer()
                    Button(action: exportBackup) { Label("Backup JSON", systemImage: "externaldrive.badge.plus") }
                }
                .padding(10)
            }
            .navigationSplitViewColumnWidth(min: 230, ideal: 260, max: 320)
        } detail: {
            if let note = selectedNote {
                ScrollView {
                    VStack(alignment: .leading, spacing: 18) {
                        HStack {
                            VStack(alignment: .leading, spacing: 3) {
                                Text(note.title).font(.title2.weight(.semibold)).lineLimit(1)
                                Text("Updated \(note.updatedAt.formatted(date: .abbreviated, time: .shortened))")
                                    .font(.caption).foregroundStyle(.secondary)
                            }
                            Spacer()
                            Button("Open Window") { showNote(note.id) }.buttonStyle(.borderedProminent)
                            Menu("Export") {
                                Button("Export PDF…") { exportPDF(note) }
                                Button("Export PNG…") { exportPNG(note) }
                            }
                            Button(role: .destructive) {
                                deleteNote(note.id)
                                if ui.selectedNoteID == note.id { ui.selectedNoteID = filteredNotes.first(where: { $0.id != note.id })?.id }
                            } label: { Image(systemName: "trash") }
                                .disabled(note.isFrozen)
                                .help(note.isFrozen ? "Unfreeze note before deleting" : "Delete note")
                        }

                        // Preview
                        VStack(alignment: .leading, spacing: 10) {
                            if let firstImg = note.imageFilenames.first, let nsImg = store.image(for: firstImg) {
                                Image(nsImage: nsImg)
                                    .resizable()
                                    .scaledToFit()
                                    .frame(maxHeight: 200)
                                    .clipShape(RoundedRectangle(cornerRadius: 10))
                            }
                            Text(note.text.isEmpty ? "Empty note" : note.text)
                                .font(.custom(note.fontName, size: min(note.fontSize, 20)))
                                .foregroundStyle(Color(hex: note.colorHex))
                                .frame(maxWidth: .infinity, alignment: .leading)
                        }
                        .padding(16)
                        .background(RoundedRectangle(cornerRadius: 12).fill(Color(hex: note.backgroundHex ?? "#FFF4D6")))
                        .overlay(RoundedRectangle(cornerRadius: 12).stroke(Color.primary.opacity(0.12), lineWidth: 1))

                        // Per-note customization
                        GroupBox("Per-Note Appearance & Behavior") {
                            VStack(alignment: .leading, spacing: 12) {
                                HStack(spacing: 12) {
                                    Menu("Font: \(note.fontName)") {
                                        ForEach(fonts, id: \.self) { f in
                                            Button(f) { var n = note; n.fontName = f; store.update(n) }
                                        }
                                    }
                                    Menu("Size: \(Int(note.fontSize)) pt") {
                                        ForEach(sizes, id: \.self) { s in
                                            Button("\(Int(s)) pt") { var n = note; n.fontSize = s; store.update(n) }
                                        }
                                    }
                                    Menu("Text Color") {
                                        ForEach(textColors, id: \.0) { c in
                                            Button(c.0) { var n = note; n.colorHex = c.1; store.update(n) }
                                        }
                                    }
                                    Menu("Paper") {
                                        ForEach(paperPresets, id: \.0) { p in
                                            Button(p.0) {
                                                var n = note
                                                n.backgroundHex = p.1
                                                if p.1 == "#1F2228" && n.colorHex == "#242424" { n.colorHex = "#F5F6F8" }
                                                store.update(n)
                                            }
                                        }
                                    }
                                }
                                .disabled(note.isFrozen)

                                HStack(spacing: 16) {
                                    Toggle("Pin above other apps", isOn: Binding(
                                        get: { note.isPinned },
                                        set: { var n = note; n.isPinned = $0; store.update(n) }
                                    ))
                                    .disabled(note.isFrozen)

                                    Toggle("Freeze (lock note)", isOn: Binding(
                                        get: { note.isFrozen },
                                        set: { var n = note; n.isFrozen = $0; store.update(n) }
                                    ))
                                }
                            }
                            .padding(8)
                            .frame(maxWidth: .infinity, alignment: .leading)
                        }
                    }
                    .padding(22)
                }
            } else {
                VStack(spacing: 10) {
                    Image(systemName: "note.text").font(.system(size: 40)).foregroundStyle(.secondary)
                    Text("Select a note to inspect or customize it.").foregroundStyle(.secondary)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .frame(minWidth: 760, minHeight: 490)
        .onAppear {
            if ui.selectedNoteID == nil { ui.selectedNoteID = filteredNotes.first?.id }
        }
    }
}
