import AppKit
import Foundation
import ServiceManagement
import SwiftUI

enum FloatsSettingsPane: String, CaseIterable, Identifiable {
    case appearance
    case typography
    case behavior
    case dataHealth

    var id: String { rawValue }

    var title: String {
        switch self {
        case .appearance: "Appearance"
        case .typography: "Typography"
        case .behavior: "Behavior"
        case .dataHealth: "Data & Health"
        }
    }

    var subtitle: String {
        switch self {
        case .appearance: "Shape, paper palette, and frosted glass translucency"
        case .typography: "Default font, size, and ink color for new notes"
        case .behavior: "Startup, window layering, and global shortcuts"
        case .dataHealth: "Local backups and privacy-first App Doctor"
        }
    }

    var symbol: String {
        switch self {
        case .appearance: "paintpalette.fill"
        case .typography: "textformat"
        case .behavior: "macwindow"
        case .dataHealth: "stethoscope"
        }
    }

    var badgeColor: Color {
        switch self {
        case .appearance: Color(hex: "#F59E0B")
        case .typography: Color(hex: "#3B82F6")
        case .behavior: Color(hex: "#8B5CF6")
        case .dataHealth: Color(hex: "#10B981")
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
    let importBackup: () -> Void

    @AppStorage("Floats.settingsPane") private var selectedPaneValue = FloatsSettingsPane.appearance.rawValue

    private var selectedPane: FloatsSettingsPane {
        FloatsSettingsPane(rawValue: selectedPaneValue) ?? .appearance
    }

    private var version: String {
        Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "2.1"
    }

    var body: some View {
        HStack(spacing: 0) {
            // Frosted Glass Sidebar
            VStack(alignment: .leading, spacing: 14) {
                Spacer().frame(height: 28)

                // Brand Badge
                HStack(spacing: 10) {
                    ZStack {
                        RoundedRectangle(cornerRadius: 10, style: .continuous)
                            .fill(
                                LinearGradient(
                                    colors: [Color(hex: "#FBBF24"), Color(hex: "#F59E0B")],
                                    startPoint: .topLeading,
                                    endPoint: .bottomTrailing
                                )
                            )
                            .frame(width: 34, height: 34)
                            .shadow(color: Color(hex: "#F59E0B").opacity(0.35), radius: 6, y: 2)
                        Image(systemName: "note.text")
                            .font(.system(size: 16, weight: .semibold))
                            .foregroundStyle(.white)
                    }
                    VStack(alignment: .leading, spacing: 1) {
                        Text("Floats")
                            .font(.headline)
                        Text("v\(version) · Local")
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                    }
                }
                .padding(.horizontal, 12)
                .padding(.bottom, 4)

                // Navigation Pills
                VStack(spacing: 4) {
                    ForEach(FloatsSettingsPane.allCases) { pane in
                        let isSelected = (pane == selectedPane)
                        Button {
                            selectedPaneValue = pane.rawValue
                            postSelectedPane()
                        } label: {
                            HStack(spacing: 10) {
                                ZStack {
                                    RoundedRectangle(cornerRadius: 7, style: .continuous)
                                        .fill(pane.badgeColor.opacity(isSelected ? 1.0 : 0.85))
                                        .frame(width: 24, height: 24)
                                    Image(systemName: pane.symbol)
                                        .font(.system(size: 12, weight: .semibold))
                                        .foregroundStyle(.white)
                                }
                                Text(pane.title)
                                    .font(.subheadline.weight(isSelected ? .semibold : .regular))
                                    .foregroundStyle(isSelected ? Color.primary : Color.primary.opacity(0.8))
                                Spacer()
                            }
                            .padding(.horizontal, 10)
                            .padding(.vertical, 7)
                            .background(
                                RoundedRectangle(cornerRadius: 9, style: .continuous)
                                    .fill(isSelected ? Color.primary.opacity(0.11) : Color.clear)
                            )
                        }
                        .buttonStyle(.plain)
                    }
                }
                .padding(.horizontal, 8)

                Spacer()

                HStack(spacing: 6) {
                    Image(systemName: "lock.shield.fill")
                        .font(.caption2)
                        .foregroundStyle(.green)
                    Text("100% on-device")
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                }
                .padding(.horizontal, 14)
                .padding(.bottom, 14)
            }
            .frame(width: 204)
            .background(.ultraThinMaterial)

            Divider()

            // Detail Canvas
            ScrollView(.vertical, showsIndicators: false) {
                VStack(alignment: .leading, spacing: 18) {
                    // Clean Header
                    VStack(alignment: .leading, spacing: 3) {
                        Text(selectedPane.title)
                            .font(.title2.weight(.bold))
                        Text(selectedPane.subtitle)
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                    }
                    .padding(.top, 26)

                    switch selectedPane {
                    case .appearance:
                        AppearanceSettingsPane()
                    case .typography:
                        TypographySettingsPane()
                    case .behavior:
                        BehaviorSettingsPane()
                    case .dataHealth:
                        DataHealthSettingsPane(
                            store: store,
                            offScreenCount: offScreenCount,
                            fixOffScreenWindows: fixOffScreenWindows,
                            exportBackup: exportBackup,
                            importBackup: importBackup
                        )
                    }
                }
                .padding(.horizontal, 26)
                .padding(.bottom, 26)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .background(Color(nsColor: .windowBackgroundColor))
        }
        .ignoresSafeArea()
        .frame(minWidth: 720, minHeight: 490)
        .onAppear { postSelectedPane() }
    }

    private func postSelectedPane() {
        NotificationCenter.default.post(name: .floatsSettingsPaneChanged, object: selectedPaneValue)
    }
}

private struct SettingsCard<Content: View>: View {
    let title: String
    @ViewBuilder let content: () -> Content

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(title.uppercased())
                .font(.caption2.weight(.semibold))
                .foregroundStyle(.secondary)
                .tracking(0.6)
            VStack(alignment: .leading, spacing: 12) {
                content()
            }
            .padding(16)
            .frame(maxWidth: .infinity, alignment: .leading)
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
}

private struct NoteColorPreset: Identifiable {
    let name: String
    let hex: String
    var id: String { hex }
}

private struct WindowShapePreset: Identifiable {
    let name: String
    let radius: Double
    var id: Double { radius }
}

private struct AppearanceSettingsPane: View {
    @AppStorage("Floats.translucentNotes") private var translucentNotes = true
    @AppStorage("Floats.noteOpacity") private var noteOpacity = 0.94
    @AppStorage("Floats.noteBackgroundHex") private var noteBackgroundHex = "#FFF4D6"
    @AppStorage("Floats.defaultTextColor") private var defaultTextColor = "#242424"
    @AppStorage("Floats.noteCornerRadius") private var noteCornerRadius = 16.0

    private let colorPresets = [
        NoteColorPreset(name: "Yellow", hex: "#FFF4D6"),
        NoteColorPreset(name: "White", hex: "#F7F8FA"),
        NoteColorPreset(name: "Blue", hex: "#EAF3FF"),
        NoteColorPreset(name: "Green", hex: "#EAF5EC"),
        NoteColorPreset(name: "Pink", hex: "#FCEAF1"),
        NoteColorPreset(name: "Lavender", hex: "#F1ECFA"),
        NoteColorPreset(name: "Dark", hex: "#1F2228")
    ]

    private let shapePresets = [
        WindowShapePreset(name: "Sharp", radius: 6),
        WindowShapePreset(name: "Classic", radius: 14),
        WindowShapePreset(name: "Soft", radius: 20),
        WindowShapePreset(name: "Rounded", radius: 26)
    ]

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            // Live Floating Note Preview Card
            ZStack {
                RoundedRectangle(cornerRadius: 16, style: .continuous)
                    .fill(
                        LinearGradient(
                            colors: [Color.primary.opacity(0.06), Color.primary.opacity(0.02)],
                            startPoint: .topLeading,
                            endPoint: .bottomTrailing
                        )
                    )
                    .overlay(
                        RoundedRectangle(cornerRadius: 16, style: .continuous)
                            .stroke(Color.primary.opacity(0.08), lineWidth: 1)
                    )

                // Realistic Mini Note
                VStack(alignment: .leading, spacing: 8) {
                    HStack(spacing: 5) {
                        Circle().fill(Color(hex: "#FF5F56")).frame(width: 8, height: 8)
                        Circle().fill(Color(hex: "#FFBD2E")).frame(width: 8, height: 8)
                        Circle().fill(Color(hex: "#27C93F")).frame(width: 8, height: 8)
                        Spacer()
                    }
                    Text("Quick thought on M4 Air")
                        .font(.system(size: 13, weight: .medium))
                        .foregroundStyle(Color(hex: NSColor.isLightHex(noteBackgroundHex) ? defaultTextColor : "#F5F6F8"))
                    Text("☐ Ship Floats v2.1")
                        .font(.system(size: 12))
                        .foregroundStyle(Color(hex: NSColor.isLightHex(noteBackgroundHex) ? defaultTextColor : "#F5F6F8").opacity(0.75))
                }
                .padding(14)
                .frame(width: 240, alignment: .leading)
                .background {
                    ZStack {
                        if translucentNotes {
                            RoundedRectangle(cornerRadius: noteCornerRadius, style: .continuous)
                                .fill(.regularMaterial)
                                .opacity(1 - noteOpacity)
                        }
                        RoundedRectangle(cornerRadius: noteCornerRadius, style: .continuous)
                            .fill(Color(hex: noteBackgroundHex).opacity(noteOpacity))
                    }
                }
                .overlay(
                    RoundedRectangle(cornerRadius: noteCornerRadius, style: .continuous)
                        .stroke(NSColor.isLightHex(noteBackgroundHex) ? Color.black.opacity(0.14) : Color.white.opacity(0.18), lineWidth: 0.75)
                )
                .shadow(color: Color.black.opacity(0.22), radius: 14, y: 6)
                .padding(.vertical, 16)
            }

            SettingsCard(title: "Window Shape") {
                HStack(spacing: 12) {
                    ForEach(shapePresets) { preset in
                        let selected = abs(noteCornerRadius - preset.radius) < 1.5
                        Button {
                            withAnimation(.easeInOut(duration: 0.16)) { noteCornerRadius = preset.radius }
                        } label: {
                            VStack(spacing: 6) {
                                RoundedRectangle(cornerRadius: preset.radius * 0.45, style: .continuous)
                                    .fill(Color(hex: noteBackgroundHex).opacity(0.95))
                                    .frame(width: 52, height: 32)
                                    .overlay(
                                        RoundedRectangle(cornerRadius: preset.radius * 0.45, style: .continuous)
                                            .stroke(selected ? Color.accentColor : Color.secondary.opacity(0.3), lineWidth: selected ? 2 : 1)
                                    )
                                Text(preset.name)
                                    .font(.caption.weight(selected ? .semibold : .regular))
                                    .foregroundStyle(selected ? .primary : .secondary)
                            }
                            .frame(maxWidth: .infinity)
                        }
                        .buttonStyle(.plain)
                    }
                }

                Divider().opacity(0.5)

                HStack {
                    Text("Corner radius").font(.subheadline)
                    Slider(value: $noteCornerRadius, in: 4...28, step: 2)
                    Text("\(Int(noteCornerRadius)) px")
                        .font(.caption.monospacedDigit())
                        .foregroundStyle(.secondary)
                        .frame(width: 42, alignment: .trailing)
                }
            }

            SettingsCard(title: "Default Paper & Glass") {
                HStack(spacing: 10) {
                    ForEach(colorPresets) { preset in
                        let selected = (noteBackgroundHex == preset.hex)
                        Button {
                            withAnimation(.easeInOut(duration: 0.14)) { noteBackgroundHex = preset.hex }
                        } label: {
                            VStack(spacing: 5) {
                                Circle()
                                    .fill(Color(hex: preset.hex))
                                    .frame(width: 28, height: 28)
                                    .overlay(
                                        Circle().stroke(selected ? Color.accentColor : Color.secondary.opacity(0.35), lineWidth: selected ? 2.2 : 1)
                                    )
                                Text(preset.name)
                                    .font(.caption2)
                                    .foregroundStyle(selected ? .primary : .secondary)
                            }
                        }
                        .buttonStyle(.plain)
                    }
                    Spacer()
                    ColorPicker("", selection: colorBinding($noteBackgroundHex), supportsOpacity: false)
                        .labelsHidden()
                        .help("Custom paper color")
                }

                Divider().opacity(0.5)

                Toggle("Blend with macOS frosted glass", isOn: $translucentNotes)
                HStack {
                    Text("Opacity").font(.subheadline)
                    Slider(value: $noteOpacity, in: 0.40...1.0, step: 0.02)
                    Text("\(Int(noteOpacity * 100))%")
                        .font(.caption.monospacedDigit())
                        .foregroundStyle(.secondary)
                        .frame(width: 40, alignment: .trailing)
                }
            }
        }
    }
}

private struct TypographySettingsPane: View {
    @AppStorage("Floats.defaultFont") private var defaultFont = "Avenir Next"
    @AppStorage("Floats.defaultFontSize") private var defaultFontSize = 16.0
    @AppStorage("Floats.defaultTextColor") private var defaultTextColor = "#242424"
    @AppStorage("Floats.noteBackgroundHex") private var noteBackgroundHex = "#FFF4D6"

