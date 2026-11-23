import AppKit
import Carbon.HIToolbox
import Combine
import SwiftUI

// Menu bar quick access: a shield icon in the menu bar (and a global shortcut, ⌃⌥⌘V) opens a small
// Spotlight-style panel to unlock, search and copy without bringing up the main window.

// MARK: - Fields offered for each item

extension QuickCopy {
    /// The copy actions offered for an item, in display order.
    @MainActor
    static func fields(for target: VaultTarget, in c: VaultContents) -> [QuickCopy] {
        untrackedFields(for: target, in: c).map { $0.target == nil ? $0.tracked(target) : $0 }
    }

    @MainActor private static func untrackedFields(for target: VaultTarget, in c: VaultContents) -> [QuickCopy] {
        switch target {
        case .bank(let id):
            guard let bank = c.bank(id) else { return [] }
            let account = bank.accounts.first
            let web = bank.webAccess.first
            let app = bank.mobileApps.first
            return list(
                account.map { QuickCopy("Account No.", icon: "number", value: $0.accountNumber) },
                account.map { QuickCopy("IFSC", icon: "building.2", value: $0.ifsc) },
                account.map { QuickCopy("Customer ID", icon: "person.text.rectangle", value: $0.customerId) },
                web.map { QuickCopy("User ID", icon: "person.crop.circle", value: $0.userId) },
                web.map { QuickCopy("Password", icon: "key", risk: .standard, value: $0.password.value) },
                app.map { QuickCopy("App PIN", icon: "circle.grid.3x3", risk: .high, value: $0.loginPin.value) }
            )
        case .card(let id):
            guard let card = c.cards.first(where: { $0.id == id }) else { return [] }
            return list(
                QuickCopy("Number", icon: "creditcard", risk: .standard, value: card.number.value.filter(\.isNumber)),
                QuickCopy("Expiry", icon: "calendar", value: card.expiryText),
                QuickCopy("CVV", icon: "lock.rectangle", risk: .high, value: card.cvc.value),
                QuickCopy("Name", icon: "person", value: card.holder)
            )
        case .other(let id):
            guard let item = c.otherItems.first(where: { $0.id == id }) else { return [] }
            return list(
                QuickCopy("User Name", icon: "person.crop.circle", value: item.username),
                QuickCopy("Password", icon: "key", risk: .standard, value: item.password.value),
                QuickCopy("PIN", icon: "circle.grid.3x3", risk: .high, value: item.pin.value),
                TOTP(item.totp.value).map { totp in QuickCopy("Code", icon: "lock.badge.clock", risk: .standard) { totp.code() } },
                nextBackupCode(item)
            )
        case .profile:
            let p = c.profile
            var items: [QuickCopy?] = [
                QuickCopy("Name", icon: "person", value: p.name),
                QuickCopy("Email", icon: "envelope", value: p.primaryEmail),
                QuickCopy("Phone", icon: "phone", value: p.primaryPhone),
                QuickCopy("DOB", icon: "gift", value: p.dob),
            ]
            for kind in Profile.idKinds {
                if let doc = c.profileDocument(kind) {
                    items.append(QuickCopy("\(kind.shortTitle) No.", icon: kind.icon, risk: .standard, value: doc.number))
                }
            }
            items.append(QuickCopy("Address", icon: "house", value: p.address))
            return items.compactMap { $0 }.filter { !$0.value().trimmingCharacters(in: .whitespaces).isEmpty }
        case .document(let id):
            guard let doc = c.documents.first(where: { $0.id == id }) else { return [] }
            return list(
                QuickCopy(doc.kind.numberCopyLabel, icon: "number", risk: .standard, value: doc.number),
                QuickCopy("Name", icon: "person", value: doc.holderName),
                QuickCopy("DOB", icon: "gift", value: doc["dob"]),
                QuickCopy("Address", icon: "house", value: doc["address"])
            )
        }
    }

    /// What Return copies: the first secret (password, card or document number), else the first field.
    static func primaryIndex(_ fields: [QuickCopy]) -> Int? {
        fields.firstIndex { $0.risk != nil } ?? (fields.isEmpty ? nil : 0)
    }
}

// MARK: - Controller

@MainActor
final class QuickAccessController: ObservableObject {
    static let shared = QuickAccessController()

    /// Bumped every time the panel opens, so the view can reset its search.
    @Published private(set) var openCount = 0
    /// An item to reveal in the main window (consumed by `MainView`).
    @Published var openRequest: VaultTarget?

