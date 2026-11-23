import AppKit
import SwiftUI

/// Settings → Appearance: light or dark, and the accent colour used across the app.
enum AppTheme {
    enum Appearance: String, CaseIterable, Identifiable {
        case system, light, dark
        var id: String { rawValue }

        var title: String {
            switch self {
            case .system: "System"
            case .light: "Light"
            case .dark: "Dark"
            }
        }

        var nsAppearance: NSAppearance? {
            switch self {
            case .system: nil
            case .light: NSAppearance(named: .aqua)
            case .dark: NSAppearance(named: .darkAqua)
            }
        }
    }

    enum Accent: String, CaseIterable, Identifiable {
        case system, blue, indigo, purple, pink, red, orange, yellow, green, teal, graphite
        var id: String { rawValue }

        var title: String { self == .system ? "Same as macOS" : rawValue.capitalized }

        var color: Color {
            switch self {
            case .system: .accentColor
            case .blue: .blue
            case .indigo: .indigo
            case .purple: .purple
            case .pink: .pink
            case .red: .red
            case .orange: .orange
            case .yellow: .yellow
            case .green: .green
            case .teal: .teal
            case .graphite: .gray
            }
        }
    }

    static var accent: Accent {
        Accent(rawValue: UserDefaults.standard.string(forKey: SettingsKey.accent) ?? "") ?? .system
    }

    /// Applies to every window, sheet and the Quick Access panel.
    @MainActor static func applyAppearance(_ raw: String) {
        NSApp.appearance = (Appearance(rawValue: raw) ?? .system).nsAppearance
    }
}

private struct ThemeAccentKey: EnvironmentKey {
    static let defaultValue = Color.accentColor
}

extension EnvironmentValues {
    /// The accent colour chosen in Settings. Use it instead of `Color.accentColor`.
    var themeAccent: Color {
        get { self[ThemeAccentKey.self] }
        set { self[ThemeAccentKey.self] = newValue }
    }
}

/// Puts the chosen accent colour and appearance on a window's views.
struct ThemeRoot: ViewModifier {
    @AppStorage(SettingsKey.accent) private var accent = AppTheme.Accent.system.rawValue
    @AppStorage(SettingsKey.appearance) private var appearance = AppTheme.Appearance.system.rawValue

    func body(content: Content) -> some View {
        let color = (AppTheme.Accent(rawValue: accent) ?? .system).color
        content
            .tint(color)
            .environment(\.themeAccent, color)
            .onAppear { AppTheme.applyAppearance(appearance) }
            .onChange(of: appearance) { _, new in AppTheme.applyAppearance(new) }
    }
}

/// A row of colour swatches.
struct AccentPicker: View {
    @Binding var selection: String
    @Environment(\.uiScale) private var zoom

    var body: some View {
        HStack(spacing: 8 * zoom) {
            ForEach(AppTheme.Accent.allCases) { accent in
                let on = selection == accent.rawValue
                Button {
                    selection = accent.rawValue
                } label: {
                    Swatch(accent: accent, on: on, zoom: zoom)
                }
                .buttonStyle(.plain)
                .help(accent.title)
                .accessibilityLabel(accent.title)
                .accessibilityAddTraits(on ? .isSelected : [])
            }
        }
    }
}

private struct Swatch: View {
    let accent: AppTheme.Accent
    let on: Bool
    let zoom: CGFloat

    private var fill: AnyShapeStyle {
        if accent == .system {
            let rainbow: [Color] = [.red, .orange, .yellow, .green, .blue, .purple, .pink, .red]
            return AnyShapeStyle(AngularGradient(colors: rainbow, center: .center))
        }
        return AnyShapeStyle(accent.color.gradient)
    }

    var body: some View {
        let size = 20 * zoom
        let dot = 7 * zoom
        ZStack {
            Circle().fill(fill)
            if on {
                Circle().fill(Color.white).frame(width: dot, height: dot)
            }
        }
        .frame(width: size, height: size)
        .overlay(Circle().strokeBorder(Color.primary.opacity(0.12), lineWidth: 1))
        .padding(3 * zoom)
        .overlay(Circle().strokeBorder(on ? accent.color.opacity(0.55) : Color.clear, lineWidth: 2))
        .contentShape(Circle())
    }
}
