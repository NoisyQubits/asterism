import Charts
import SwiftUI

// MARK: - Dashboard

struct DashboardView: View {
    @EnvironmentObject private var store: VaultStore
    @EnvironmentObject private var nav: NavigationModel
    @AppStorage(SettingsKey.autoLockSeconds) private var autoLock = 120
    @AppStorage(SettingsKey.trackUsage) private var trackUsage = true
    @Environment(\.uiScale) private var zoom
    @State private var showAllUsage = false

    var body: some View {
        let c = store.contents
        let now = Date()
        let week = Calendar.current.date(byAdding: .day, value: -7, to: now)!
        let twoWeeks = Calendar.current.date(byAdding: .day, value: -14, to: now)!
        let thisWeek = c.useCount(since: week)
        let lastWeek = c.useCount(since: twoWeeks) - thisWeek
        let entries = c.entryUsage()
        let codes = c.usageStats(kinds: [.code])
        let recent = c.recentUses(limit: 6)

        ScrollView {
            VStack(alignment: .leading, spacing: 18 * zoom) {
                header(c)
                counts(c)

                DashCard(title: "Activity", icon: "chart.bar.xaxis", trailing: {
                    if !c.usage.isEmpty {
                        Button("All Usage…") { showAllUsage = true }.buttonStyle(.zCompact)
                    }
                }) {
                    if c.usage.isEmpty {
                        EmptyNote(text: trackUsage
                                  ? "Copy a password, code or detail and it shows up here: which ones you use most, and when."
                                  : "Usage tracking is off. Turn it on in Settings → Privacy to see what you copy most.")
                    } else {
                        ActivitySummary(c: c, thisWeek: thisWeek, lastWeek: lastWeek, week: week)
                    }
                }

                if !c.usage.isEmpty {
                    TwoColumns {
                        DashCard(title: "Most Used", icon: "flame") {
                            if entries.isEmpty { EmptyNote(text: "Nothing copied yet.") }
                            let top = Array(entries.prefix(6))
                            let peak = top.first?.count ?? 1
                            ForEach(top) { e in
                                UsageRow(target: e.target, title: c.title(of: e.target),
                                         subtitle: e.fields.prefix(2).map { "\($0.name) \($0.count)" }.joined(separator: " · "),
                                         count: e.count, fraction: Double(e.count) / Double(peak)) { nav.open(e.target, in: c) }
                            }
                        }
                        DashCard(title: "2FA Codes", icon: "lock.badge.clock") {
                            if codes.isEmpty { EmptyNote(text: "No verification codes copied yet.") }
                            let top = Array(codes.prefix(6))
                            let peak = top.first?.count ?? 1
                            ForEach(top) { s in
                                UsageRow(target: s.target, title: c.title(of: s.target),
                                         subtitle: "Used \(s.last.formatted(.relative(presentation: .named)))",
                                         count: s.count, fraction: Double(s.count) / Double(peak)) { nav.open(s.target, in: c) }
                            }
                        }
                    }
                }

                TwoColumns {
                    DashCard(title: "Recently Copied", icon: "clock.arrow.circlepath") {
                        if recent.isEmpty { EmptyNote(text: "Nothing copied yet.") }
                        ForEach(Array(recent.enumerated()), id: \.offset) { _, r in
                            UsageRow(target: r.target, title: c.title(of: r.target), subtitle: r.event.field,
                                     trailing: r.event.at.formatted(.relative(presentation: .named))) { nav.open(r.target, in: c) }
                        }
                    }
                    DashCard(title: "Recently Updated", icon: "pencil.line") {
                        let updated = RecentItem.all(in: c).prefix(6)
                        if updated.isEmpty { EmptyNote(text: "Add a bank, card or password to get started.") }
                        ForEach(Array(updated)) { item in
                            UsageRow(target: item.target, title: item.title, subtitle: item.kind,
                                     trailing: item.updatedAt.formatted(.relative(presentation: .named))) { nav.open(item.target, in: c) }
                        }
                    }
                }

                TwoColumns {
                    let expiring = ExpiringItem.all(in: c)
                    DashCard(title: "Renewals Due", icon: "calendar.badge.exclamationmark") {
                        if expiring.isEmpty { EmptyNote(text: "Nothing expires in the next 90 days.") }
                        ForEach(expiring.prefix(5)) { item in
                            let status = ExpiryStatus(item.date) ?? .valid
                            UsageRow(target: item.target, title: item.title,
                                     subtitle: "\(item.what) · \(DocDate.format(item.date))",
                                     trailing: status == .expired ? "Expired" : DocDate.relative(item.date).capitalizedFirst,
                                     trailingColor: status == .expired ? .red : .orange) { nav.open(item.target, in: c) }
                        }
                    }
                    DashCard(title: "Security", icon: "lock.shield") {
                        securityRows
                    }
                }
            }
            .padding(.horizontal, 24 * zoom)
            .padding(.vertical, 20 * zoom)
            .frame(maxWidth: 1100 * zoom)
            .frame(maxWidth: .infinity)
        }
        .sheet(isPresented: $showAllUsage) { AllUsageSheet() }
    }

