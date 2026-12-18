// Luma — Music client for Subsonic/OpenSubsonic servers
// Copyright (C) 2026 Mathieu Dubart
// Licensed under the Mozilla Public License 2.0.
// See LICENSE file in the project root for full license information.

import SwiftUI

// MARK: - Section chrome

/// Apple Music-style section header: small, secondary, never uppercase.
/// Use instead of a bare `Text` in a `Section { } header: { }` so the whole
/// settings surface keeps one quiet hierarchy.
struct SettingsSectionHeader: View {
    private let content: Text

    init(_ title: LocalizedStringKey) {
        self.content = Text(title)
    }

    /// For headers that already resolved their localized string.
    init(verbatim title: String) {
        self.content = Text(verbatim: title)
    }

    var body: some View {
        content.settingsSecondaryCaption(.lumaSettingsHeader)
    }
}

/// Compact footer used only where a setting genuinely needs explaining.
struct SettingsSectionFooter: View {
    let text: LocalizedStringKey

    init(_ text: LocalizedStringKey) {
        self.text = text
    }

    var body: some View {
        Text(text)
            .settingsSecondaryCaption(.lumaFootnote)
            .growsVertically()
    }
}

// MARK: - Rows

/// Row label for toggles and navigation links: title plus an optional
/// secondary subtitle, mirroring Apple Music's quality rows.
struct SettingsRowTitle: View {
    let title: LocalizedStringKey
    var subtitle: LocalizedStringKey?
    var icon: SettingsRowIcon?

    init(_ titleKey: LocalizedStringKey, subtitle subtitleKey: LocalizedStringKey? = nil, icon rowIcon: SettingsRowIcon? = nil) {
        title = titleKey
        subtitle = subtitleKey
        icon = rowIcon
    }

    var body: some View {
        if let icon {
            HStack(spacing: LumaSpacing.s) {
                SettingsIcon(systemImage: icon.systemImage, color: icon.color)
                titleStack
            }
        } else {
            titleStack
        }
    }

    /// The title with its optional wrapping subtitle underneath.
    private var titleStack: some View {
        VStack(alignment: .leading, spacing: LumaSpacing.xs) {
            Text(title).font(.lumaBody)
            subtitle.map { Text($0).settingsSubtitleStyle() }
        }
    }
}

/// Trailing value + chevron row that pushes a detail screen.
struct SettingsNavigationRow<Destination: View>: View {
    let title: LocalizedStringKey
    var subtitle: LocalizedStringKey?
    var value: String?
    var icon: SettingsRowIcon?
    @ViewBuilder let destination: () -> Destination

    init(
        _ titleKey: LocalizedStringKey,
        subtitle subtitleKey: LocalizedStringKey? = nil,
        value trailingValue: String? = nil,
        icon rowIcon: SettingsRowIcon? = nil,
        @ViewBuilder destination makeDestination: @escaping () -> Destination
    ) {
        title = titleKey
        subtitle = subtitleKey
        value = trailingValue
        icon = rowIcon
        destination = makeDestination
    }

    var body: some View {
        NavigationLink {
            destination()
        } label: {
            SettingsValueRow(title, subtitle: subtitle, value: value, icon: icon)
        }
    }
}

/// Static title + secondary trailing value (no chevron) — status read-outs.
struct SettingsValueRow: View {
    let title: LocalizedStringKey
    var subtitle: LocalizedStringKey?
    var value: String?
    var icon: SettingsRowIcon?

    init(_ titleKey: LocalizedStringKey, subtitle subtitleKey: LocalizedStringKey? = nil, value trailingValue: String? = nil,
         icon rowIcon: SettingsRowIcon? = nil) {
        title = titleKey
        subtitle = subtitleKey
        value = trailingValue
        icon = rowIcon
    }

    var body: some View {
        LabeledContent(content: { value.map { Text($0) } }, label: {
            SettingsRowTitle(title, subtitle: subtitle, icon: icon)
                .foregroundStyle(.primary)
        })
    }
}

