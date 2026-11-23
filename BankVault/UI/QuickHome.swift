import AppKit
import SwiftUI

/// What the menu bar panel shows before you type: pinned details, pinned accounts and every 2FA code,
/// each one click (or ⌘ number) from the clipboard.
struct QuickHomeView: View {
    @Environment(\.themeAccent) private var accent
    @EnvironmentObject private var store: VaultStore
    @EnvironmentObject private var controller: QuickAccessController
    @Environment(\.uiScale) private var zoom
    @State private var editingDetails = false
    @State private var editingAccounts = false

    var body: some View {
        let c = store.contents
        let details = c.pinnedDetails
        ScrollView {
            VStack(alignment: .leading, spacing: 16 * zoom) {
                detailsSection(c, pinned: details)
                accountsSection(c)
                codesSection(c)
            }
            .padding(.horizontal, 14 * zoom)
            .padding(.vertical, 12 * zoom)
        }
        .background { shortcuts(details) }
    }

    // MARK: Basic details

    private func detailsSection(_ c: VaultContents, pinned: [QuickDetail]) -> some View {
        VStack(alignment: .leading, spacing: 8 * zoom) {
            SectionTitle(title: "Basic Details", icon: "person.text.rectangle", editing: $editingDetails,
                         help: "Choose which details appear here")
            if editingDetails {
                let all = c.quickDetails
                if all.isEmpty {
                    note("Add your details in My Profile first.")
                } else {
                    note("Tap to pin or unpin. Pinned details copy with ⌘1–9 in this order.")
                    FlowLayout(spacing: 6 * zoom) {
                        ForEach(all) { d in
                            let on = pinned.contains { $0.key == d.key }
                            Button { toggleDetail(d, pinned: pinned) } label: {
                                HStack(spacing: 5 * zoom) {
                                    Image(systemName: on ? "pin.fill" : "pin").zFont(.caption)
                                    Text(d.title).zFont(.callout, weight: on ? .semibold : .regular)
                                }
                                .padding(.horizontal, 10 * zoom).padding(.vertical, 5 * zoom)
                                .foregroundStyle(on ? AnyShapeStyle(.white) : AnyShapeStyle(.primary))
                                .background(Capsule().fill(on ? AnyShapeStyle(accent.gradient) : AnyShapeStyle(Color.primary.opacity(0.07))))
                                .contentShape(Capsule())
                            }
                            .buttonStyle(.plain)
                        }
                    }
                }
            } else if pinned.isEmpty {
                note(c.quickDetails.isEmpty ? "Add your details in My Profile, then pin the ones you copy most."
                                            : "Nothing pinned. Click the pin to choose details.")
            } else {
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 170 * zoom), spacing: 6 * zoom)], spacing: 6 * zoom) {
                    ForEach(Array(pinned.enumerated()), id: \.element.id) { i, d in
                        DetailTile(detail: d, shortcut: i < 9 ? i + 1 : nil) { copy(d) }
                    }
                }
            }
        }
    }

    // MARK: Accounts

    private func accountsSection(_ c: VaultContents) -> some View {
        let pinned = c.pinnedAccounts
        let suggestions = pinned.isEmpty ? Array(RecentItem.all(in: c).map(\.target).filter {
            if case .other(let id) = $0 { return c.otherItems.first { $0.id == id }.map { !$0.password.value.isEmpty } ?? false }
            if case .bank = $0 { return true }
            return false
        }.prefix(3)) : []
        return VStack(alignment: .leading, spacing: 8 * zoom) {
            SectionTitle(title: "Passwords", icon: "key", editing: $editingAccounts, help: "Unpin accounts")
            if pinned.isEmpty {
                note("Pin the accounts you sign in to most: search for one and click its pin.")
                ForEach(suggestions, id: \.self) { t in
                    AccountRow(target: t, pinned: false, editing: true) { togglePin(t) }
                }
            } else {
                ForEach(pinned, id: \.self) { t in
                    AccountRow(target: t, pinned: true, editing: editingAccounts) { togglePin(t) }
                }
            }
        }
    }

    // MARK: 2FA

    private func codesSection(_ c: VaultContents) -> some View {
        let items = c.twoFactorItems
        return VStack(alignment: .leading, spacing: 8 * zoom) {
            HStack(spacing: 6 * zoom) {
                Image(systemName: "lock.badge.clock").foregroundStyle(.secondary)
                Text("2FA CODES").zFont(.caption, weight: .semibold).foregroundStyle(.secondary)
                Spacer()
            }
            if items.isEmpty {
                note("No 2FA codes yet. Import them from your authenticator app in Asterism.")
            } else {
                TimelineView(.periodic(from: .now, by: 1)) { context in
                    LazyVGrid(columns: [GridItem(.adaptive(minimum: 140 * zoom), spacing: 6 * zoom)], spacing: 6 * zoom) {
                        ForEach(items, id: \.item.id) { entry in
                            CodeTile(title: entry.item.title, subtitle: entry.item.username, totp: entry.totp, date: context.date) {
                                copyCode(entry.item, entry.totp)
                            }
                        }
                    }
                }
            }
        }
    }

    // MARK: Helpers

    private func note(_ text: String) -> some View {
        Text(text).zFont(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
    }

    private func shortcuts(_ details: [QuickDetail]) -> some View {
        ZStack {
            ForEach(Array(details.prefix(9).enumerated()), id: \.element.id) { i, d in
                Button("") { copy(d) }.keyboardShortcut(KeyEquivalent(Character("\(i + 1)")), modifiers: .command)
            }
        }
        .opacity(0).allowsHitTesting(false).accessibilityHidden(true)
    }

    private func copy(_ d: QuickDetail) {
        var field = QuickCopy(d.title, icon: d.icon, risk: d.secret ? .standard : nil, value: d.value)
        if d.key.hasPrefix("doc."), let kind = DocumentKind(rawValue: String(d.key.dropFirst(4))),
           let doc = store.contents.profileDocument(kind) {
            field = field.tracked(.document(doc.id), as: "Number")
        } else {
            field = field.tracked(.profile)
        }
        Task { await controller.hold { await field.perform(store) } }
    }

    private func copyCode(_ item: OtherItem, _ totp: TOTP) {
        let field = QuickCopy("\(item.title) code", icon: "lock.badge.clock", risk: .standard) { totp.code() }
            .tracked(.other(item.id), as: "Code")
        Task { await controller.hold { await field.perform(store) } }
    }

    private func toggleDetail(_ d: QuickDetail, pinned: [QuickDetail]) {
        var keys = pinned.map(\.key)
        if let i = keys.firstIndex(of: d.key) { keys.remove(at: i) } else { keys.append(d.key) }
        store.updateQuickPins { $0.details = keys }
    }

    private func togglePin(_ t: VaultTarget) {
        store.updateQuickPins { pins in
            if let i = pins.accounts.firstIndex(of: t.key) { pins.accounts.remove(at: i) } else { pins.accounts.append(t.key) }
        }
    }
}