    // MARK: Header and counts

    private func header(_ c: VaultContents) -> some View {
        let hour = Calendar.current.component(.hour, from: Date())
        let greeting = hour < 5 ? "Good night" : hour < 12 ? "Good morning" : hour < 17 ? "Good afternoon" : "Good evening"
        let first = c.profile.name.split(separator: " ").first.map(String.init) ?? ""
        return HStack(alignment: .center, spacing: 14 * zoom) {
            if !c.profile.isEmpty { ProfileAvatar(profile: c.profile, size: 46) }
            VStack(alignment: .leading, spacing: 2 * zoom) {
                Text(first.isEmpty ? greeting : "\(greeting), \(first)")
                    .zFont(size: 24, weight: .bold, design: .rounded)
                Text(Date().formatted(.dateTime.weekday(.wide).day().month(.wide)))
                    .zFont(.callout).foregroundStyle(.secondary)
            }
            Spacer()
        }
    }

    private func counts(_ c: VaultContents) -> some View {
        let passwords = c.otherItems.count
        let codes = c.otherItems.filter { !$0.totp.value.isEmpty }.count
        return LazyVGrid(columns: Array(repeating: GridItem(.flexible(minimum: 96 * zoom), spacing: 12 * zoom), count: 5), spacing: 12 * zoom) {
            StatTile(title: "Bank Accounts", count: c.accountCount, icon: "banknote.fill", color: .teal) { nav.section = .banks }
            StatTile(title: "Cards", count: c.cards.count, icon: "creditcard.fill", color: CardKind.credit.color) {
                nav.section = .cards
            }
            StatTile(title: "Passwords", count: passwords, icon: SidebarSection.otherItems.icon, color: SidebarSection.otherItems.color) {
                nav.section = .otherItems
            }
            StatTile(title: "2FA Codes", count: codes, icon: "lock.badge.clock.fill", color: .indigo) { nav.section = .otherItems }
            StatTile(title: "Documents", count: c.documents.count, icon: SidebarSection.documents.icon, color: SidebarSection.documents.color) {
                nav.section = .documents
            }
        }
    }

    @ViewBuilder private var securityRows: some View {
        status("Touch ID", icon: "touchid", ok: store.hasDeviceKey, value: store.hasDeviceKey ? "Enrolled" : "Not enrolled")
        status("Recovery Key", icon: "key.horizontal", ok: true,
               value: store.recoveryKeyCreatedAt?.formatted(date: .abbreviated, time: .omitted) ?? "—")
        if let last = UserDefaults.standard.object(forKey: SettingsKey.lastBackupAt) as? Date {
            status("Last Backup", icon: "externaldrive", ok: Date().timeIntervalSince(last) < 60 * 60 * 24 * 30,
                   value: last.formatted(date: .abbreviated, time: .omitted))
        } else {
            status("Last Backup", icon: "externaldrive", ok: false, value: "Never")
        }
        status("Auto-Lock", icon: "lock.badge.clock", ok: true,
               value: Duration.seconds(autoLock).formatted(.units(allowed: [.minutes, .seconds], width: .abbreviated)))
    }

