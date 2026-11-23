import AppKit
import SwiftUI

/// App-wide zoom (⌘+ / ⌘− / ⌘0). macOS ignores Dynamic Type, so text and fixed sizes are scaled by hand.
enum Zoom {
    static let steps: [Double] = [0.85, 1.0, 1.15, 1.3, 1.5, 1.75, 2.0]
    static let defaultScale = 1.15

    static var current: Double {
        let v = UserDefaults.standard.double(forKey: SettingsKey.uiScale)
        return v == 0 ? defaultScale : v
    }

    static var canZoomIn: Bool { current < steps.last! - 0.001 }
    static var canZoomOut: Bool { current > steps.first! + 0.001 }

    static func zoomIn() { set(steps.first { $0 > current + 0.001 } ?? steps.last!) }
    static func zoomOut() { set(steps.last { $0 < current - 0.001 } ?? steps.first!) }
    static func reset() { set(defaultScale) }

    private static func set(_ value: Double) { UserDefaults.standard.set(value, forKey: SettingsKey.uiScale) }

    static func controlSize(for scale: Double) -> ControlSize {
        switch scale {
        case ..<0.95: return .small
        case ..<1.25: return .regular
        case ..<1.7: return .large
        default: return .extraLarge
        }
    }

    /// macOS default point sizes for each text style.
    static func baseSize(_ style: Font.TextStyle) -> CGFloat {
        switch style {
        case .largeTitle: return 26
        case .title: return 22
        case .title2: return 17
        case .title3: return 15
        case .headline, .body: return 13
        case .callout: return 12
        case .subheadline: return 11
        case .footnote, .caption, .caption2: return 10
        @unknown default: return 13
        }
    }
}

private struct UIScaleKey: EnvironmentKey {
    static let defaultValue: CGFloat = 1
}

extension EnvironmentValues {
    var uiScale: CGFloat {
        get { self[UIScaleKey.self] }
        set { self[UIScaleKey.self] = newValue }
    }
}

private struct ZFont: ViewModifier {
    @Environment(\.uiScale) private var scale
    var style: Font.TextStyle?
    var size: CGFloat?
    var weight: Font.Weight?
    var design: Font.Design?
    var italic = false
    var monospacedDigit = false

    func body(content: Content) -> some View {
        let base = size ?? Zoom.baseSize(style ?? .body)
        let w = weight ?? (style == .headline ? .semibold : nil)
        var font = Font.system(size: (base * scale).rounded(), weight: w ?? .regular, design: design ?? .default)
        if italic { font = font.italic() }
        if monospacedDigit { font = font.monospacedDigit() }
        return content.font(font)
    }
}

extension View {
    /// Text-style font that follows the app zoom level.
    func zFont(_ style: Font.TextStyle = .body, weight: Font.Weight? = nil, design: Font.Design? = nil,
               italic: Bool = false, monospacedDigit: Bool = false) -> some View {
        modifier(ZFont(style: style, weight: weight, design: design, italic: italic, monospacedDigit: monospacedDigit))
    }

    /// Fixed-size font that follows the app zoom level.
    func zFont(size: CGFloat, weight: Font.Weight? = nil, design: Font.Design? = nil) -> some View {
        modifier(ZFont(size: size, weight: weight, design: design))
    }

    /// Fixed frame that follows the app zoom level.
    func zFrame(width: CGFloat? = nil, height: CGFloat? = nil, alignment: Alignment = .center) -> some View {
        modifier(ZFrame(width: width, height: height, alignment: alignment))
    }
}

private struct ZFrame: ViewModifier {
    @Environment(\.uiScale) private var scale
    var width: CGFloat?
    var height: CGFloat?
    var alignment: Alignment

    func body(content: Content) -> some View {
        content.frame(width: width.map { $0 * scale }, height: height.map { $0 * scale }, alignment: alignment)
    }
}

/// Applies the stored zoom level to everything below it.
struct ZoomRoot: ViewModifier {
    @AppStorage(SettingsKey.uiScale) private var scale = Zoom.defaultScale

    func body(content: Content) -> some View {
        // Order matters: zFont reads uiScale, so the environment value must be set outside it.
        content
            .zFont(.body)
            .controlSize(Zoom.controlSize(for: scale))
            .environment(\.uiScale, scale)
            .modifier(ThemeRoot())
    }
}

struct ZoomCommands: Commands {
    @AppStorage(SettingsKey.uiScale) private var scale = Zoom.defaultScale

    var body: some Commands {
        CommandGroup(after: .toolbar) {
            Button("Actual Size") { Zoom.reset() }
                .keyboardShortcut("0", modifiers: .command)
            Button("Zoom In") { Zoom.zoomIn() }
                .keyboardShortcut("+", modifiers: .command)
                .disabled(scale >= Zoom.steps.last! - 0.001)
            Button("Zoom Out") { Zoom.zoomOut() }
                .keyboardShortcut("-", modifiers: .command)
                .disabled(scale <= Zoom.steps.first! + 0.001)
            Divider()
        }
    }
}

/// ⌘= is the unshifted key for ⌘+ on most layouts; menus only match the literal "+".
@MainActor
enum ZoomKeyMonitor {
    private static var monitor: Any?

    static func install() {
        guard monitor == nil else { return }
        monitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { event in
            let flags = event.modifierFlags.intersection(.deviceIndependentFlagsMask)
            guard flags == .command, event.charactersIgnoringModifiers == "=" else { return event }
            Zoom.zoomIn()
            return nil
        }
    }
}
