import AppKit
import SwiftUI

/// Builds passwords from your own words and numbers plus random symbols.
/// As a sidebar page it copies; opened from a password field (`onUse`) it fills that field.
struct PasswordGeneratorView: View {
    @EnvironmentObject private var store: VaultStore
    @Environment(\.uiScale) private var zoom
    var onUse: ((String) -> Void)?
    var onCancel: (() -> Void)?

    @State private var recipe = PasswordRecipe()
    @State private var loaded = false
    @State private var password = GeneratedPassword()
    @State private var newWords = ""
    @State private var newNumbers = ""
    @State private var copied = false

    var body: some View {
        VStack(spacing: 0) {
            if onUse != nil {
                HStack(spacing: 10 * zoom) {
                    IconTile(symbol: "wand.and.stars", color: .teal, size: 26)
                    Text("Generate Password").zFont(.headline)
                    Spacer()
                }
                .padding(.horizontal, 24 * zoom)
                .padding(.top, 18 * zoom)
                .padding(.bottom, 2 * zoom)
            }

            Form {
                Section {
                    preview
                } header: {
                    SectionHeader(title: "Password", icon: "key")
                } footer: {
                    Text("Strength counts only the random choices, as if someone already knew your lists. Names and dates are easy to guess for people who know you, so add more words, random digits or symbols to raise it.")
                }

                wordsSection
                numbersSection
                symbolsSection
                styleSection
            }
            .formStyle(.panel)

            if let onUse {
                HStack {
                    Spacer()
                    Button("Cancel", role: .cancel) { onCancel?() }
                        .buttonStyle(.zBordered).keyboardShortcut(.cancelAction)
                    Button("Use Password") { save(); onUse(password.text) }
                        .buttonStyle(.zProminent).keyboardShortcut(.defaultAction)
                        .disabled(password.text.isEmpty)
                }
                .padding(.horizontal, 24 * zoom)
                .padding(.vertical, 14 * zoom)
            }
        }
        .onAppear {
            guard !loaded else { return }
            recipe = store.contents.generator
            loaded = true
            regenerate()
        }
        .onChange(of: recipe) { _, _ in regenerate() }
        .task(id: recipe) {
            // Save shortly after the last change rather than on every click.
            try? await Task.sleep(for: .milliseconds(700))
            save()
        }
        .onDisappear(perform: save)
    }

    // MARK: Preview

    private var preview: some View {
        let bits = PasswordGenerator.bits(recipe)
        let strength = PasswordGenerator.Strength(bits: bits)
        return VStack(alignment: .leading, spacing: 12 * zoom) {
            HStack(alignment: .center, spacing: 10 * zoom) {
                styled(password)
                    .zFont(.title2, design: .monospaced)
                    .textSelection(.enabled)
                    .lineLimit(2)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .privacySensitive()
                Button(action: regenerate) {
                    Image(systemName: "arrow.clockwise")
                }
                .buttonStyle(.zSquare)
                .keyboardShortcut("r", modifiers: .command)
                .help("New password (⌘R)")
                Button(action: copy) {
                    Label(copied ? "Copied" : "Copy", systemImage: copied ? "checkmark" : "doc.on.doc")
                }
                .buttonStyle(onUse == nil ? .zProminent : .zBordered)
                .help("Copy to the clipboard")
            }
            .padding(14 * zoom)
            .background(Color.primary.opacity(0.045), in: RoundedRectangle(cornerRadius: 10 * zoom, style: .continuous))

            HStack(spacing: 10 * zoom) {
                StrengthBar(strength: strength)
                Text(strength.title).zFont(.callout, weight: .semibold).foregroundStyle(color(strength))
                Text("\(Int(bits.rounded())) bits · \(password.text.count) characters")
                    .zFont(.callout, monospacedDigit: true).foregroundStyle(.secondary)
                Spacer()
                legend
            }
        }
        .padding(.vertical, 4 * zoom)
    }

    private var legend: some View {
        HStack(spacing: 10 * zoom) {
            ForEach([("Words", Color.primary), ("Numbers", Color.blue), ("Symbols", Color.orange)], id: \.0) { title, color in
                HStack(spacing: 4 * zoom) {
                    Circle().fill(color).zFrame(width: 7, height: 7)
                    Text(title).zFont(.caption).foregroundStyle(.secondary)
                }
            }
        }
    }

