import AppKit
import Foundation
import SwiftUI

enum FloatsSettingsPane: String, CaseIterable, Identifiable {
    case appearance
    case newNotes
    case behavior
    case diagnostics
    case about

    var id: String { rawValue }

    var title: String {
        switch self {
        case .appearance: "Appearance"
        case .newNotes: "New Notes"
        case .behavior: "Behavior"
        case .diagnostics: "App Doctor"
        case .about: "About"
        }
    }

    var symbol: String {
        switch self {
        case .appearance: "paintpalette"
        case .newNotes: "note.text"
        case .behavior: "macwindow"
        case .diagnostics: "stethoscope"
        case .about: "info.circle"
        }
    }
}

extension Notification.Name {
    static let floatsSettingsPaneChanged = Notification.Name("FloatsSettingsPaneChanged")
}

struct FloatsSettingsView: View {
    @ObservedObject var store: NoteStore
    let offScreenCount: () -> Int
    let fixOffScreenWindows: () -> Void
    let exportBackup: () -> Void

    @AppStorage("Floats.settingsPane") private var selectedPaneValue = FloatsSettingsPane.appearance.rawValue

    private var selectedPane: FloatsSettingsPane {
        FloatsSettingsPane(rawValue: selectedPaneValue) ?? .appearance
    }

    private var paneSelection: Binding<FloatsSettingsPane?> {
        Binding(
            get: { selectedPane },
            set: {
                let next = ($0 ?? .appearance).rawValue
                if selectedPaneValue != next {
                    selectedPaneValue = next
                    postSelectedPane()
                }
            }
        )
    }