/// Button row. Only destructive actions use red, matching Apple Music.
struct SettingsActionRow: View {
    let title: LocalizedStringKey
    var subtitle: LocalizedStringKey?
    var isDestructive = false
    var isBusy = false
    var icon: SettingsRowIcon?
    let action: () -> Void

    init(
        _ titleKey: LocalizedStringKey,
        subtitle subtitleKey: LocalizedStringKey? = nil,
        isDestructive destructive: Bool = false,
        isBusy busy: Bool = false,
        icon rowIcon: SettingsRowIcon? = nil,
        action perform: @escaping () -> Void
    ) {
        title = titleKey
        subtitle = subtitleKey
        isDestructive = destructive
        isBusy = busy
        icon = rowIcon
        action = perform
    }

    var body: some View {
        let gap = LumaSpacing.s
        Button(role: isDestructive ? .destructive : nil, action: action) {
            HStack(spacing: gap) {
                SettingsRowTitle(title, subtitle: subtitle, icon: icon)
                    .foregroundStyle(isDestructive ? Color.red : LumaColors.controlAccent)
                Spacer(minLength: gap)
                if isBusy {
                    ProgressView()
                        .controlSize(.small)
                }
            }
        }
        .disabled(isBusy)
    }
}

// MARK: - Single-choice list

/// Any model that can be presented in a `SettingsChoiceList`.
protocol SettingsChoiceItem: Hashable {
    var choiceTitle: String { get }
    var choiceSubtitle: String? { get }
}

extension SettingsChoiceItem {
    var choiceSubtitle: String? { nil }
}

/// Whole-row choices with a stable trailing checkmark and VoiceOver selection state.
struct SettingsChoiceList<Item: SettingsChoiceItem>: View {
    let navigationTitle: LocalizedStringKey
    var footer: LocalizedStringKey?
    /// A second footer paragraph, for a condition that applies only sometimes.
    var note: LocalizedStringKey?
    let items: [Item]
    @Binding var selection: Item
    var subtitle: ((Item) -> String?)?
    var isDisabled: ((Item) -> Bool)?

    init(
        navigationTitle: LocalizedStringKey,
        footer: LocalizedStringKey? = nil,
        note: LocalizedStringKey? = nil,
        items: [Item],
        selection: Binding<Item>,
        subtitle: ((Item) -> String?)? = nil,
        isDisabled: ((Item) -> Bool)? = nil
    ) {
        self.navigationTitle = navigationTitle
        self.footer = footer
        self.note = note
        self.items = items
        self._selection = selection
        self.subtitle = subtitle
        self.isDisabled = isDisabled
    }

    var body: some View {
        Form {
            Section {
                SettingsChoiceRows(items: items, selection: $selection, subtitle: subtitle, isDisabled: isDisabled)
            } footer: {
                VStack(alignment: .leading, spacing: LumaSpacing.s) {
                    if let note {
                        SettingsSectionFooter(note)
                    }
                    if let footer {
                        SettingsSectionFooter(footer)
                    }
                }
            }
        }
        .modifier(SettingsSubpageStyle())
        .navigationTitle(navigationTitle)
        .listStyle(.insetGrouped)
        .navigationBarTitleDisplayMode(.inline)
    }
}

/// Single-choice rows as a native inline `Picker`: the system draws the
/// checkmark (in the accent colour, as in Settings), the selection traits and
/// the VoiceOver "selected" state. Rows can carry a secondary line.
struct SettingsChoiceRows<Item: SettingsChoiceItem>: View {
    let items: [Item]
    @Binding var selection: Item
    var subtitle: ((Item) -> String?)?
    var isDisabled: ((Item) -> Bool)?

    var body: some View {
        Picker(selection: filteredSelection) {
            ForEach(items, id: \.self) { item in
                choiceRow(item)
            }
        } label: {
            EmptyView()
        }
        .pickerStyle(InlinePickerStyle())
        .labelsHidden()
    }