    private func status(_ title: String, icon: String, ok: Bool, value: String) -> some View {
        HStack(spacing: 10 * zoom) {
            Image(systemName: icon).foregroundStyle(.secondary).zFrame(width: 28)
            Text(title).zFont(.body)
            Spacer()
            Text(value).zFont(.callout).foregroundStyle(.secondary)
            Image(systemName: ok ? "checkmark.circle.fill" : "exclamationmark.circle.fill")
                .foregroundStyle(ok ? .green : .orange)
        }
        .padding(.vertical, 5 * zoom)
    }
}

// MARK: - Activity

private struct ActivitySummary: View {
    @Environment(\.themeAccent) private var accent
    let c: VaultContents
    let thisWeek: Int
    let lastWeek: Int
    let week: Date
    @Environment(\.uiScale) private var zoom

    var body: some View {
        let days = c.dailyUses(days: 30)
        let byKind = Dictionary(grouping: c.usage.filter { $0.at >= week }, by: \.kind).mapValues(\.count)
        HStack(alignment: .top, spacing: 24 * zoom) {
            VStack(alignment: .leading, spacing: 6 * zoom) {
                Text("\(thisWeek)")
                    .zFont(size: 40, weight: .bold, design: .rounded).monospacedDigit()
                    .contentTransition(.numericText())
                Text(thisWeek == 1 ? "copy this week" : "copies this week").zFont(.callout).foregroundStyle(.secondary)
                trend
                VStack(alignment: .leading, spacing: 5 * zoom) {
                    ForEach(UsageKind.allCases, id: \.self) { kind in
                        if let n = byKind[kind], n > 0 {
                            HStack(spacing: 6 * zoom) {
                                Image(systemName: kind.symbol).foregroundStyle(kind.color).zFrame(width: 16)
                                Text(kind.title).zFont(.caption)
                                Spacer(minLength: 8)
                                Text("\(n)").zFont(.caption, weight: .semibold).monospacedDigit()
                            }
                        }
                    }
                }
                .padding(.top, 6 * zoom)
            }
            .zFrame(width: 190)

            VStack(alignment: .leading, spacing: 4 * zoom) {
                Text("Last 30 days").zFont(.caption).foregroundStyle(.secondary)
                Chart(days, id: \.day) { d in
                    BarMark(x: .value("Day", d.day, unit: .day), y: .value("Copies", d.count))
                        .foregroundStyle(Calendar.current.isDateInToday(d.day) ? accent : accent.opacity(0.45))
                        .cornerRadius(3)
                }
                .chartYAxis { AxisMarks(position: .trailing, values: .automatic(desiredCount: 3)) }
                .chartXAxis {
                    AxisMarks(values: .stride(by: .day, count: 7)) { _ in
                        AxisValueLabel(format: .dateTime.day().month(.abbreviated))
                    }
                }
                .zFrame(height: 150)
            }
            .frame(maxWidth: .infinity)
        }
    }

    @ViewBuilder private var trend: some View {
        if lastWeek > 0 || thisWeek > 0 {
            let diff = thisWeek - lastWeek
            let text = lastWeek == 0 ? "First week tracked"
                : diff == 0 ? "Same as last week"
                : "\(abs(diff)) \(diff > 0 ? "more" : "fewer") than last week"
            Label(text, systemImage: diff > 0 ? "arrow.up.right" : diff < 0 ? "arrow.down.right" : "equal")
                .zFont(.caption, weight: .medium)
                .foregroundStyle(.secondary)
        }
    }
}

extension UsageKind {
    var color: Color {
        switch self {
        case .secret: return .orange
        case .code: return .indigo
        case .backupCode: return .pink
        case .detail: return .teal
        }
    }
}

// MARK: - Building blocks

/// A rounded panel with a small header, used for every dashboard block.
struct DashCard<Trailing: View, Content: View>: View {
    let title: String
    let icon: String
    @ViewBuilder var trailing: () -> Trailing
    @ViewBuilder var content: () -> Content
    @Environment(\.uiScale) private var zoom

