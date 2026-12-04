import AppKit
import Foundation
import ServiceManagement
import SwiftUI

enum FloatsSettingsPane: String, CaseIterable, Identifiable {
    case appearance
    case typography
    case behavior

    var id: String { rawValue }

    var index: Int {
        switch self {
        case .appearance: 0
        case .typography: 1
        case .behavior: 2
        }
    }

    var title: String {
        switch self {
        case .appearance: "Appearance"
        case .typography: "Typography"
        case .behavior: "Behavior"
        }
    }

    var symbol: String {
        switch self {
        case .appearance: "paintpalette.fill"
        case .typography: "textformat"
        case .behavior: "slider.horizontal.3"
        }
    }

    var accent: Color {
        switch self {
        case .appearance: Color(hex: "#F59E0B")
        case .typography: Color(hex: "#38BDF8")
        case .behavior: Color(hex: "#A78BFA")
        }
    }
}

extension Notification.Name {
    static let floatsSettingsPaneChanged = Notification.Name("FloatsSettingsPaneChanged")
}

@MainActor
private final class SettingsNavState: ObservableObject {
    @Published var currentPane: FloatsSettingsPane
    @Published var slideDirection: Int = 1 // +1 right-to-left, -1 left-to-right

    init() {
        let saved = UserDefaults.standard.string(forKey: "Floats.settingsPane") ?? FloatsSettingsPane.appearance.rawValue
        self.currentPane = FloatsSettingsPane(rawValue: saved) ?? .appearance
    }

    func select(_ next: FloatsSettingsPane) {
        guard next != currentPane else { return }
        slideDirection = next.index >= currentPane.index ? 1 : -1
        withAnimation(.spring(response: 0.24, dampingFraction: 0.86)) {
            currentPane = next
        }
        UserDefaults.standard.set(next.rawValue, forKey: "Floats.settingsPane")
        NotificationCenter.default.post(name: .floatsSettingsPaneChanged, object: next.rawValue)
    }
}

struct FloatsSettingsView: View {
    let bringNotesOnScreen: () -> Void
    @StateObject private var nav = SettingsNavState()
    @Namespace private var tabNamespace

    @AppStorage("Floats.noteBackgroundHex") private var noteBackgroundHex = "#FFF4D6"
    @AppStorage("Floats.defaultTextColor") private var defaultTextColor = "#242424"
    @AppStorage("Floats.keepNotesOnTop") private var keepNotesOnTop = true
    @AppStorage("Floats.globalHotkeysEnabled") private var globalHotkeysEnabled = true
    @AppStorage("Floats.noteOpacity") private var noteOpacity = 0.94

    private var version: String {
        Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "2.2"
    }

    private func dynamicGlow(for pane: FloatsSettingsPane) -> Color {
        switch pane {
        case .appearance:
            let hex = noteBackgroundHex.uppercased()
            switch hex {
            case "#FFF4D6": return Color(hex: "#F59E0B") // Warm amber
            case "#EAF3FF": return Color(hex: "#38BDF8") // Sky cyan
            case "#EAF5EC": return Color(hex: "#34D399") // Mint emerald
            case "#FCEAF1": return Color(hex: "#F472B6") // Rose pink
            case "#F1ECFA": return Color(hex: "#A78BFA") // Soft lavender
            case "#1F2228": return Color(hex: "#60A5FA") // Cool sapphire glass
            case "#F7F8FA": return Color(hex: "#CBD5E1") // Crisp silver
            default: return Color(hex: noteBackgroundHex)
            }
        case .typography:
            let hex = defaultTextColor.uppercased()
            if hex == "#242424" || hex == "#FFFFFF" || hex == "#F5F6F8" {
                return Color(hex: "#38BDF8")
            }
            return Color(hex: defaultTextColor)
        case .behavior:
            if globalHotkeysEnabled && keepNotesOnTop {
                return Color(hex: "#A78BFA") // Vivid violet
            } else if globalHotkeysEnabled {
                return Color(hex: "#34D399") // Emerald
            } else if keepNotesOnTop {
                return Color(hex: "#F59E0B") // Amber
            } else {
                return Color(hex: "#94A3B8") // Calm slate
            }
        }
    }

