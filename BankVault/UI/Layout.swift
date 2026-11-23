import AppKit
import SwiftUI

// Grouped "inset panel" layout used instead of the system `.formStyle(.grouped)`.
// The system grouped Form caps its width and resets the font, so it can't follow the app zoom.

extension Color {
    static let panelFill = Color(nsColor: NSColor(name: nil) { appearance in
        appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
            ? NSColor(white: 1, alpha: 0.055) : NSColor(white: 1, alpha: 1)
    })
    static let panelStroke = Color(nsColor: NSColor(name: nil) { appearance in
        appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
            ? NSColor(white: 1, alpha: 0.07) : NSColor(white: 0, alpha: 0.07)
    })
}

extension ContainerValues {
    /// A section that shows its content without the rounded panel behind it (e.g. dashboard tiles).
    @Entry var panelPlain = false
}

extension FormStyle where Self == PanelFormStyle {
    static var panel: PanelFormStyle { PanelFormStyle() }
}

struct PanelFormStyle: FormStyle {
    func makeBody(configuration: Configuration) -> some View {
        PanelPage {
            ForEach(sections: configuration.content) { section in
                PanelSection(hasHeader: !section.header.isEmpty, hasFooter: !section.footer.isEmpty,
                             plain: section.containerValues.panelPlain) {
                    section.content
                } header: {
                    section.header
                } footer: {
                    section.footer
                }
            }
        }
    }
}

/// Scrolling page with a centered, zoom-aware readable width.
struct PanelPage<Content: View>: View {
    @Environment(\.uiScale) private var zoom
    var maxWidth: CGFloat = 720
    @ViewBuilder let content: Content

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 22 * zoom) {
                content
            }
            .frame(maxWidth: maxWidth * zoom)
            .padding(.horizontal, 24 * zoom)
            .padding(.vertical, 20 * zoom)
            .frame(maxWidth: .infinity)
        }
        .scrollContentBackground(.hidden)
        .zFont(.body)
        .labeledContentStyle(PanelLabeledContentStyle())
        .toggleStyle(PanelToggleStyle())
        .textFieldStyle(.plain)
    }
}

struct PanelSection<Content: View, Header: View, Footer: View>: View {
    @Environment(\.uiScale) private var zoom
    var hasHeader = true
    var hasFooter = true
    var plain = false
    @ViewBuilder let content: Content
    @ViewBuilder let header: Header
    @ViewBuilder let footer: Footer

    var body: some View {
        Group(subviews: content) { rows in
            if !rows.isEmpty {
                VStack(alignment: .leading, spacing: 8 * zoom) {
                    if hasHeader {
                        header.padding(.leading, 6 * zoom)
                    }
                    if plain {
                        VStack(alignment: .leading, spacing: 12 * zoom) { rows }
                    } else {
                        VStack(alignment: .leading, spacing: 0) {
                            ForEach(rows) { row in
                                row
                                    .padding(.horizontal, 14 * zoom)
                                    .padding(.vertical, 9 * zoom)
                                    .frame(maxWidth: .infinity, minHeight: 40 * zoom, alignment: .leading)
                                if row.id != rows.last?.id {
                                    Divider().padding(.leading, 14 * zoom)
                                }
                            }
                        }
                        .background(Color.panelFill, in: RoundedRectangle(cornerRadius: 12 * zoom, style: .continuous))
                        .overlay(RoundedRectangle(cornerRadius: 12 * zoom, style: .continuous).strokeBorder(Color.panelStroke, lineWidth: 1))
                    }
                    if hasFooter {
                        footer
                            .zFont(.caption)
                            .foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                            .padding(.horizontal, 6 * zoom)
                    }
                }
            }
        }
    }
}

extension PanelSection where Footer == EmptyView {
    /// Panel with a standard icon + title header.
    init(_ title: String, icon: String, @ViewBuilder content: () -> Content) where Header == SectionHeader {
        self.init(hasHeader: true, hasFooter: false, content: content, header: { SectionHeader(title: title, icon: icon) }, footer: { EmptyView() })
    }
}

struct PanelLabeledContentStyle: LabeledContentStyle {
    func makeBody(configuration: Configuration) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 12) {
            configuration.label
                .layoutPriority(1)
            Spacer(minLength: 12)
            configuration.content
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.trailing)
        }
    }
}

struct PanelToggleStyle: ToggleStyle {
    func makeBody(configuration: Configuration) -> some View {
        HStack(spacing: 12) {
            configuration.label
            Spacer(minLength: 12)
            Toggle("", isOn: configuration.$isOn)
                .labelsHidden()
                .toggleStyle(.switch)
        }
    }
}

extension View {
    /// Sheet size that follows the app zoom, clamped to the screen.
    func zSheetFrame(minWidth: CGFloat, idealWidth: CGFloat, minHeight: CGFloat, idealHeight: CGFloat) -> some View {
        modifier(ZSheetFrame(minWidth: minWidth, idealWidth: idealWidth, minHeight: minHeight, idealHeight: idealHeight))
    }
}