    private let fonts = ["Avenir Next", "Helvetica Neue", "Georgia", "Menlo", "Noteworthy", "SF Mono"]

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            SettingsCard(title: "Live Type Specimen") {
                Text("The quick brown fox floats above every window.")
                    .font(.custom(defaultFont, size: min(defaultFontSize, 24)))
                    .foregroundStyle(Color(hex: defaultTextColor))
                    .padding(14)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(
                        RoundedRectangle(cornerRadius: 10, style: .continuous)
                            .fill(Color(hex: noteBackgroundHex))
                    )
            }

            SettingsCard(title: "New Note Defaults") {
                HStack {
                    Text("Font family").font(.subheadline)
                    Spacer()
                    Picker("", selection: $defaultFont) {
                        ForEach(fonts, id: \.self) { Text($0) }
                    }
                    .labelsHidden()
                    .frame(width: 180)
                }

                Divider().opacity(0.5)

                HStack {
                    Text("Ink color").font(.subheadline)
                    Spacer()
                    ColorPicker("", selection: colorBinding($defaultTextColor), supportsOpacity: false)
                        .labelsHidden()
                }

                Divider().opacity(0.5)

                HStack {
                    Text("Font size").font(.subheadline)
                    Slider(value: $defaultFontSize, in: 12...32, step: 1)
                    Text("\(Int(defaultFontSize)) pt")
                        .font(.caption.monospacedDigit())
                        .foregroundStyle(.secondary)
                        .frame(width: 42, alignment: .trailing)
                }
            }
        }
    }
}