    private var activeGlow: Color {
        dynamicGlow(for: nav.currentPane)
    }

    var body: some View {
        ZStack {
            // Clean neutral frosted-glass top light (no colored wash)
            RadialGradient(
                colors: [Color.white.opacity(0.08), Color.clear],
                center: .top,
                startRadius: 10,
                endRadius: 360
            )
            .ignoresSafeArea()

            VStack(spacing: 0) {
                // Floating 3D Liquid Glass Top Navigation Bar
                ZStack {
                    HStack {
                        Spacer()
                        Text("Floats \(version)")
                            .font(.caption2.weight(.semibold))
                            .foregroundStyle(.secondary.opacity(0.75))
                            .padding(.horizontal, 9)
                            .padding(.vertical, 4)
                            .background(Capsule().fill(.ultraThinMaterial))
                            .overlay(Capsule().stroke(Color.white.opacity(0.14), lineWidth: 0.75))
                            .padding(.trailing, 18)
                    }

                    // Centered Morphing Liquid Glass Pill Tabs
                    HStack(spacing: 4) {
                        ForEach(FloatsSettingsPane.allCases) { pane in
                            let isSelected = (pane == nav.currentPane)
                            Button {
                                nav.select(pane)
                            } label: {
                                HStack(spacing: 7) {
                                    Image(systemName: pane.symbol)
                                        .font(.system(size: 12, weight: .semibold))
                                        .foregroundStyle(isSelected ? Color.white : Color.secondary)
                                    Text(pane.title)
                                        .font(.system(size: 13, weight: isSelected ? .semibold : .medium))
                                        .foregroundStyle(isSelected ? .primary : .secondary)
                                }
                                .padding(.horizontal, 16)
                                .padding(.vertical, 8)
                                .background {
                                    if isSelected {
                                        Capsule()
                                            .fill(Color.primary.opacity(0.13))
                                            .overlay(
                                                Capsule()
                                                    .fill(
                                                        LinearGradient(
                                                            colors: [Color.white.opacity(0.22), Color.white.opacity(0.03)],
                                                            startPoint: .top,
                                                            endPoint: .bottom
                                                        )
                                                    )
                                            )
                                            .overlay(
                                                Capsule()
                                                    .stroke(
                                                        LinearGradient(
                                                            colors: [Color.white.opacity(0.55), Color.white.opacity(0.18)],
                                                            startPoint: .topLeading,
                                                            endPoint: .bottomTrailing
                                                        ),
                                                        lineWidth: 1
                                                    )
                                            )
                                            .shadow(color: Color.white.opacity(0.32), radius: 10, y: 0)
                                            .matchedGeometryEffect(id: "ActiveTabGlassPill", in: tabNamespace)
                                    }
                                }
                                .contentShape(Capsule())
                            }
                            .buttonStyle(.plain)
                        }
                    }
                    .padding(4)
                    .background(Capsule().fill(.ultraThinMaterial))
                    .overlay(
                        Capsule().stroke(
                            LinearGradient(
                                colors: [Color.white.opacity(0.24), Color.white.opacity(0.06)],
                                startPoint: .top,
                                endPoint: .bottom
                            ),
                            lineWidth: 0.9
                        )
                    )
                    .shadow(color: Color.black.opacity(0.22), radius: 10, y: 4)
                }
                .frame(height: 60)

                // Pre-mounted GPU-composited slide stage (zero view teardown, zero XPC hitch — 120Hz instant switching)
                ZStack {
                    paneLayer(pane: .appearance) { AppearanceSettingsPane() }
                    paneLayer(pane: .typography) { TypographySettingsPane() }
                    paneLayer(pane: .behavior) { BehaviorSettingsPane(bringNotesOnScreen: bringNotesOnScreen) }
                }
                .padding(.horizontal, 24)
                .padding(.top, 8)
                .padding(.bottom, 16)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
                .clipped()

                // Compact Glass Status Strip
                HStack(spacing: 6) {
                    Image(systemName: "lock.shield.fill")
                        .font(.caption2)
                        .foregroundStyle(.green)
                    Text("100% local on your Mac · Changes apply live")
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                    Spacer()
                }
                .padding(.horizontal, 24)
                .frame(height: 30)
                .background(.ultraThinMaterial)
                .overlay(alignment: .top) { Divider().opacity(0.35) }
            }
        }
        .background(.ultraThinMaterial)
        .ignoresSafeArea()
        .frame(minWidth: 680, minHeight: 540)
    }