private struct ZSheetFrame: ViewModifier {
    @Environment(\.uiScale) private var zoom
    let minWidth: CGFloat, idealWidth: CGFloat, minHeight: CGFloat, idealHeight: CGFloat

    func body(content: Content) -> some View {
        let screen = NSScreen.main?.visibleFrame.size ?? CGSize(width: 1440, height: 900)
        let maxW = screen.width * 0.9, maxH = screen.height * 0.85
        content.frame(minWidth: min(minWidth * zoom, maxW), idealWidth: min(idealWidth * zoom, maxW),
                      minHeight: min(minHeight * zoom, maxH), idealHeight: min(idealHeight * zoom, maxH))
    }
}

// MARK: - Zoom-aware controls (native buttons, menus and segmented controls ignore custom fonts)

struct ZButtonStyle: ButtonStyle {
    enum Size { case regular, compact, square }
    var prominent = false
    var size: Size = .regular

    func makeBody(configuration: Configuration) -> some View {
        ZButtonBody(configuration: configuration, prominent: prominent, size: size)
    }

    private struct ZButtonBody: View {
        @Environment(\.themeAccent) private var accent
        let configuration: ButtonStyleConfiguration
        let prominent: Bool
        let size: Size
        @Environment(\.uiScale) private var zoom
        @Environment(\.isEnabled) private var isEnabled

        var body: some View {
            let shape = RoundedRectangle(cornerRadius: (size == .regular ? 100 : 8) * zoom, style: .continuous)
            configuration.label
                .labelStyle(TightLabelStyle())
                .zFont(size == .compact ? .callout : .body, weight: prominent ? .semibold : .medium)
                .foregroundStyle(prominent ? AnyShapeStyle(.white) : AnyShapeStyle(.primary))
                .padding(.horizontal, (size == .regular ? 16 : size == .compact ? 10 : 0) * zoom)
                .padding(.vertical, (size == .regular ? 7 : size == .compact ? 5 : 0) * zoom)
                .frame(minWidth: (size == .regular ? 72 : 28) * zoom, minHeight: (size == .regular ? 0 : 28) * zoom)
                .background {
                    shape.fill(prominent ? AnyShapeStyle(accent.gradient)
                               : AnyShapeStyle(Color.primary.opacity(configuration.isPressed ? 0.14 : 0.08)))
                }
                .overlay {
                    if !prominent { shape.strokeBorder(Color.panelStroke, lineWidth: 1) }
                }
                .opacity(isEnabled ? (configuration.isPressed ? 0.75 : 1) : 0.45)
                .contentShape(shape)
                .animation(.easeOut(duration: 0.1), value: configuration.isPressed)
        }
    }
}

extension ButtonStyle where Self == ZButtonStyle {
    static var zBordered: ZButtonStyle { ZButtonStyle() }
    static var zProminent: ZButtonStyle { ZButtonStyle(prominent: true) }
    static var zCompact: ZButtonStyle { ZButtonStyle(size: .compact) }
    static var zSquare: ZButtonStyle { ZButtonStyle(size: .square) }
}

/// Icon + title with a tight gap, for compact buttons.
struct TightLabelStyle: LabelStyle {
    @Environment(\.uiScale) private var zoom
    func makeBody(configuration: Configuration) -> some View {
        HStack(spacing: 5 * zoom) {
            configuration.icon
            configuration.title
        }
    }
}

/// Menu picker laid out like a form row: icon + title on the left, the current value as a menu on the right.
struct PickerRow<Value: Hashable>: View {
    let title: String
    let icon: String
    @Binding var selection: Value
    let options: [(value: Value, title: String)]

    var body: some View {
        LabeledContent {
            ZMenuPicker(title: title, selection: $selection, options: options)
        } label: {
            RowLabel(title: title, icon: icon)
        }
    }
}

/// Dropdown drawn entirely in SwiftUI: a value button that opens a popover list.
/// It deliberately avoids `Menu`/`Picker` menus, which misbehaved inside the editor sheets.
struct ZMenuPicker<Value: Hashable>: View {
    let title: String
    @Binding var selection: Value
    let options: [(value: Value, title: String)]
    /// Longer titles are cut short with "…" (the list still shows them in full).
    var maxTitleWidth: CGFloat? = nil
    @Environment(\.uiScale) private var zoom
    @State private var open = false