@MainActor
private final class LaunchAtLoginState: ObservableObject {
    @Published var isEnabled: Bool = (SMAppService.mainApp.status == .enabled)
    func setEnabled(_ enabled: Bool) {
        do {
            if enabled {
                try SMAppService.mainApp.register()
            } else {
                try SMAppService.mainApp.unregister()
            }
            isEnabled = (SMAppService.mainApp.status == .enabled)
        } catch {
            isEnabled = (SMAppService.mainApp.status == .enabled)
        }
    }
}

private struct BehaviorSettingsPane: View {
    @AppStorage("Floats.keepNotesOnTop") private var keepNotesOnTop = true
    @AppStorage("Floats.showNotesOnAllSpaces") private var showNotesOnAllSpaces = true
    @AppStorage("Floats.globalHotkeysEnabled") private var globalHotkeysEnabled = true
    @StateObject private var loginState = LaunchAtLoginState()

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            SettingsCard(title: "Startup & Floating Windows") {
                Toggle("Launch Floats at login", isOn: Binding(
                    get: { loginState.isEnabled },
                    set: { loginState.setEnabled($0) }
                ))
                Divider().opacity(0.5)
                Toggle("Pin new notes on top by default", isOn: $keepNotesOnTop)
                Divider().opacity(0.5)
                Toggle("Show notes across all desktops and full-screen Spaces", isOn: $showNotesOnAllSpaces)
            }