    private var store: VaultStore?
    private var statusItem: NSStatusItem?
    private var panel: QuickPanel?
    private var cancellables: Set<AnyCancellable> = []
    private var holdCount = 0

    var menuBarEnabled: Bool { UserDefaults.standard.bool(forKey: SettingsKey.menuBarIcon) }
    var hotKeyEnabled: Bool { UserDefaults.standard.bool(forKey: SettingsKey.quickAccessHotKey) }

    func install(store: VaultStore) {
        self.store = store
        store.$state
            .receive(on: RunLoop.main)
            .sink { [weak self] _ in self?.updateIcon() }
            .store(in: &cancellables)
        NotificationCenter.default.publisher(for: UserDefaults.didChangeNotification)
            .receive(on: RunLoop.main)
            .sink { [weak self] _ in self?.applySettings() }
            .store(in: &cancellables)
        applySettings()
    }

    func applySettings() {
        if menuBarEnabled, statusItem == nil {
            let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
            item.button?.target = self
            item.button?.action = #selector(statusClicked(_:))
            item.button?.sendAction(on: [.leftMouseUp, .rightMouseUp])
            item.button?.toolTip = "Asterism (⌃⌥⌘V)"
            statusItem = item
            updateIcon()
        } else if !menuBarEnabled, let item = statusItem {
            NSStatusBar.system.removeStatusItem(item)
            statusItem = nil
        }
        if hotKeyEnabled { GlobalHotKey.register { QuickAccessController.shared.toggle(fromMenuBar: false) } }
        else { GlobalHotKey.unregister() }
        panel?.sharingType = UserDefaults.standard.bool(forKey: SettingsKey.hideFromCapture) ? .none : .readOnly
    }

    private func updateIcon() {
        let unlocked = store?.state == .unlocked
        let image = NSImage(systemSymbolName: unlocked ? "lock.open" : "lock.shield",
                            accessibilityDescription: unlocked ? "Asterism, unlocked" : "Asterism, locked")
        image?.isTemplate = true
        statusItem?.button?.image = image
    }

    @objc private func statusClicked(_ sender: NSStatusBarButton) {
        if NSApp.currentEvent?.type == .rightMouseUp {
            showStatusMenu()
        } else {
            toggle(fromMenuBar: true)
        }
    }