// MARK: - Pieces

private struct SectionTitle: View {
    let title: String
    let icon: String
    @Binding var editing: Bool
    let help: String
    @Environment(\.uiScale) private var zoom

    var body: some View {
        HStack(spacing: 6 * zoom) {
            Image(systemName: icon).foregroundStyle(.secondary)
            Text(title.uppercased()).zFont(.caption, weight: .semibold).foregroundStyle(.secondary)
            Spacer()
            Button {
                withAnimation(.snappy(duration: 0.15)) { editing.toggle() }
            } label: {
                Label(editing ? "Done" : "Edit", systemImage: editing ? "checkmark" : "pin")
                    .zFont(.caption, weight: .medium)
            }
            .buttonStyle(.plain)
            .foregroundStyle(editing ? AnyShapeStyle(.tint) : AnyShapeStyle(.secondary))
            .help(help)
        }
    }
}

private struct DetailTile: View {
    let detail: QuickDetail
    let shortcut: Int?
    let action: () -> Void
    @Environment(\.uiScale) private var zoom
    @State private var hovering = false

    var body: some View {
        Button(action: action) {
            HStack(spacing: 8 * zoom) {
                Image(systemName: detail.icon).foregroundStyle(.tint).zFrame(width: 18)
                VStack(alignment: .leading, spacing: 1) {
                    Text(detail.title).zFont(.callout, weight: .medium).lineLimit(1)
                    Text(detail.preview).zFont(.caption).foregroundStyle(.secondary).lineLimit(1).privacySensitive()
                }
                Spacer(minLength: 0)
                if hovering {
                    Image(systemName: "doc.on.doc").zFont(.caption).foregroundStyle(.secondary)
                } else if let shortcut {
                    Text("⌘\(shortcut)").zFont(.caption2, weight: .semibold).foregroundStyle(.tertiary)
                }
            }
            .padding(.horizontal, 10 * zoom)
            .padding(.vertical, 7 * zoom)
            .background(Color.primary.opacity(hovering ? 0.1 : 0.055), in: RoundedRectangle(cornerRadius: 8 * zoom, style: .continuous))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hovering = $0 }
        .help("Copy \(detail.title)")
    }
}

/// A pinned account with its copy buttons inline: user name, password, 2FA code…
private struct AccountRow: View {
    let target: VaultTarget
    let pinned: Bool
    let editing: Bool
    let togglePin: () -> Void
    @EnvironmentObject private var store: VaultStore
    @EnvironmentObject private var controller: QuickAccessController
    @Environment(\.uiScale) private var zoom