    init(title: String, icon: String, @ViewBuilder trailing: @escaping () -> Trailing = { EmptyView() },
         @ViewBuilder content: @escaping () -> Content) {
        self.title = title; self.icon = icon; self.trailing = trailing; self.content = content
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10 * zoom) {
            HStack {
                SectionHeader(title: title, icon: icon)
                Spacer()
                trailing()
            }
            VStack(alignment: .leading, spacing: 2 * zoom) { content() }
        }
        .padding(16 * zoom)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background(Color.panelFill, in: RoundedRectangle(cornerRadius: 14 * zoom, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 14 * zoom, style: .continuous).strokeBorder(Color.panelStroke, lineWidth: 1))
    }
}

/// Two cards side by side, stacked when the window is narrow.
private struct TwoColumns<Content: View>: View {
    @ViewBuilder var content: () -> Content
    @Environment(\.uiScale) private var zoom

    var body: some View {
        ViewThatFits(in: .horizontal) {
            HStack(alignment: .top, spacing: 14 * zoom) { content() }
                .fixedSize(horizontal: false, vertical: true)
                .frame(minWidth: 680 * zoom)
            VStack(spacing: 14 * zoom) { content() }
        }
    }
}

private struct EmptyNote: View {
    let text: String
    var body: some View {
        Text(text).zFont(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            .padding(.vertical, 4)
    }
}

/// An entry with a subtitle, and either a count with a bar or a trailing note.
struct UsageRow: View {
    @Environment(\.themeAccent) private var accent
    let target: VaultTarget
    let title: String
    let subtitle: String
    var count: Int?
    var fraction: Double = 0
    var trailing = ""
    var trailingColor: Color?
    let action: () -> Void
    @State private var hovering = false
    @Environment(\.uiScale) private var zoom

    var body: some View {
        Button(action: action) {
            HStack(spacing: 10 * zoom) {
                TargetIcon(target: target, title: title, size: 28)
                VStack(alignment: .leading, spacing: 1) {
                    Text(title).zFont(.body).lineLimit(1)
                    if !subtitle.isEmpty {
                        Text(subtitle).zFont(.caption).foregroundStyle(.secondary).lineLimit(1)
                    }
                }
                Spacer(minLength: 8)
                if let count {
                    Capsule().fill(accent.opacity(0.18))
                        .overlay(alignment: .leading) {
                            GeometryReader { g in Capsule().fill(accent).frame(width: max(4, g.size.width * fraction)) }
                        }
                        .zFrame(width: 56, height: 5)
                    Text("\(count)").zFont(.callout, weight: .semibold).monospacedDigit().frame(minWidth: 26 * zoom, alignment: .trailing)
                } else if !trailing.isEmpty {
                    Text(trailing).zFont(.caption, monospacedDigit: true)
                        .foregroundStyle(trailingColor.map { AnyShapeStyle($0) } ?? AnyShapeStyle(.tertiary))
                }
            }
            .padding(.vertical, 5 * zoom).padding(.horizontal, 6 * zoom)
            .background(hovering ? Color.primary.opacity(0.05) : .clear, in: RoundedRectangle(cornerRadius: 8 * zoom, style: .continuous))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hovering = $0 }
    }
}

/// Dashboard count tile: icon and count on top, title below.
struct StatTile: View {
    let title: String
    let count: Int
    let icon: String
    let color: Color
    let action: () -> Void
    @State private var hovering = false
    @Environment(\.uiScale) private var zoom

    var body: some View {
        Button(action: action) {
            VStack(alignment: .leading, spacing: 10 * zoom) {
                IconTile(symbol: icon, color: color, size: 28)
                VStack(alignment: .leading, spacing: 0) {
                    Text("\(count)")
                        .zFont(size: 24, weight: .bold, design: .rounded)
                        .monospacedDigit()
                        .contentTransition(.numericText())
                    Text(title).zFont(.callout, weight: .medium).foregroundStyle(.secondary).lineLimit(1).minimumScaleFactor(0.8)
                }
            }
            .padding(14 * zoom)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Color.panelFill, in: RoundedRectangle(cornerRadius: 14 * zoom, style: .continuous))
            .overlay {
                RoundedRectangle(cornerRadius: 14 * zoom, style: .continuous)
                    .strokeBorder(hovering ? color.opacity(0.55) : Color.panelStroke, lineWidth: hovering ? 1.5 : 1)
            }
            .contentShape(RoundedRectangle(cornerRadius: 14 * zoom, style: .continuous))
        }
        .buttonStyle(.plain)
        .focusEffectDisabled()
        .onHover { hovering = $0 }
        .animation(.easeOut(duration: 0.15), value: hovering)
        .help("Show \(title)")
    }
}