    var body: some View {
        Button {
            open.toggle()
        } label: {
            HStack(spacing: 6 * zoom) {
                Text(currentTitle).zFont(.body).lineLimit(1)
                    .frame(maxWidth: maxTitleWidth.map { $0 * zoom }, alignment: .leading)
                Image(systemName: "chevron.up.chevron.down").zFont(.caption, weight: .semibold).foregroundStyle(.secondary)
            }
            .foregroundStyle(.primary)
            .padding(.horizontal, 10 * zoom)
            .padding(.vertical, 4 * zoom)
            .background(Color.primary.opacity(open ? 0.13 : 0.07), in: RoundedRectangle(cornerRadius: 7 * zoom, style: .continuous))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .fixedSize()
        .accessibilityLabel(title)
        .accessibilityValue(currentTitle)
        .popover(isPresented: $open, arrowEdge: .bottom) {
            ZOptionList(options: options, selection: selection) { value in
                selection = value
                open = false
            }
            .environment(\.uiScale, zoom)
        }
    }

    private var currentTitle: String {
        options.first { $0.value == selection }?.title ?? "—"
    }
}

/// Small chevron button next to a free-text field that offers common values in a popover.
struct SuggestionButton: View {
    let title: String
    @Binding var text: String
    let suggestions: [String]
    @Environment(\.uiScale) private var zoom
    @State private var open = false

    var body: some View {
        Button {
            open.toggle()
        } label: {
            Image(systemName: "chevron.up.chevron.down")
                .zFont(.caption, weight: .semibold)
                .foregroundStyle(.secondary)
                .zFrame(width: 22, height: 22)
                .background(Color.primary.opacity(open ? 0.13 : 0.07), in: RoundedRectangle(cornerRadius: 6 * zoom, style: .continuous))
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help("Suggested \(title.lowercased())")
        .popover(isPresented: $open, arrowEdge: .bottom) {
            ZOptionList(options: suggestions.map { ($0, $0) }, selection: text) { value in
                text = value
                open = false
            }
            .environment(\.uiScale, zoom)
        }
    }
}

/// The list shown inside a `ZMenuPicker` popover.
struct ZOptionList<Value: Hashable>: View {
    let options: [(value: Value, title: String)]
    let selection: Value
    let onSelect: (Value) -> Void
    @Environment(\.uiScale) private var zoom
    @State private var hovered: Int?

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 1) {
                ForEach(options.indices, id: \.self) { i in
                    let option = options[i]
                    let selected = option.value == selection
                    Button {
                        onSelect(option.value)
                    } label: {
                        HStack(spacing: 8 * zoom) {
                            Image(systemName: "checkmark")
                                .zFont(.callout, weight: .semibold)
                                .foregroundStyle(.tint)
                                .opacity(selected ? 1 : 0)
                            Text(option.title)
                                .zFont(.body, weight: selected ? .semibold : .regular)
                                .foregroundStyle(.primary)
                                .lineLimit(1)
                            Spacer(minLength: 0)
                        }
                        .padding(.horizontal, 10 * zoom)
                        .padding(.vertical, 6 * zoom)
                        .background(Color.primary.opacity(hovered == i ? 0.09 : 0),
                                    in: RoundedRectangle(cornerRadius: 6 * zoom, style: .continuous))
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .onHover { hovered = $0 ? i : (hovered == i ? nil : hovered) }
                }
            }
            .padding(6 * zoom)
        }
        .frame(minWidth: 180 * zoom, idealHeight: min(CGFloat(options.count) * 31 + 12, 340) * zoom,
               maxHeight: 340 * zoom)
        .fixedSize(horizontal: true, vertical: false)
    }
}

extension View {
    /// The zoom font, control size and the row's secondary text colour leak into SwiftUI menus and turn the
    /// items into tall, dimmed rows. Menu labels here use explicit fonts, so reset all three for the items.
    func nativeMenuItems() -> some View {
        environment(\.font, nil).controlSize(.regular).foregroundStyle(.primary)
    }
}

/// Segmented control drawn by hand so it follows the zoom level.
struct ZSegmented<Value: Hashable>: View {
    @Binding var selection: Value
    let options: [(value: Value, title: String, icon: String?)]
    @Environment(\.uiScale) private var zoom
    @Namespace private var pill

    var body: some View {
        HStack(spacing: 2 * zoom) {
            ForEach(options.indices, id: \.self) { i in
                let option = options[i]
                let selected = option.value == selection
                Button {
                    withAnimation(.snappy(duration: 0.2)) { selection = option.value }
                } label: {
                    HStack(spacing: 5 * zoom) {
                        if let icon = option.icon { Image(systemName: icon) }
                        Text(option.title).lineLimit(1)
                    }
                    .zFont(.callout, weight: selected ? .semibold : .regular)
                    .foregroundStyle(selected ? .primary : .secondary)
                    .padding(.vertical, 5 * zoom)
                    .frame(maxWidth: .infinity)
                    .background {
                        if selected {
                            RoundedRectangle(cornerRadius: 7 * zoom, style: .continuous)
                                .fill(Color.panelFill)
                                .shadow(color: .black.opacity(0.15), radius: 1.5, y: 1)
                                .matchedGeometryEffect(id: "pill", in: pill)
                        }
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }
        }
        .padding(3 * zoom)
        .background(Color.primary.opacity(0.07), in: RoundedRectangle(cornerRadius: 9 * zoom, style: .continuous))
    }
}