    /// The setter also refuses a disabled row, whatever the picker style allows.
    private var filteredSelection: Binding<Item> {
        Binding(
            get: { selection },
            set: { candidate in
                guard isDisabled?(candidate) != true else { return }
                selection = candidate
            }
        )
    }

    private func choiceRow(_ item: Item) -> some View {
        let unavailable = isDisabled?(item) ?? false
        return VStack(alignment: .leading, spacing: LumaSpacing.xs) {
            Text(item.choiceTitle)
            if let secondLine = subtitle?(item) ?? item.choiceSubtitle {
                Text(secondLine).settingsSubtitleStyle()
            }
        }
        .opacity(unavailable ? 0.4 : 1)
        .selectionDisabled(unavailable)
        .tag(item)
    }
}

// MARK: - Shared icon component

/// A white symbol on a coloured square, as in the Settings app.
struct SettingsIcon: View {
    let systemImage: String
    let color: Color

    var body: some View {
        let tile = RoundedRectangle(cornerRadius: 7, style: .continuous)
        Image(systemName: systemImage)
            .symbolRenderingMode(.monochrome)
            .font(Font.system(size: 16, weight: .medium))
            .foregroundStyle(.white)
            .frame(width: 29, height: 29)
            .background(color.gradient, in: tile)
            .accessibilityHidden(true)
    }
}

/// The symbol and tile colour of a settings row.
struct SettingsRowIcon: Equatable {
    let systemImage: String
    let color: Color

    init(_ systemImage: String, _ color: Color) {
        self.systemImage = systemImage
        self.color = color
    }
}

// MARK: - Shared subpage chrome

struct SettingsSubpageStyle: ViewModifier {
    /// The settings root and the account home use a large title; pushed
    /// subpages use the compact inline title.
    var usesLargeTitle = false

    func body(content: Content) -> some View {
        content
            .font(.lumaBody)
            // No container tint and no custom ToggleStyle: switches stay the
            // system green, checkmarks/links/action rows use the app accent,
            // and toolbar glyphs stay monochrome — as in the Settings app.
            .headerProminence(.standard)
            .environment(\.defaultMinListRowHeight, LumaSettingsLayout.minimumRowHeight)
            .listStyle(.insetGrouped)
            .listRowInsets(LumaSettingsLayout.rowInsets)
            .listSectionSpacing(LumaSpacing.xxl)
            .scrollContentBackground(.hidden)
            .background(Color(uiColor: .systemGroupedBackground))
            .navigationBarTitleDisplayMode(usesLargeTitle ? .large : .inline)
    }
}

struct SettingsRowLabel: View {
    let title: LocalizedStringKey
    let systemImage: String
    let color: Color

    var body: some View {
        Label {
            Text(title)
        } icon: {
            SettingsIcon(systemImage: systemImage, color: color)
        }
    }
}

struct SettingsTextFieldRow<Field: View>: View {
    let title: LocalizedStringKey
    let systemImage: String
    let color: Color
    @ViewBuilder let field: () -> Field

    var body: some View {
        LabeledContent(content: {
            field()
                .multilineTextAlignment(.trailing)
        }, label: {
            SettingsRowLabel(title: title, systemImage: systemImage, color: color)
        })
    }
}

// MARK: - Shared text styling

private extension View {
    /// Secondary caption look of section headers and footers, with the list's
    /// automatic uppercasing switched off.
    func settingsSecondaryCaption(_ captionFont: Font) -> some View {
        font(captionFont)
            .foregroundStyle(.secondary)
            .textCase(nil)
    }

    /// Secondary second line of a row, allowed to wrap onto several lines.
    func settingsSubtitleStyle() -> some View {
        font(.lumaCellSubtitle)
            .foregroundStyle(.secondary)
            .growsVertically()
    }

    /// Keeps the natural height so long text wraps instead of truncating.
    func growsVertically() -> some View {
        fixedSize(horizontal: false, vertical: true)
    }
}