    private func styled(_ p: GeneratedPassword) -> Text {
        guard !p.pieces.isEmpty else { return Text("Add some words below").foregroundColor(.secondary) }
        return p.pieces.reduce(Text("")) { text, piece in
            switch piece.kind {
            case .word: return text + Text(piece.text)
            case .number: return text + Text(piece.text).foregroundColor(.blue)
            case .symbol: return text + Text(piece.text).foregroundColor(.orange)
            case .separator: return text + Text(piece.text).foregroundColor(.secondary)
            }
        }
    }

    private func color(_ s: PasswordGenerator.Strength) -> Color {
        [Color.red, .orange, .yellow, .green][s.rawValue]
    }

    // MARK: Lists

    private var wordsSection: some View {
        Section {
            ListChips(items: $recipe.words, mono: false)
            AddListRow(prompt: "Add words: DAU, SPC, ICT…", text: $newWords) {
                PasswordRecipe.add(PasswordRecipe.splitList(newWords), to: &recipe.words)
                newWords = ""
            }
            CountRow(title: "Words in Password", icon: "textformat", value: $recipe.wordCount, range: 0...6)
        } header: {
            SectionHeader(title: "Your Words", icon: "character.book.closed")
        } footer: {
            Text(recipe.words.isEmpty ? "Separate several with commas or spaces. Until you add some, random letters are used."
                                      : "Each password uses different words from this list while it has enough.")
        }
    }

    private var numbersSection: some View {
        Section {
            ListChips(items: $recipe.numbers, mono: true)
            AddListRow(prompt: "Add numbers: 1101, 2005, 20…", text: $newNumbers) {
                PasswordRecipe.add(PasswordRecipe.splitList(newNumbers), to: &recipe.numbers)
                newNumbers = ""
            }
            CountRow(title: "Numbers from List", icon: "number", value: $recipe.numberCount, range: 0...4)
            CountRow(title: "Extra Random Digits", icon: "dice", value: $recipe.randomDigits, range: 0...8)
        } header: {
            SectionHeader(title: "Your Numbers", icon: "number.square")
        } footer: {
            Text(recipe.numbers.isEmpty ? "Until you add some, random 4-digit numbers are used. Extra random digits are always random."
                                        : "Extra random digits are added on top of your numbers and make the password much harder to guess.")
        }
    }

    private var symbolsSection: some View {
        Section {
            LabeledContent {
                HStack(spacing: 6 * zoom) {
                    TextField("Symbols", text: $recipe.symbols, prompt: Text("!@#$"))
                        .labelsHidden()
                        .zFont(.body, design: .monospaced)
                        .multilineTextAlignment(.trailing)
                        .autocorrectionDisabled()
                    if recipe.symbols != PasswordRecipe.defaultSymbols {
                        Button("Reset") { recipe.symbols = PasswordRecipe.defaultSymbols }.buttonStyle(.zCompact)
                    }
                }
            } label: {
                RowLabel(title: "Pick From", icon: "textformat.characters")
            }
            CountRow(title: "Symbols in Password", icon: "asterisk", value: $recipe.symbolCount, range: 0...4)
        } header: {
            SectionHeader(title: "Special Characters", icon: "number.circle")
        } footer: {
            Text("Remove any a site doesn't accept.")
        }
    }

    private var styleSection: some View {
        Section {
            LabeledContent {
                ZSegmented(selection: $recipe.letterCase,
                           options: PasswordRecipe.LetterCase.allCases.map { ($0, $0.title, nil) })
            } label: { RowLabel(title: "Capitals", icon: "textformat.size") }
            LabeledContent {
                ZSegmented(selection: $recipe.order,
                           options: PasswordRecipe.Order.allCases.map { ($0, $0.title, nil) })
            } label: { RowLabel(title: "Order", icon: "arrow.left.arrow.right") }
            LabeledContent {
                ZSegmented(selection: $recipe.separator,
                           options: PasswordRecipe.separators.map { ($0, $0.isEmpty ? "None" : $0, nil) })
            } label: { RowLabel(title: "Between Parts", icon: "minus") }
        } header: {
            SectionHeader(title: "Style", icon: "paintbrush")
        } footer: {
            Text("Words First gives passwords like Word Word Number Symbol. Shuffled mixes the parts, which is harder to guess.")
        }
    }

    // MARK: Actions

    private func regenerate() {
        password = PasswordGenerator.generate(recipe)
        copied = false
    }