    private func showStatusMenu() {
        guard let statusItem, let store else { return }
        let menu = NSMenu()
        menu.addItem(withTitle: "Quick Access", action: #selector(menuQuickAccess), keyEquivalent: "").target = self
        menu.addItem(withTitle: "Open Asterism", action: #selector(menuOpen), keyEquivalent: "").target = self
        let lock = menu.addItem(withTitle: "Lock Vault", action: store.state == .unlocked ? #selector(menuLock) : nil, keyEquivalent: "")
        lock.target = self
        let generate = menu.addItem(withTitle: "Copy New Password", action: store.state == .unlocked ? #selector(menuGenerate) : nil, keyEquivalent: "")
        generate.target = self
        menu.addItem(.separator())
        menu.addItem(withTitle: "Quit Asterism", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "")
        statusItem.menu = menu
        statusItem.button?.performClick(nil)
        statusItem.menu = nil
    }

    @objc private func menuQuickAccess() { show(fromMenuBar: true) }
    @objc private func menuOpen() { openMainWindow() }
    @objc private func menuLock() { store?.lock() }
    @objc private func menuGenerate() {
        guard let store, store.state == .unlocked else { return }
        copyNewPassword(store)
    }

    /// Copies a fresh password from the generator's saved lists.
    func copyNewPassword(_ store: VaultStore) {
        let password = PasswordGenerator.generate(store.contents.generator).text
        guard !password.isEmpty else { return }
        ClipboardGuard.shared.copy(password, sensitive: true)
        ToastCenter.shared.copied("New password", sensitive: true)
    }

    // MARK: Panel

    var isShown: Bool { panel?.isVisible == true }

    func toggle(fromMenuBar: Bool) {
        if isShown { hide() } else { show(fromMenuBar: fromMenuBar) }
    }

    func show(fromMenuBar: Bool) {
        guard let store else { return }
        let panel = self.panel ?? makePanel(store: store)
        self.panel = panel
        let zoom = min(Zoom.current, 1.5)
        let size = NSSize(width: 640 * zoom, height: 600 * zoom)
        panel.setContentSize(size)
        panel.setFrameOrigin(origin(for: size, fromMenuBar: fromMenuBar))
        panel.sharingType = UserDefaults.standard.bool(forKey: SettingsKey.hideFromCapture) ? .none : .readOnly
        openCount += 1
        panel.makeKeyAndOrderFront(nil)
        if store.state == .locked, store.hasDeviceKey, !store.busy {
            Task { await hold { await store.unlockWithTouchID() } }
        }
    }

    func hide() {
        panel?.orderOut(nil)
    }

    /// Keeps the panel open while a Touch ID prompt (another process) has focus.
    func hold(_ work: () async -> Void) async {
        holdCount += 1
        await work()
        holdCount -= 1
        panel?.makeKey()
    }

    fileprivate func panelResignedKey() {
        guard holdCount == 0, store?.busy != true else { return }
        hide()
    }

    func openMainWindow(revealing target: VaultTarget? = nil) {
        hide()
        NSApp.activate()
        if let window = NSApp.windows.first(where: { !($0 is QuickPanel) && $0.canBecomeMain }) {
            window.makeKeyAndOrderFront(nil)
        } else if let open = WindowOpener.openMain {
            open()
        } else {
            NSWorkspace.shared.open(Bundle.main.bundleURL)
        }
        if let target { openRequest = target }
    }

    private func makePanel(store: VaultStore) -> QuickPanel {
        let panel = QuickPanel(contentRect: NSRect(x: 0, y: 0, width: 580, height: 460),
                               styleMask: [.nonactivatingPanel, .titled, .fullSizeContentView],
                               backing: .buffered, defer: true)
        panel.titleVisibility = .hidden
        panel.titlebarAppearsTransparent = true
        panel.isMovableByWindowBackground = true
        panel.level = .floating
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .transient]
        panel.hidesOnDeactivate = false
        panel.isReleasedWhenClosed = false
        panel.isOpaque = false
        panel.backgroundColor = .clear
        for button in [NSWindow.ButtonType.closeButton, .miniaturizeButton, .zoomButton] {
            panel.standardWindowButton(button)?.isHidden = true
        }
        let effect = NSVisualEffectView()
        effect.material = .popover
        effect.blendingMode = .behindWindow
        effect.state = .active
        let host = NSHostingView(rootView: QuickAccessView()
            .environmentObject(store)
            .environmentObject(self)
            .modifier(QuickZoomRoot()))
        host.translatesAutoresizingMaskIntoConstraints = false
        effect.addSubview(host)
        NSLayoutConstraint.activate([
            host.leadingAnchor.constraint(equalTo: effect.leadingAnchor),
            host.trailingAnchor.constraint(equalTo: effect.trailingAnchor),
            host.topAnchor.constraint(equalTo: effect.topAnchor),
            host.bottomAnchor.constraint(equalTo: effect.bottomAnchor),
        ])
        panel.contentView = effect
        NotificationCenter.default.addObserver(forName: NSWindow.didResignKeyNotification, object: panel, queue: .main) { _ in
            MainActor.assumeIsolated { QuickAccessController.shared.panelResignedKey() }
        }
        return panel
    }

    private func origin(for size: NSSize, fromMenuBar: Bool) -> NSPoint {
        if fromMenuBar, let button = statusItem?.button, let window = button.window {
            let anchor = window.convertToScreen(button.convert(button.bounds, to: nil))
            let screen = window.screen?.visibleFrame ?? NSScreen.main?.visibleFrame ?? .zero
            let x = min(max(anchor.midX - size.width / 2, screen.minX + 8), screen.maxX - size.width - 8)
            return NSPoint(x: x, y: anchor.minY - size.height - 6)
        }
        let mouse = NSEvent.mouseLocation
        let screen = (NSScreen.screens.first { $0.frame.contains(mouse) } ?? NSScreen.main)?.visibleFrame ?? .zero
        return NSPoint(x: screen.midX - size.width / 2, y: screen.minY + screen.height * 0.72 - size.height / 2)
    }
}

final class QuickPanel: NSPanel {
    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }

    override func cancelOperation(_ sender: Any?) {
        orderOut(nil)
    }
}

/// Lets AppKit code reopen the SwiftUI main window after it was closed.
@MainActor
enum WindowOpener {
    static var openMain: (() -> Void)?
}

private struct QuickZoomRoot: ViewModifier {
    @AppStorage(SettingsKey.uiScale) private var scale = Zoom.defaultScale

    func body(content: Content) -> some View {
        let s = min(scale, 1.5)
        content
            .zFont(.body)
            .controlSize(Zoom.controlSize(for: s))
            .environment(\.uiScale, s)
            .modifier(ThemeRoot())
    }
}

// MARK: - Global shortcut

/// ⌃⌥⌘V from any app. Carbon hot keys work inside the sandbox and need no Accessibility permission.
@MainActor
enum GlobalHotKey {
    private static var hotKey: EventHotKeyRef?
    private static var handler: EventHandlerRef?
    private static var action: (() -> Void)?

    static func register(_ action: @escaping () -> Void) {
        self.action = action
        guard hotKey == nil else { return }
        if handler == nil {
            var spec = EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed))
            InstallEventHandler(GetApplicationEventTarget(), { _, _, _ in
                DispatchQueue.main.async { MainActor.assumeIsolated { GlobalHotKey.action?() } }
                return noErr
            }, 1, &spec, nil, &handler)
        }
        let id = EventHotKeyID(signature: OSType(0x4256_4C54), id: 1)   // "BVLT"
        RegisterEventHotKey(UInt32(kVK_ANSI_V), UInt32(cmdKey | optionKey | controlKey), id,
                            GetApplicationEventTarget(), 0, &hotKey)
    }