// MARK: - All usage

/// Every entry that's been copied, with each field's count.
struct AllUsageSheet: View {
    @Environment(\.themeAccent) private var accent
    @EnvironmentObject private var store: VaultStore
    @EnvironmentObject private var nav: NavigationModel
    @Environment(\.dismiss) private var dismiss
    @Environment(\.uiScale) private var zoom
    enum Period: Hashable { case week, month, year, all }
    @State private var period: Period = .all
    @State private var search = ""

    var body: some View {
        let c = store.contents
        let since: Date? = switch period {
        case .week: Calendar.current.date(byAdding: .day, value: -7, to: Date())
        case .month: Calendar.current.date(byAdding: .day, value: -30, to: Date())
        case .year: Calendar.current.date(byAdding: .year, value: -1, to: Date())
        case .all: nil
        }
        let q = search.trimmingCharacters(in: .whitespaces).lowercased()
        let rows = c.entryUsage(since: since).filter {
            q.isEmpty || c.title(of: $0.target).lowercased().contains(q) || $0.fields.contains { $0.name.lowercased().contains(q) }
        }
        let total = rows.reduce(0) { $0 + $1.count }
        VStack(alignment: .leading, spacing: 12 * zoom) {
            HStack(spacing: 10 * zoom) {
                IconTile(symbol: "chart.bar.fill", color: accent, size: 30)
                VStack(alignment: .leading, spacing: 2) {
                    Text("Usage").zFont(.title2, weight: .bold)
                    Text("How often each password, code and detail was copied. Only counts and times are kept, never what was copied.")
                        .zFont(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                }
            }
            HStack {
                ZSegmented(selection: $period, options: [(Period.week, "7 Days", nil), (.month, "30 Days", nil),
                                                         (.year, "Year", nil), (.all, "All Time", nil)])
                Spacer()
                TextField("Search", text: $search).textFieldStyle(.roundedBorder).zFrame(width: 200)
            }
            Text("\(total) cop\(total == 1 ? "y" : "ies") across \(rows.count) entr\(rows.count == 1 ? "y" : "ies")")
                .zFont(.caption).foregroundStyle(.secondary)
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 6 * zoom) {
                    ForEach(rows) { e in
                        VStack(alignment: .leading, spacing: 4 * zoom) {
                            UsageRow(target: e.target, title: c.title(of: e.target),
                                     subtitle: "Last copied \(e.last.formatted(.relative(presentation: .named)))",
                                     count: e.count, fraction: Double(e.count) / Double(max(rows.first?.count ?? 1, 1))) {
                                nav.open(e.target, in: c); dismiss()
                            }
                            FlowLayout(spacing: 6 * zoom) {
                                ForEach(e.fields, id: \.name) { f in
                                    Text("\(f.name)  \(f.count)")
                                        .zFont(.caption, monospacedDigit: true)
                                        .padding(.horizontal, 8 * zoom).padding(.vertical, 3 * zoom)
                                        .background(Color.primary.opacity(0.06), in: Capsule())
                                }
                            }
                            .padding(.leading, 44 * zoom)
                        }
                        .padding(.vertical, 4 * zoom)
                        Divider()
                    }
                    if rows.isEmpty {
                        Text("Nothing copied in this period.").zFont(.callout).foregroundStyle(.secondary).padding(30 * zoom)
                    }
                }
                .padding(8 * zoom)
            }
            .background(Color.primary.opacity(0.03), in: RoundedRectangle(cornerRadius: 10 * zoom, style: .continuous))
            HStack {
                Text("Turn tracking off or clear it in Settings → Privacy.").zFont(.caption).foregroundStyle(.secondary)
                Spacer()
                Button("Done") { dismiss() }.buttonStyle(.zProminent).keyboardShortcut(.defaultAction)
            }
        }
        .padding(24 * zoom)
        .zSheetFrame(minWidth: 640, idealWidth: 720, minHeight: 520, idealHeight: 680)
    }
}