    private func copy() {
        guard !password.text.isEmpty else { return }
        ClipboardGuard.shared.copy(password.text, sensitive: true)
        ToastCenter.shared.copied("Password", sensitive: true)
        copied = true
        save()
    }

    private func save() {
        guard loaded else { return }
        store.updateGenerator(recipe)
    }
}

/// Opens the generator from a password field and fills the field with the result.
struct GeneratePasswordButton: View {
    @EnvironmentObject private var store: VaultStore
    @Environment(\.uiScale) private var zoom
    let onUse: (String) -> Void
    @State private var open = false

    var body: some View {
        Button {
            open = true
        } label: {
            Image(systemName: "wand.and.stars").foregroundStyle(.secondary)
        }
        .buttonStyle(.borderless)
        .help("Generate a password")
        .sheet(isPresented: $open) {
            PasswordGeneratorView(onUse: { value in
                onUse(value)
                open = false
            }, onCancel: { open = false })
            .environmentObject(store)
            .environment(\.uiScale, zoom)
            .zSheetFrame(minWidth: 560, idealWidth: 640, minHeight: 520, idealHeight: 720)
        }
    }
}

// MARK: - Pieces

private struct StrengthBar: View {
    let strength: PasswordGenerator.Strength
    @Environment(\.uiScale) private var zoom

    var body: some View {
        HStack(spacing: 3 * zoom) {
            ForEach(0..<4) { i in
                Capsule()
                    .fill(i <= strength.rawValue ? AnyShapeStyle(tint.gradient) : AnyShapeStyle(Color.primary.opacity(0.1)))
                    .zFrame(width: 22, height: 5)
            }
        }
    }

    private var tint: Color { [Color.red, .orange, .yellow, .green][strength.rawValue] }
}

/// The saved words or numbers as removable chips.
private struct ListChips: View {
    @Binding var items: [String]
    let mono: Bool
    @Environment(\.uiScale) private var zoom

    var body: some View {
        if !items.isEmpty {
            FlowLayout(spacing: 6 * zoom) {
                ForEach(items, id: \.self) { item in
                    HStack(spacing: 5 * zoom) {
                        Text(item)
                            .zFont(.callout, design: mono ? .monospaced : nil)
                            .privacySensitive()
                        Button {
                            withAnimation(.snappy(duration: 0.15)) { items.removeAll { $0 == item } }
                        } label: {
                            Image(systemName: "xmark").zFont(.caption2, weight: .bold).foregroundStyle(.secondary)
                        }
                        .buttonStyle(.plain)
                        .help("Remove \(item)")
                    }
                    .padding(.leading, 10 * zoom)
                    .padding(.trailing, 7 * zoom)
                    .padding(.vertical, 4 * zoom)
                    .background(Capsule().fill(Color.primary.opacity(0.07)))
                    .overlay(Capsule().strokeBorder(Color.panelStroke))
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.vertical, 2 * zoom)
        }
    }
}

private struct AddListRow: View {
    let prompt: String
    @Binding var text: String
    let add: () -> Void
    @Environment(\.uiScale) private var zoom

    var body: some View {
        HStack(spacing: 8 * zoom) {
            Image(systemName: "plus.circle.fill").foregroundStyle(.secondary).zFrame(width: 18)
            TextField("Add", text: $text, prompt: Text(prompt))
                .labelsHidden()
                .autocorrectionDisabled()
                .onSubmit(add)
            if !text.trimmingCharacters(in: .whitespaces).isEmpty {
                Button("Add", action: add).buttonStyle(.zCompact)
            }
        }
    }
}

/// A − value + row; native steppers don't follow the app zoom.
private struct CountRow: View {
    let title: String
    let icon: String
    @Binding var value: Int
    let range: ClosedRange<Int>
    @Environment(\.uiScale) private var zoom

    var body: some View {
        LabeledContent {
            HStack(spacing: 8 * zoom) {
                Button { value = max(value - 1, range.lowerBound) } label: { Image(systemName: "minus") }
                    .buttonStyle(.zSquare)
                    .disabled(value <= range.lowerBound)
                Text("\(value)")
                    .zFont(.body, weight: .semibold, monospacedDigit: true)
                    .frame(minWidth: 22 * zoom)
                Button { value = min(value + 1, range.upperBound) } label: { Image(systemName: "plus") }
                    .buttonStyle(.zSquare)
                    .disabled(value >= range.upperBound)
            }
        } label: {
            RowLabel(title: title, icon: icon)
        }
    }
}