    @ViewBuilder
    private func paneLayer<Content: View>(pane: FloatsSettingsPane, @ViewBuilder content: () -> Content) -> some View {
        let active = (nav.currentPane == pane)
        let delta = pane.index - nav.currentPane.index
        content()
            .opacity(active ? 1 : 0)
            .scaleEffect(active ? 1.0 : 0.965)
            .offset(x: active ? 0 : CGFloat(delta) * 42)
            .allowsHitTesting(active)
            .accessibilityHidden(!active)
    }
}

// MARK: - 3D Liquid Glass Card Container (Centered Editorial Header)
private struct LiquidGlassCard<Content: View>: View {
    let title: String
    let subtitle: String?
    @ViewBuilder let content: () -> Content

    init(title: String, subtitle: String? = nil, @ViewBuilder content: @escaping () -> Content) {
        self.title = title
        self.subtitle = subtitle
        self.content = content
    }

    var body: some View {
        VStack(spacing: 12) {
            VStack(spacing: 2) {
                Text(title)
                    .font(.system(size: 13.5, weight: .semibold))
                if let subtitle {
                    Text(subtitle)
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                }
            }
            .frame(maxWidth: .infinity, alignment: .center)

            VStack(spacing: 12) {
                content()
            }
            .frame(maxWidth: .infinity, alignment: .center)
        }
        .padding(16)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .background {
            RoundedRectangle(cornerRadius: 18, style: .continuous)
                .fill(Color.primary.opacity(0.055))
                .overlay(
                    RoundedRectangle(cornerRadius: 18, style: .continuous)
                        .fill(
                            LinearGradient(
                                colors: [Color.white.opacity(0.10), Color.clear, Color.black.opacity(0.08)],
                                startPoint: .topLeading,
                                endPoint: .bottomTrailing
                            )
                        )
                )
        }
        .overlay(
            RoundedRectangle(cornerRadius: 18, style: .continuous)
                .stroke(
                    LinearGradient(
                        colors: [Color.white.opacity(0.28), Color.white.opacity(0.06), Color.black.opacity(0.18)],
                        startPoint: .topLeading,
                        endPoint: .bottomTrailing
                    ),
                    lineWidth: 1
                )
        )
        .shadow(color: Color.black.opacity(0.20), radius: 14, y: 7)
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

// MARK: - Appearance Pane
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
        VStack(spacing: 14) {
            // 3D Floating Preview Stage
            ZStack {
                RoundedRectangle(cornerRadius: 20, style: .continuous)
                    .fill(
                        LinearGradient(
                            colors: [Color(hex: "#1E293B").opacity(0.65), Color(hex: "#0F172A").opacity(0.85)],
                            startPoint: .topLeading,
                            endPoint: .bottomTrailing
                        )
                    )
                    .overlay(
                        RadialGradient(
                            colors: [Color.white.opacity(0.10), Color.clear],
                            center: .center,
                            startRadius: 10,
                            endRadius: 220
                        )
                        .clipShape(RoundedRectangle(cornerRadius: 20, style: .continuous))
                    )
                    .overlay(
                        RoundedRectangle(cornerRadius: 20, style: .continuous)
                            .stroke(Color.white.opacity(0.16), lineWidth: 1)
                    )

                let textHex = NSColor.isLightHex(noteBackgroundHex) ? defaultTextColor : "#F5F6F8"
                VStack(alignment: .leading, spacing: 9) {
                    HStack(spacing: 6) {
                        Circle().fill(Color(hex: "#FF5F56")).frame(width: 9, height: 9)
                        Circle().fill(Color(hex: "#FFBD2E")).frame(width: 9, height: 9)
                        Circle().fill(Color(hex: "#27C93F")).frame(width: 9, height: 9)
                        Spacer()
                    }
                    Text("Today on MacBook Air")
                        .font(.system(size: 14, weight: .semibold))
                        .foregroundStyle(Color(hex: textHex))
                    Text("☑ 3D Liquid Glass floating paper\n☐ Instant drag & drop images")
                        .font(.system(size: 12))
                        .foregroundStyle(Color(hex: textHex).opacity(0.82))
                }
                .padding(16)
                .frame(width: 280, alignment: .leading)
                .background {
                    ZStack {
                        if translucentNotes {
                            RoundedRectangle(cornerRadius: noteCornerRadius, style: .continuous)
                                .fill(.regularMaterial)
                                .opacity(1 - noteOpacity)
                        }
                        RoundedRectangle(cornerRadius: noteCornerRadius, style: .continuous)
                            .fill(Color(hex: noteBackgroundHex).opacity(noteOpacity))
                        RoundedRectangle(cornerRadius: noteCornerRadius, style: .continuous)
                            .fill(LinearGradient(colors: [Color.white.opacity(0.24), Color.clear], startPoint: .topLeading, endPoint: .bottomTrailing))
                    }
                }
                .overlay(
                    RoundedRectangle(cornerRadius: noteCornerRadius, style: .continuous)
                        .stroke(
                            LinearGradient(
                                colors: [Color.white.opacity(0.45), Color.white.opacity(0.08)],
                                startPoint: .topLeading,
                                endPoint: .bottomTrailing
                            ),
                            lineWidth: 1
                        )
                )
                .shadow(color: Color.black.opacity(0.42), radius: 22, y: 12)
                .rotation3DEffect(.degrees(4), axis: (x: 1, y: -0.3, z: 0))
                .padding(.vertical, 14)
            }
            .frame(height: 152)

            // Centered Two-Column 3D Glass Controls
            HStack(spacing: 14) {
                LiquidGlassCard(title: "Window Shape", subtitle: "Corner roundness") {
                    HStack(spacing: 8) {
                        ForEach(shapePresets) { preset in
                            let selected = abs(noteCornerRadius - preset.radius) < 1.5
                            Button {
                                withAnimation(.spring(response: 0.28, dampingFraction: 0.72)) {
                                    noteCornerRadius = preset.radius
                                }
                            } label: {
                                VStack(spacing: 5) {
                                    RoundedRectangle(cornerRadius: preset.radius * 0.42, style: .continuous)
                                        .fill(Color(hex: noteBackgroundHex).opacity(0.92))
                                        .frame(width: 44, height: 28)
                                        .overlay(
                                            RoundedRectangle(cornerRadius: preset.radius * 0.42, style: .continuous)
                                                .stroke(selected ? Color.accentColor : Color.white.opacity(0.25), lineWidth: selected ? 2.2 : 1)
                                        )
                                        .scaleEffect(selected ? 1.07 : 1.0)
                                    Text(preset.name)
                                        .font(.caption2.weight(selected ? .semibold : .regular))
                                        .foregroundStyle(selected ? .primary : .secondary)
                                }
                                .frame(maxWidth: .infinity)
                                .contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)
                        }
                    }

                    HStack(spacing: 8) {
                        Text("Radius").font(.caption).foregroundStyle(.secondary)
                        Slider(value: $noteCornerRadius, in: 4...28)
                        Text("\(Int(noteCornerRadius.rounded())) px")
                            .font(.caption.monospacedDigit())
                            .foregroundStyle(.secondary)
                            .frame(width: 38, alignment: .trailing)
                    }
                }

                LiquidGlassCard(title: "Glass & Opacity", subtitle: "Depth & translucency") {
                    Toggle("Frosted macOS material", isOn: $translucentNotes)
                        .toggleStyle(.switch)
                        .controlSize(.small)
                        .font(.subheadline)

                    VStack(spacing: 6) {
                        HStack {
                            Text("Opacity").font(.caption).foregroundStyle(.secondary)
                            Spacer()
                            Text("\(Int((noteOpacity * 100).rounded()))%")
                                .font(.caption.monospacedDigit())
                                .foregroundStyle(.secondary)
                        }
                        Slider(value: $noteOpacity, in: 0.40...1.0)
                    }
                }
            }
            .frame(height: 146)

            // Centered Full-Width Paper Palette Card
            LiquidGlassCard(title: "Default Paper Palette", subtitle: "Tap any swatch to theme new notes") {
                HStack(spacing: 16) {
                    ForEach(colorPresets) { preset in
                        let selected = (noteBackgroundHex == preset.hex)
                        Button {
                            withAnimation(.spring(response: 0.28, dampingFraction: 0.72)) {
                                noteBackgroundHex = preset.hex
                                if preset.hex == "#1F2228" && !NSColor.isLightHex(defaultTextColor) {
                                    defaultTextColor = "#F5F6F8"
                                } else if preset.hex != "#1F2228" && NSColor.isLightHex(defaultTextColor) {
                                    defaultTextColor = "#242424"
                                }
                            }
                        } label: {
                            VStack(spacing: 5) {
                                Circle()
                                    .fill(Color(hex: preset.hex))
                                    .frame(width: 30, height: 30)
                                    .overlay(
                                        Circle().stroke(selected ? Color.accentColor : Color.white.opacity(0.28), lineWidth: selected ? 2.6 : 1)
                                    )
                                    .shadow(color: selected ? Color.accentColor.opacity(0.45) : Color.black.opacity(0.25), radius: selected ? 6 : 3, y: 2)
                                    .scaleEffect(selected ? 1.12 : 1.0)
                                Text(preset.name)
                                    .font(.caption2.weight(selected ? .semibold : .regular))
                                    .foregroundStyle(selected ? .primary : .secondary)
                            }
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                    }

                    Divider().frame(height: 30).opacity(0.35)

                    VStack(spacing: 5) {
                        ColorPicker("", selection: colorBinding($noteBackgroundHex), supportsOpacity: false)
                            .labelsHidden()
                        Text("Custom").font(.caption2).foregroundStyle(.secondary)
                    }
                }
            }
            .frame(height: 112)
        }
    }
}

// MARK: - Typography Pane (Zero Dead Space, Balanced Proportions)
private struct TypographySettingsPane: View {
    @AppStorage("Floats.defaultFont") private var defaultFont = "Avenir Next"
    @AppStorage("Floats.defaultFontSize") private var defaultFontSize = 16.0
    @AppStorage("Floats.defaultTextColor") private var defaultTextColor = "#242424"
    @AppStorage("Floats.noteBackgroundHex") private var noteBackgroundHex = "#FFF4D6"