            SettingsCard(title: "Global Shortcuts") {
                Toggle("Enable global shortcuts from any app", isOn: $globalHotkeysEnabled)
                HStack(spacing: 12) {
                    shortcutPill(keys: "⌘ ⇧ N", label: "New Note")
                    shortcutPill(keys: "⌘ ⇧ F", label: "Notes Manager")
                }
                .opacity(globalHotkeysEnabled ? 1 : 0.45)
                Text("Uses native macOS Carbon hotkeys — zero Accessibility permissions needed.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
    }

    private func shortcutPill(keys: String, label: String) -> some View {
        HStack(spacing: 8) {
            Text(keys)
                .font(.caption.weight(.semibold).monospaced())
                .padding(.horizontal, 8)
                .padding(.vertical, 4)
                .background(RoundedRectangle(cornerRadius: 6, style: .continuous).fill(Color.primary.opacity(0.09)))
            Text(label)
                .font(.caption)
                .foregroundStyle(.secondary)
        }
    }
}

@MainActor
private final class DiagnosticsState: ObservableObject {
    @Published var issues: [FloatsDiagnosticIssue] = []
    @Published var statusMessage: String = ""
}

private struct DataHealthSettingsPane: View {
    @ObservedObject var store: NoteStore
    @StateObject private var ui = DiagnosticsState()
    let offScreenCount: () -> Int
    let fixOffScreenWindows: () -> Void
    let exportBackup: () -> Void
    let importBackup: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            SettingsCard(title: "Backups & Recovery") {
                HStack(spacing: 10) {
                    Button(action: exportBackup) {
                        Label("Export JSON Backup…", systemImage: "externaldrive.badge.plus")
                    }
                    .buttonStyle(.borderedProminent)

                    Button(action: importBackup) {
                        Label("Restore Backup…", systemImage: "arrow.counterclockwise")
                    }
                    .buttonStyle(.bordered)
                }
                Text("Floats also keeps up to 5 automatic rolling local snapshots in Application Support.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            SettingsCard(title: "Local App Doctor") {
                HStack(spacing: 10) {
                    Button("Run Health Check", systemImage: "stethoscope") { refreshCheck() }
                        .buttonStyle(.bordered)
                    Button("Fix Safe Issues", systemImage: "wrench.and.screwdriver") {
                        fixOffScreenWindows()
                        let fixed = store.repairSafeIssues()
                        refreshCheck()
                        ui.statusMessage = fixed > 0 ? "Fixed \(fixed) safe issue(s) and aligned windows." : "Everything looks clean."
                    }
                    .buttonStyle(.bordered)
                }

                if !ui.statusMessage.isEmpty {
                    Text(ui.statusMessage).font(.caption).foregroundStyle(.secondary)
                }

                Divider().opacity(0.5)

                VStack(alignment: .leading, spacing: 10) {
                    ForEach(ui.issues) { issue in
                        HStack(alignment: .top, spacing: 10) {
                            Image(systemName: issue.severity == .ok ? "checkmark.circle.fill" : "exclamationmark.triangle.fill")
                                .foregroundStyle(issue.severity == .ok ? .green : .orange)
                                .padding(.top, 1)
                            VStack(alignment: .leading, spacing: 2) {
                                Text(issue.title).font(.subheadline.weight(.medium))
                                Text(issue.detail).font(.caption).foregroundStyle(.secondary)
                            }
                        }
                    }
                }
            }
        }
        .onAppear { refreshCheck() }
    }

    private func refreshCheck() {
        ui.issues = store.runDiagnostics(offScreenWindowCount: offScreenCount())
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