    var body: some View {
        let c = store.contents
        let (title, subtitle) = Self.names(target, c)
        let fields = QuickCopy.fields(for: target, in: c).filter { $0.title != "Backup Code" }
        HStack(spacing: 8 * zoom) {
            TargetIcon(target: target, title: title)
            VStack(alignment: .leading, spacing: 1) {
                Text(title).zFont(.callout, weight: .medium).lineLimit(1)
                if !subtitle.isEmpty { Text(subtitle).zFont(.caption).foregroundStyle(.secondary).lineLimit(1) }
            }
            .frame(minWidth: 90 * zoom, maxWidth: .infinity, alignment: .leading)
            ForEach(fields.prefix(3)) { f in
                Button {
                    Task { await controller.hold { await f.perform(store) } }
                } label: {
                    Label(f.title, systemImage: f.icon).labelStyle(TightLabelStyle())
                }
                .buttonStyle(.zCompact)
                .help("Copy \(f.title)")
            }
            if editing || !pinned {
                Button(action: togglePin) {
                    Image(systemName: pinned ? "pin.slash" : "pin")
                }
                .buttonStyle(.plain)
                .foregroundStyle(pinned ? AnyShapeStyle(.secondary) : AnyShapeStyle(.tint))
                .help(pinned ? "Unpin" : "Pin")
            } else {
                Button { controller.openMainWindow(revealing: target) } label: { Image(systemName: "arrow.up.forward.square") }
                    .buttonStyle(.plain).foregroundStyle(.tertiary)
                    .help("Open in Asterism")
            }
        }
        .padding(.horizontal, 10 * zoom)
        .padding(.vertical, 6 * zoom)
        .background(Color.primary.opacity(0.045), in: RoundedRectangle(cornerRadius: 8 * zoom, style: .continuous))
    }

    static func names(_ t: VaultTarget, _ c: VaultContents) -> (String, String) {
        switch t {
        case .bank(let id):
            let b = c.bank(id)
            return (b?.name ?? "Bank", b?.webAccess.first?.userId ?? "")
        case .card(let id):
            let card = c.cards.first { $0.id == id }
            return (card?.displayName ?? "Card", card.map { "•••• \($0.number.value.suffix(4))" } ?? "")
        case .other(let id):
            let i = c.otherItems.first { $0.id == id }
            return (i?.title ?? "Item", i?.username ?? "")
        case .document(let id):
            let d = c.documents.first { $0.id == id }
            return (d?.displayName ?? "Document", d?.holderName ?? "")
        case .profile:
            return (c.profile.name.isEmpty ? "My Profile" : c.profile.name, "My Profile")
        }
    }
}

struct TargetIcon: View {
    let target: VaultTarget
    let title: String
    var size: CGFloat = 24
    @EnvironmentObject private var store: VaultStore

    var body: some View {
        switch target {
        case .bank: EntryIcon(target: target, size: size) { InitialsBadge(name: title, size: size) }
        case .card(let id): CardTile(network: store.contents.cards.first { $0.id == id }?.network ?? "", size: size)
        case .other(let id):
            let kind = store.contents.otherItems.first { $0.id == id }?.kind ?? .other
            EntryIcon(target: target, size: size) { IconTile(symbol: kind.icon, color: kind.color, size: size) }
        case .document(let id):
            let kind = store.contents.documents.first { $0.id == id }?.kind ?? .other
            IconTile(symbol: kind.icon, color: kind.color, size: size)
        case .profile: ProfileAvatar(profile: store.contents.profile, size: size)
        }
    }
}

private struct CodeTile: View {
    @Environment(\.themeAccent) private var accent
    let title: String
    let subtitle: String
    let totp: TOTP
    let date: Date
    let action: () -> Void
    @Environment(\.uiScale) private var zoom
    @State private var hovering = false

    var body: some View {
        let code = totp.code(at: date)
        let left = totp.secondsRemaining(at: date)
        Button(action: action) {
            HStack(spacing: 8 * zoom) {
                VStack(alignment: .leading, spacing: 1) {
                    Text(title).zFont(.caption, weight: .medium).foregroundStyle(.secondary).lineLimit(1)
                    Text(code.prefix(code.count / 2) + " " + code.suffix(code.count - code.count / 2))
                        .zFont(.title3, weight: .semibold, design: .monospaced)
                        .foregroundStyle(left <= 5 ? AnyShapeStyle(.orange) : AnyShapeStyle(.primary))
                        .privacySensitive()
                }
                Spacer(minLength: 0)
                ZStack {
                    Circle().stroke(Color.primary.opacity(0.12), lineWidth: 2.5 * zoom)
                    Circle().trim(from: 0, to: Double(left) / Double(totp.period))
                        .stroke(left <= 5 ? Color.orange : accent, style: StrokeStyle(lineWidth: 2.5 * zoom, lineCap: .round))
                        .rotationEffect(.degrees(-90))
                    Text("\(left)").zFont(.caption2, monospacedDigit: true).foregroundStyle(.secondary)
                }
                .zFrame(width: 22, height: 22)
            }
            .padding(.horizontal, 10 * zoom)
            .padding(.vertical, 6 * zoom)
            .background(Color.primary.opacity(hovering ? 0.1 : 0.055), in: RoundedRectangle(cornerRadius: 8 * zoom, style: .continuous))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hovering = $0 }
        .help(subtitle.isEmpty ? "Copy code for \(title)" : "Copy code for \(title) (\(subtitle))")
    }
}