    private let fonts = ["Avenir Next", "Helvetica Neue", "Georgia", "Menlo", "Noteworthy", "SF Mono"]
    private let inkPresets: [(String, String)] = [
        ("Charcoal", "#242424"), ("White", "#FFFFFF"), ("Blue", "#174EA6"),
        ("Red", "#A12622"), ("Green", "#28623A"), ("Purple", "#633B83"), ("Amber", "#B45309")
    ]

    var body: some View {
        VStack(spacing: 14) {
            // Editorial Live Type Specimen
            let specimenColor = (!NSColor.isLightHex(noteBackgroundHex) && !NSColor.isLightHex(defaultTextColor)) ? "#F5F6F8" : defaultTextColor
            VStack(alignment: .leading, spacing: 8) {
                Text("Notes that float right where you work.")
                    .font(.custom(defaultFont, size: min(defaultFontSize + 3, 26)).weight(.semibold))
                    .foregroundStyle(Color(hex: specimenColor))
                Text("☐ Crisp typography, smooth scrolling, and zero distractions.")
                    .font(.custom(defaultFont, size: min(defaultFontSize, 20)))
                    .foregroundStyle(Color(hex: specimenColor).opacity(0.84))
            }
            .padding(20)
            .frame(maxWidth: .infinity, minHeight: 112, alignment: .leading)
            .background(
                RoundedRectangle(cornerRadius: 18, style: .continuous)
                    .fill(Color(hex: noteBackgroundHex))
                    .overlay(
                        RoundedRectangle(cornerRadius: 18, style: .continuous)
                            .fill(LinearGradient(colors: [Color.white.opacity(0.18), Color.clear], startPoint: .topLeading, endPoint: .bottomTrailing))
                    )
            )
            .overlay(
                RoundedRectangle(cornerRadius: 18, style: .continuous)
                    .stroke(Color.white.opacity(0.24), lineWidth: 1)
            )
            .shadow(color: Color.black.opacity(0.26), radius: 14, y: 6)

            // 3x2 Visual Font Grid
            LiquidGlassCard(title: "Typeface", subtitle: "Default font family for new notes") {
                LazyVGrid(columns: [GridItem(.flexible(), spacing: 10), GridItem(.flexible(), spacing: 10), GridItem(.flexible(), spacing: 10)], spacing: 10) {
                    ForEach(fonts, id: \.self) { font in
                        let selected = (defaultFont == font)
                        Button {
                            withAnimation(.spring(response: 0.25, dampingFraction: 0.78)) { defaultFont = font }
                        } label: {
                            HStack {
                                Text(font)
                                    .font(.custom(font, size: 14))
                                    .foregroundStyle(selected ? .primary : .secondary)
                                Spacer()
                                if selected {
                                    Image(systemName: "checkmark.circle.fill")
                                        .font(.caption)
                                        .foregroundStyle(Color.accentColor)
                                }
                            }
                            .padding(.horizontal, 12)
                            .padding(.vertical, 12)
                            .background(
                                RoundedRectangle(cornerRadius: 11, style: .continuous)
                                    .fill(selected ? Color.accentColor.opacity(0.18) : Color.primary.opacity(0.05))
                            )
                            .overlay(
                                RoundedRectangle(cornerRadius: 11, style: .continuous)
                                    .stroke(selected ? Color.accentColor.opacity(0.6) : Color.white.opacity(0.10), lineWidth: 1)
                            )
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                    }
                }
            }
            .frame(height: 170)

            // Equal-Height Size & Ink Row
            HStack(spacing: 14) {
                LiquidGlassCard(title: "Text Size", subtitle: "Smooth scaling from 12 to 32 pt") {
                    HStack(spacing: 10) {
                        Text("A").font(.caption).foregroundStyle(.secondary)
                        Slider(value: $defaultFontSize, in: 12...32)
                        Text("A").font(.title3).foregroundStyle(.secondary)
                        Text("\(Int(defaultFontSize.rounded())) pt")
                            .font(.caption.monospacedDigit())
                            .foregroundStyle(.secondary)
                            .frame(width: 40, alignment: .trailing)
                    }
                }

                LiquidGlassCard(title: "Default Ink", subtitle: "Primary text color") {
                    HStack(spacing: 10) {
                        ForEach(inkPresets, id: \.0) { preset in
                            let selected = (defaultTextColor.uppercased() == preset.1.uppercased())
                            Button {
                                withAnimation(.spring(response: 0.25, dampingFraction: 0.72)) { defaultTextColor = preset.1 }
                            } label: {
                                Circle()
                                    .fill(Color(hex: preset.1))
                                    .frame(width: 24, height: 24)
                                    .overlay(Circle().stroke(selected ? Color.accentColor : Color.white.opacity(0.28), lineWidth: selected ? 2.4 : 1))
                                    .scaleEffect(selected ? 1.12 : 1.0)
                                    .contentShape(Circle())
                            }
                            .buttonStyle(.plain)
                            .help(preset.0)
                        }
                        ColorPicker("", selection: colorBinding($defaultTextColor), supportsOpacity: false)
                            .labelsHidden()
                    }
                }
            }
            .frame(height: 112)
        }
    }
}

// MARK: - Behavior Pane
@MainActor
private final class LaunchAtLoginState: ObservableObject {
    @Published var isEnabled: Bool = (SMAppService.mainApp.status == .enabled)
    func setEnabled(_ enabled: Bool) {
        do {
            if enabled { try SMAppService.mainApp.register() } else { try SMAppService.mainApp.unregister() }
            isEnabled = (SMAppService.mainApp.status == .enabled)
        } catch {
            isEnabled = (SMAppService.mainApp.status == .enabled)
        }
    }
}

private struct BehaviorSettingsPane: View {
    let bringNotesOnScreen: () -> Void
    @AppStorage("Floats.keepNotesOnTop") private var keepNotesOnTop = true
    @AppStorage("Floats.showNotesOnAllSpaces") private var showNotesOnAllSpaces = true
    @AppStorage("Floats.globalHotkeysEnabled") private var globalHotkeysEnabled = true
    @StateObject private var loginState = LaunchAtLoginState()