    var body: some View {
        NavigationSplitView {
            List(selection: paneSelection) {
                Section("Floats") {
                    ForEach(FloatsSettingsPane.allCases) { pane in
                        Label(pane.title, systemImage: pane.symbol)
                            .tag(pane)
                    }
                }
            }
            .listStyle(.sidebar)
            .navigationTitle("Settings")
            .navigationSplitViewColumnWidth(min: 185, ideal: 210, max: 245)
        } detail: {
            Group {
                switch selectedPane {
                case .appearance:
                    AppearanceSettingsPane()
                case .newNotes:
                    NewNotesSettingsPane()
                case .behavior:
                    BehaviorSettingsPane()
                case .diagnostics:
                    DiagnosticsSettingsPane(
                        store: store,
                        offScreenCount: offScreenCount,
                        fixOffScreenWindows: fixOffScreenWindows,
                        exportBackup: exportBackup
                    )
                case .about:
                    AboutSettingsPane()
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            .navigationTitle(selectedPane.title)
        }
        .navigationSplitViewStyle(.balanced)
        .frame(minWidth: 760, minHeight: 520)
        .onAppear { postSelectedPane() }
    }

    private func postSelectedPane() {
        NotificationCenter.default.post(name: .floatsSettingsPaneChanged, object: selectedPaneValue)
    }
}

private struct NoteColorPreset: Identifiable {
    let name: String
    let hex: String
    var id: String { hex }
}

private struct AppearanceSettingsPane: View {
    @AppStorage("Floats.translucentNotes") private var translucentNotes = true
    @AppStorage("Floats.noteOpacity") private var noteOpacity = 0.94
    @AppStorage("Floats.noteBackgroundHex") private var noteBackgroundHex = "#FFF4D6"
    @AppStorage("Floats.defaultTextColor") private var defaultTextColor = "#242424"

    private let presets = [
        NoteColorPreset(name: "Yellow", hex: "#FFF4D6"),
        NoteColorPreset(name: "White", hex: "#F7F8FA"),
        NoteColorPreset(name: "Blue", hex: "#EAF3FF"),
        NoteColorPreset(name: "Green", hex: "#EAF5EC"),
        NoteColorPreset(name: "Pink", hex: "#FCEAF1"),
        NoteColorPreset(name: "Lavender", hex: "#F1ECFA")
    ]

    var body: some View {
        Form {
            Section("Default note color") {
                ColorPicker("Custom fill", selection: colorBinding($noteBackgroundHex), supportsOpacity: false)

                HStack(alignment: .top, spacing: 12) {
                    ForEach(presets) { preset in
                        Button {
                            noteBackgroundHex = preset.hex
                        } label: {
                            VStack(spacing: 6) {
                                Circle()
                                    .fill(Color(hex: preset.hex))
                                    .frame(width: 34, height: 34)
                                    .overlay {
                                        Circle().stroke(
                                            noteBackgroundHex == preset.hex ? Color.accentColor : Color.secondary.opacity(0.35),
                                            lineWidth: noteBackgroundHex == preset.hex ? 2 : 1
                                        )
                                    }
                                Text(preset.name).font(.caption)
                            }
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel("Set note color to \(preset.name)")
                    }
                }
                .padding(.vertical, 4)
            }

            Section("Transparency") {
                Toggle("Blend with macOS material", isOn: $translucentNotes)
                VStack(alignment: .leading, spacing: 6) {
                    HStack {
                        Text("Background opacity")
                        Spacer()
                        Text("\(Int((1 - noteOpacity) * 100))% transparent · \(Int(noteOpacity * 100))% opaque")
                            .monospacedDigit()
                            .foregroundStyle(.secondary)
                    }
                    Slider(value: $noteOpacity, in: 0.35...1.0, step: 0.02)
                        .accessibilityLabel("Note background opacity")
                }
            }

            Section("Preview") {
                RoundedRectangle(cornerRadius: 14)
                    .fill(Color(hex: noteBackgroundHex).opacity(noteOpacity))
                    .overlay(alignment: .leading) {
                        Text("A Float note")
                            .padding(.horizontal, 16)
                            .foregroundStyle(Color(hex: defaultTextColor))
                    }
                    .frame(height: 64)
                    .background {
                        if translucentNotes {
                            RoundedRectangle(cornerRadius: 14)
                                .fill(.regularMaterial)
                                .opacity(1 - noteOpacity)
                        }
                    }
                    .clipShape(RoundedRectangle(cornerRadius: 14))
            }
        }
        .formStyle(.grouped)
        .padding(20)
    }
}

private struct NewNotesSettingsPane: View {
    @AppStorage("Floats.defaultFont") private var defaultFont = "Avenir Next"
    @AppStorage("Floats.defaultFontSize") private var defaultFontSize = 16.0
    @AppStorage("Floats.defaultTextColor") private var defaultTextColor = "#242424"

    private let fonts = ["Avenir Next", "Helvetica Neue", "Georgia", "Menlo", "Noteworthy", "SF Mono"]

    var body: some View {
        Form {
            Section("New note defaults") {
                Picker("Font", selection: $defaultFont) {
                    ForEach(fonts, id: \.self) { Text($0) }
                }
                ColorPicker("Text color", selection: colorBinding($defaultTextColor), supportsOpacity: false)
                HStack {
                    Text("Font size")
                    Slider(value: $defaultFontSize, in: 12...32, step: 1)
                    Text("\(Int(defaultFontSize)) pt")
                        .monospacedDigit()
                        .frame(width: 48, alignment: .trailing)
                }
            }

            Section("Per-note controls") {
                Text("These defaults apply to new notes. Right-click any note or open Notes Manager to customize its font, size, text color, and paper color independently.")
                    .foregroundStyle(.secondary)
            }
        }
        .formStyle(.grouped)
        .padding(20)
    }
}

private struct BehaviorSettingsPane: View {
    @AppStorage("Floats.keepNotesOnTop") private var keepNotesOnTop = true
    @AppStorage("Floats.showNotesOnAllSpaces") private var showNotesOnAllSpaces = true

    var body: some View {
        Form {
            Section("Floating windows") {
                Toggle("Pin new notes above other windows by default", isOn: $keepNotesOnTop)
                Toggle("Show notes on all desktops and full-screen Spaces", isOn: $showNotesOnAllSpaces)
            }

            Section {
                Text("You can also pin or unpin individual notes from their right-click menu, the menu bar, or Notes Manager.")
                    .foregroundStyle(.secondary)
            }
        }
        .formStyle(.grouped)
        .padding(20)
    }
}

@MainActor
private final class DiagnosticsState: ObservableObject {
    @Published var issues: [FloatsDiagnosticIssue] = []
    @Published var statusMessage: String = ""
}

private struct DiagnosticsSettingsPane: View {
    @ObservedObject var store: NoteStore
    @StateObject private var ui = DiagnosticsState()
    let offScreenCount: () -> Int
    let fixOffScreenWindows: () -> Void
    let exportBackup: () -> Void

    var body: some View {
        Form {
            Section("Local-Only Health Check (No Network or System Permissions)") {
                HStack(spacing: 10) {
                    Button("Run Health Check", systemImage: "stethoscope") {
                        refreshCheck()
                    }
                    .buttonStyle(.borderedProminent)

                    Button("Fix Safe Issues", systemImage: "wrench.and.screwdriver") {
                        fixOffScreenWindows()
                        let fixed = store.repairSafeIssues()
                        refreshCheck()
                        ui.statusMessage = fixed > 0 ? "Fixed \(fixed) safe issue(s) and aligned windows." : "All checks look clean."
                    }

                    Button("Backup JSON…", systemImage: "externaldrive.badge.plus", action: exportBackup)
                }

                if !ui.statusMessage.isEmpty {
                    Text(ui.statusMessage)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }

            Section("Results") {
                ForEach(ui.issues) { issue in
                    HStack(alignment: .top, spacing: 10) {
                        Image(systemName: issue.severity == .ok ? "checkmark.circle.fill" : "exclamationmark.triangle.fill")
                            .foregroundStyle(issue.severity == .ok ? .green : .orange)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(issue.title).font(.headline)
                            Text(issue.detail).font(.caption).foregroundStyle(.secondary)
                        }
                    }
                    .padding(.vertical, 2)
                }
            }
        }
        .formStyle(.grouped)
        .padding(20)
        .onAppear { refreshCheck() }
    }

    private func refreshCheck() {
        ui.issues = store.runDiagnostics(offScreenWindowCount: offScreenCount())
    }
}

private struct AboutSettingsPane: View {
    private var version: String {
        Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "2.0"
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Label("Floats", systemImage: "note.text")
                .font(.largeTitle.weight(.semibold))
            Text("Keep notes and reference photos in independent floating windows on macOS.")
            Label("Your notes and photos stay 100% local on this Mac — no network or Accessibility permissions required.", systemImage: "lock.shield")
                .foregroundStyle(.secondary)
            Text("Version \(version) (Apple Silicon M4 Ready)")
                .font(.caption)
                .foregroundStyle(.tertiary)
            Spacer()
        }
        .padding(28)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }
}

private func colorBinding(_ hexValue: Binding<String>) -> Binding<Color> {
    Binding(
        get: { Color(hex: hexValue.wrappedValue) },
        set: { hexValue.wrappedValue = hexString(from: $0) }
    )
}

private func hexString(from color: Color) -> String {
    guard let rgb = NSColor(color).usingColorSpace(.sRGB) else { return "#FFF4D6" }
    let red = Int((rgb.redComponent * 255).rounded())
    let green = Int((rgb.greenComponent * 255).rounded())
    let blue = Int((rgb.blueComponent * 255).rounded())
    return String(format: "#%02X%02X%02X", red, green, blue)
}