    static func unregister() {
        if let hotKey { UnregisterEventHotKey(hotKey) }
        hotKey = nil
    }
}

// MARK: - Panel content

struct QuickAccessView: View {
    @EnvironmentObject private var store: VaultStore
    @EnvironmentObject private var controller: QuickAccessController

    var body: some View {
        Group {
            switch store.state {
            case .unlocked: QuickSearchView()
            case .locked: QuickLockedView()
            case .needsSetup:
                QuickMessageView(icon: "lock.shield", title: "Set up your vault",
                                 message: "Open Asterism to create your vault first.")
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .overlay(alignment: .bottom) { ToastOverlay().padding(.bottom, 30) }
        .background {
            // Esc closes the panel.
            Button("") { controller.hide() }.keyboardShortcut(.cancelAction).opacity(0)
        }
    }
}

private struct QuickLockedView: View {
    @EnvironmentObject private var store: VaultStore
    @EnvironmentObject private var controller: QuickAccessController
    @Environment(\.uiScale) private var zoom

    var body: some View {
        VStack(spacing: 0) {
        VStack(spacing: 14 * zoom) {
            Spacer()
            AppIconView(size: 72)
            Text("Asterism is locked").zFont(.title3, weight: .semibold)
            if store.hasDeviceKey {
                Button {
                    Task { await controller.hold { await store.unlockWithTouchID() } }
                } label: {
                    Label("Unlock with Touch ID", systemImage: "touchid")
                }
                .buttonStyle(.zProminent)
                .keyboardShortcut(.defaultAction)
                .disabled(store.busy)
            } else {
                Text("Touch ID isn't set up. Open Asterism to unlock with your recovery key.")
                    .foregroundStyle(.secondary).multilineTextAlignment(.center)
                Button("Open Asterism") { controller.openMainWindow() }.buttonStyle(.zBordered)
            }
            if let error = store.errorMessage {
                Text(error).zFont(.caption).foregroundStyle(.red).multilineTextAlignment(.center)
            }
            Spacer()
        }
        .padding(.horizontal, 24 * zoom)
        QuickFooter(hints: [("esc", "Close")])
        }
    }
}

private struct QuickMessageView: View {
    let icon: String
    let title: String
    let message: String
    @EnvironmentObject private var controller: QuickAccessController
    @Environment(\.uiScale) private var zoom

    var body: some View {
        VStack(spacing: 12 * zoom) {
            Image(systemName: icon).zFont(size: 40).foregroundStyle(.secondary)
            Text(title).zFont(.title3, weight: .semibold)
            Text(message).foregroundStyle(.secondary)
            Button("Open Asterism") { controller.openMainWindow() }.buttonStyle(.zProminent)
        }
        .padding(24 * zoom)
    }
}

struct QuickEntry: Identifiable, Hashable {
    var id: VaultTarget { target }
    let target: VaultTarget
    let title: String
    let subtitle: String
}

private struct QuickSearchView: View {
    @EnvironmentObject private var store: VaultStore
    @EnvironmentObject private var controller: QuickAccessController
    @Environment(\.uiScale) private var zoom
    @State private var query = ""
    @State private var selected: VaultTarget?
    @FocusState private var searchFocused: Bool

    var body: some View {
        let home = query.trimmingCharacters(in: .whitespaces).isEmpty
        let entries = home ? [] : Self.entries(query, in: store.contents)
        let current = entries.first { $0.target == selected } ?? entries.first
        let fields = current.map { QuickCopy.fields(for: $0.target, in: store.contents) } ?? []

        VStack(spacing: 0) {
            HStack(spacing: 10 * zoom) {
                Image(systemName: "magnifyingglass").zFont(.title3).foregroundStyle(.secondary)
                TextField("Search, or copy straight from below", text: $query)
                    .textFieldStyle(.plain)
                    .zFont(.title3)
                    .focused($searchFocused)
                    .onSubmit { copyPrimary(fields, profile: current?.target == .profile, close: true) }
                    .onKeyPress(.downArrow) { move(1, in: entries); return .handled }
                    .onKeyPress(.upArrow) { move(-1, in: entries); return .handled }
                if !query.isEmpty {
                    Button { query = "" } label: { Image(systemName: "xmark.circle.fill").foregroundStyle(.tertiary) }
                        .buttonStyle(.plain)
                }
            }
            .padding(.horizontal, 16 * zoom)
            .padding(.top, 16 * zoom)
            .padding(.bottom, 12 * zoom)

            Divider()

            if home {
                QuickHomeView()
            } else if entries.isEmpty {
                VStack(spacing: 6 * zoom) {
                    Spacer()
                    Image(systemName: "magnifyingglass").zFont(size: 28).foregroundStyle(.tertiary)
                    Text(store.contents.banks.isEmpty && store.contents.cards.isEmpty && store.contents.otherItems.isEmpty && store.contents.profile.isEmpty
                         && store.contents.documents.isEmpty ? "Your vault is empty" : "No matches")
                        .foregroundStyle(.secondary)
                    Spacer()
                }
                .frame(maxWidth: .infinity)
            } else {
                ScrollViewReader { proxy in
                    ScrollView {
                        LazyVStack(spacing: 2 * zoom) {
                            if query.isEmpty {
                                Text("RECENT").zFont(.caption2, weight: .semibold).foregroundStyle(.tertiary)
                                    .frame(maxWidth: .infinity, alignment: .leading)
                                    .padding(.horizontal, 10 * zoom).padding(.top, 4 * zoom)
                            }
                            ForEach(entries) { entry in
                                QuickRow(entry: entry, selected: entry.target == current?.target,
                                         fields: entry.target == current?.target ? fields : []) {
                                    selected = entry.target
                                    searchFocused = true
                                }
                                .id(entry.target)
                            }
                        }
                        .padding(8 * zoom)
                    }
                    .onChange(of: selected) { _, target in
                        guard let target else { return }
                        withAnimation(.easeOut(duration: 0.12)) { proxy.scrollTo(target) }
                    }
                }
            }

            QuickFooter(hints: home
                        ? [("⌘1–9", "Copy detail"), ("⌘G", "New password"), ("⌘O", "Open app"), ("⌘L", "Lock"), ("esc", "Close")]
                        : [("↩", fields.isEmpty ? "" : "Copy \((current?.target == .profile ? 0 : QuickCopy.primaryIndex(fields)).map { fields[$0].title } ?? "")"),
                           ("⌘1–4", "Copy field"), ("⌘G", "New password"), ("⌘O", "Open"), ("⌘L", "Lock"), ("esc", "Close")]
                        .filter { !$0.1.isEmpty })
        }
        .background { shortcuts(fields: fields, current: current) }
        .onAppear { reset() }
        .onChange(of: controller.openCount) { _, _ in reset() }
        .onChange(of: query) { _, _ in selected = nil }
    }

    private func reset() {
        query = ""
        selected = nil
        searchFocused = true
    }

    private func move(_ delta: Int, in entries: [QuickEntry]) {
        guard !entries.isEmpty else { return }
        let index = entries.firstIndex { $0.target == selected } ?? 0
        selected = entries[min(max(index + delta, 0), entries.count - 1)].target
    }

    private func copyPrimary(_ fields: [QuickCopy], profile: Bool, close: Bool) {
        guard let i = profile ? (fields.isEmpty ? nil : 0) : QuickCopy.primaryIndex(fields) else { return }
        copy(fields[i], close: close)
    }

    private func copy(_ field: QuickCopy, close: Bool) {
        Task {
            await controller.hold { await field.perform(store) }
            if close {
                try? await Task.sleep(for: .milliseconds(450))
                controller.hide()
            }
        }
    }

    private func shortcuts(fields: [QuickCopy], current: QuickEntry?) -> some View {
        ZStack {
            ForEach(Array(fields.prefix(4).enumerated()), id: \.element.id) { index, field in
                Button("") { copy(field, close: false) }
                    .keyboardShortcut(KeyEquivalent(Character("\(index + 1)")), modifiers: .command)
            }
            Button("") { controller.openMainWindow(revealing: current?.target) }
                .keyboardShortcut("o", modifiers: .command)
            Button("") { store.lock() }
                .keyboardShortcut("l", modifiers: .command)
            Button("") { controller.copyNewPassword(store) }
                .keyboardShortcut("g", modifiers: .command)
        }
        .opacity(0)
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }

    static func entries(_ query: String, in c: VaultContents) -> [QuickEntry] {
        let q = query.trimmingCharacters(in: .whitespaces)
        if q.isEmpty {
            let me = c.profile.isEmpty ? [] : [QuickEntry(target: .profile, title: c.profile.name.isEmpty ? "My Profile" : c.profile.name,
                                                          subtitle: "My Profile")]
            return me + RecentItem.all(in: c).prefix(30).map { QuickEntry(target: $0.target, title: $0.title, subtitle: $0.kind) }
        }
        return VaultSearch.search(q, in: c).prefix(50).map { QuickEntry(target: $0.target, title: $0.title, subtitle: $0.subtitle) }
    }
}

private struct QuickRow: View {
    @Environment(\.themeAccent) private var accent
    let entry: QuickEntry
    let selected: Bool
    let fields: [QuickCopy]
    let select: () -> Void
    @EnvironmentObject private var store: VaultStore
    @EnvironmentObject private var controller: QuickAccessController
    @Environment(\.uiScale) private var zoom
    @State private var hovering = false

    var body: some View {
        VStack(alignment: .leading, spacing: 8 * zoom) {
            HStack(spacing: 6 * zoom) {
                Button(action: select) {
                    TargetRow(target: entry.target, title: entry.title, subtitle: entry.subtitle)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                if entry.target != .profile {
                    let pinned = store.contents.quickPins.accounts.contains(entry.target.key)
                    Button {
                        store.updateQuickPins { pins in
                            if let i = pins.accounts.firstIndex(of: entry.target.key) { pins.accounts.remove(at: i) }
                            else { pins.accounts.append(entry.target.key) }
                        }
                    } label: {
                        Image(systemName: pinned ? "pin.fill" : "pin")
                    }
                    .buttonStyle(.plain)
                    .foregroundStyle(pinned ? AnyShapeStyle(.tint) : AnyShapeStyle(.tertiary))
                    .opacity(pinned || hovering || selected ? 1 : 0)
                    .help(pinned ? "Unpin from the home screen" : "Pin to the home screen")
                }
            }

            if selected {
                if fields.isEmpty {
                    Text("Nothing to copy. Press ⌘O to open it.").zFont(.caption).foregroundStyle(.secondary)
                        .padding(.leading, 40 * zoom)
                } else {
                    FlowLayout(spacing: 6 * zoom) {
                        ForEach(Array(fields.enumerated()), id: \.element.id) { index, field in
                            Button {
                                Task { await controller.hold { await field.perform(store) } }
                            } label: {
                                Label(field.title, systemImage: field.icon)
                            }
                            .buttonStyle(.zCompact)
                            .help(index < 4 ? "Copy \(field.title) (⌘\(index + 1))" : "Copy \(field.title)")
                        }
                    }
                    .padding(.leading, 40 * zoom)
                    .padding(.bottom, 2 * zoom)
                }
            }
        }
        .padding(.horizontal, 10 * zoom)
        .padding(.vertical, 6 * zoom)
        .background {
            RoundedRectangle(cornerRadius: 9 * zoom, style: .continuous)
                .fill(selected ? accent.opacity(0.16) : Color.primary.opacity(hovering ? 0.05 : 0))
        }
        .onHover { hovering = $0 }
    }
}

private struct QuickFooter: View {
    let hints: [(String, String)]
    @Environment(\.uiScale) private var zoom

    var body: some View {
        VStack(spacing: 0) {
            Divider()
            HStack(spacing: 14 * zoom) {
                ForEach(hints, id: \.0) { key, label in
                    HStack(spacing: 4 * zoom) {
                        Text(key)
                            .zFont(.caption2, weight: .semibold)
                            .padding(.horizontal, 5 * zoom).padding(.vertical, 1)
                            .background(Color.primary.opacity(0.08), in: RoundedRectangle(cornerRadius: 4 * zoom))
                        Text(label).zFont(.caption)
                    }
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                }
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 16 * zoom)
            .padding(.vertical, 9 * zoom)
        }
    }
}