    var body: some View {
        VStack(spacing: 14) {
            LiquidGlassCard(title: "Startup & Floating Windows", subtitle: "How Floats lives across macOS Spaces and restarts") {
                VStack(spacing: 12) {
                    toggleRow("Launch Floats automatically at login", isOn: Binding(
                        get: { loginState.isEnabled },
                        set: { loginState.setEnabled($0) }
                    ))
                    Divider().opacity(0.35)
                    toggleRow("Pin new notes above other windows by default", isOn: $keepNotesOnTop)
                    Divider().opacity(0.35)
                    toggleRow("Show notes across all desktops and full-screen Spaces", isOn: $showNotesOnAllSpaces)
                    Divider().opacity(0.35)
                    HStack {
                        VStack(alignment: .leading, spacing: 2) {
                            Text("Off-screen window recovery").font(.subheadline)
                            Text("Bring any displaced notes back to your main display.").font(.caption2).foregroundStyle(.secondary)
                        }
                        Spacer()
                        Button("Bring All On Screen", action: bringNotesOnScreen)
                            .buttonStyle(.borderedProminent)
                            .controlSize(.small)
                    }
                }
            }
            .frame(height: 238)

            LiquidGlassCard(title: "Global Keyboard Shortcuts", subtitle: "Capture from any app — zero Accessibility permissions needed") {
                VStack(spacing: 12) {
                    toggleRow("Enable global shortcuts", isOn: $globalHotkeysEnabled)
                    HStack(spacing: 12) {
                        shortcutTile(keys: "⌘ ⇧ N", title: "New Floating Note", detail: "Create & focus anywhere")
                        shortcutTile(keys: "⌘ ⇧ F", title: "Notes Manager", detail: "Search notes, tags & Trash")
                    }
                    .opacity(globalHotkeysEnabled ? 1 : 0.45)
                }
            }
            .frame(height: 158)
        }
    }

    private func toggleRow(_ label: String, isOn: Binding<Bool>) -> some View {
        HStack {
            Text(label).font(.subheadline)
            Spacer()
            Toggle("", isOn: isOn)
                .labelsHidden()
                .toggleStyle(.switch)
                .controlSize(.small)
        }
    }

    private func shortcutTile(keys: String, title: String, detail: String) -> some View {
        HStack(spacing: 10) {
            Text(keys)
                .font(.system(size: 12, weight: .semibold, design: .monospaced))
                .padding(.horizontal, 9)
                .padding(.vertical, 6)
                .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(Color.primary.opacity(0.11)))
                .overlay(RoundedRectangle(cornerRadius: 8, style: .continuous).stroke(Color.white.opacity(0.16), lineWidth: 0.75))
            VStack(alignment: .leading, spacing: 1) {
                Text(title).font(.subheadline.weight(.medium))
                Text(detail).font(.caption2).foregroundStyle(.secondary)
            }
            Spacer()
        }
        .padding(11)
        .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(Color.primary.opacity(0.05)))
        .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).stroke(Color.white.opacity(0.09), lineWidth: 0.75))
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
    return String(format: "#%02X%02X%02X", Int((rgb.redComponent * 255).rounded()), Int((rgb.greenComponent * 255).rounded()), Int((rgb.blueComponent * 255).rounded()))
}
