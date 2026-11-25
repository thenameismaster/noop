import SwiftUI

// MARK: - Quiet components
//
// The pieces every Quiet screen is assembled from. Each screen reads top to bottom as: a header line,
// the accent label, ONE number, ONE sentence, ONE drawing (see QuietCharts.swift), then a strip or a
// few rows, and at most one filled button.

/// The frame every Quiet screen sits in: the ground, the page margin, and a scroll view whose
/// content is at least one screen tall, so a `Spacer` can pin the last block to the bottom.
struct QuietScreen<Content: View>: View {
    /// Bumped by the shell when the active tab is tapped again; scrolls the screen to its top.
    var scrollToTopSignal: Int = 0
    /// Pull to refresh. `nil` leaves the screen without the gesture.
    var onRefresh: (@MainActor () async -> Void)? = nil
    @ViewBuilder var content: () -> Content

    /// The height of host chrome laid over the bottom of the page (the tab bar). The page lays out
    /// under it, so the content keeps this much clear at its foot.
    @Environment(\.quietBottomInset) private var bottomInset

    private static var topID: String { "quiet.top" }

    var body: some View {
        ScrollViewReader { proxy in
            GeometryReader { geo in
                ScrollView {
                    VStack(alignment: .leading, spacing: 0) {
                        Color.clear.frame(height: 0).id(Self.topID)
                        content()
                    }
                    .padding(.horizontal, Quiet.margin)
                    .padding(.bottom, bottomInset)
                    .frame(maxWidth: .infinity, minHeight: geo.size.height, alignment: .topLeading)
                }
                .modifier(QuietRefresh(action: onRefresh))
            }
            .onChange(of: scrollToTopSignal) { _, _ in
                withAnimation(.easeInOut(duration: 0.24)) { proxy.scrollTo(Self.topID, anchor: .top) }
            }
        }
        .background(Quiet.ground.ignoresSafeArea())
    }
}

/// Attaches pull to refresh only when a screen supplies an action.
private struct QuietRefresh: ViewModifier {
    let action: (@MainActor () async -> Void)?

    func body(content: Content) -> some View {
        if let action {
            content.refreshable { await action() }
        } else {
            content
        }
    }
}

/// A hairline. `soft` is the lighter rule used between rows inside one section.
struct QuietRule: View {
    var soft = false
    var body: some View {
        Rectangle()
            .fill(soft ? Quiet.hairlineSoft : Quiet.hairline)
            .frame(height: Quiet.hairlineWidth)
            .frame(maxWidth: .infinity)
    }
}

/// The line at the top of a screen: context on the left, one quiet control or fact on the right.
struct QuietHeaderBar<Leading: View, Trailing: View>: View {
    @ViewBuilder var leading: () -> Leading
    @ViewBuilder var trailing: () -> Trailing

    var body: some View {
        HStack(alignment: .center, spacing: 12) {
            leading()
            Spacer(minLength: 0)
            trailing()
        }
        .font(QuietType.secondary)
        .foregroundStyle(Quiet.textSecondary)
        .frame(minHeight: Quiet.minTap)
        .padding(.top, 6)
    }
}

/// A plain-text control at header scale: 13pt, secondary, with a full 44pt target.
struct QuietTextButton: View {
    let title: String
    var tint: Color = Quiet.textSecondary
    var action: () -> Void

    var body: some View {
        Button(action: action) {
            Text(title)
                .font(QuietType.secondary)
                .foregroundStyle(tint)
                .frame(minHeight: Quiet.minTap)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }
}

/// The accent label and the one number. `parts` lets a duration read as "7 h 42 m".
struct QuietHero: View {
    struct Part {
        let value: String
        var unit: String? = nil
    }

    let label: String
    let accent: Color
    let parts: [Part]
    var size: CGFloat = 128

    init(label: String, accent: Color, value: String, unit: String? = nil, size: CGFloat = 128) {
        self.label = label
        self.accent = accent
        self.parts = [Part(value: value, unit: unit)]
        self.size = size
    }

    init(label: String, accent: Color, parts: [Part], size: CGFloat = 128) {
        self.label = label
        self.accent = accent
        self.parts = parts
        self.size = size
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text(label)
                .font(QuietType.label)
                .tracking(QuietType.labelTracking)
                .textCase(.uppercase)
                .foregroundStyle(accent)
            HStack(alignment: .lastTextBaseline, spacing: 6) {
                ForEach(Array(parts.enumerated()), id: \.offset) { _, part in
                    Text(part.value)
                        .font(QuietType.hero(size))
                        .tracking(QuietType.heroTracking(size))
                        .foregroundStyle(Quiet.textPrimary)
                        .lineLimit(1)
                        .minimumScaleFactor(0.5)
                    if let unit = part.unit {
                        Text(unit)
                            .font(QuietType.unit)
                            .foregroundStyle(Quiet.textSecondary)
                            .padding(.trailing, 4)
                    }
                }
            }
            // A thin numeral this large carries a lot of built-in leading; pull the block in so the
            // label sits just above the digits and the sentence just below.
            .padding(.vertical, -size * 0.07)
            .accessibilityElement(children: .combine)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

/// The one sentence, in the serif voice.
struct QuietSentence: View {
    let text: String
    var font: Font = QuietType.sentence
    var tint: Color = Quiet.textPrimary

    var body: some View {
        Text(text)
            .font(font)
            .foregroundStyle(tint)
            .lineSpacing(2)
            .fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: .infinity, alignment: .leading)
    }
}

/// The two captions under a chart: what the line is, and what the band is.
struct QuietChartCaption: View {
    let left: String
    var right: String? = nil
    /// Extra leading inset, for a chart with a label gutter.
    var leadingInset: CGFloat = 0

    var body: some View {
        HStack(alignment: .firstTextBaseline) {
            Text(left)
            Spacer(minLength: 8)
            if let right { Text(right) }
        }
        .font(QuietType.caption)
        .foregroundStyle(Quiet.textSecondary)
        .lineLimit(1)
        .minimumScaleFactor(0.8)
        .padding(.leading, leadingInset)
    }
}

/// A small secondary heading above a group of rows.
struct QuietSectionLabel: View {
    let text: String
    var body: some View {
        Text(text)
            .font(QuietType.caption)
            .foregroundStyle(Quiet.textSecondary)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.bottom, 8)
    }
}

/// One cell of a `QuietStrip`. With an `action` the cell is a door to another screen.
struct QuietStripItem {
    var value: String
    var label: String
    var action: (() -> Void)? = nil
}

/// Three (or two) facts side by side, ruled above and below.
struct QuietStrip: View {
    let items: [QuietStripItem]

    var body: some View {
        HStack(alignment: .top, spacing: 12) {
            ForEach(Array(items.enumerated()), id: \.offset) { _, item in
                cell(item)
            }
        }
        .padding(.vertical, 18)
        .overlay(alignment: .top) { QuietRule() }
        .overlay(alignment: .bottom) { QuietRule() }
    }

    @ViewBuilder
    private func cell(_ item: QuietStripItem) -> some View {
        let content = VStack(alignment: .leading, spacing: 4) {
            Text(item.value)
                .font(QuietType.stripValue)
                .tracking(-0.4)
                .foregroundStyle(Quiet.textPrimary)
                .lineLimit(1)
                .minimumScaleFactor(0.7)
            Text(item.action == nil ? item.label : item.label + " \u{203A}")
                .font(QuietType.caption)
                .foregroundStyle(Quiet.textSecondary)
                .lineLimit(1)
                .minimumScaleFactor(0.8)
        }
        .frame(maxWidth: .infinity, minHeight: Quiet.minTap, alignment: .leading)
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)

        if let action = item.action {
            Button(action: action) { content }.buttonStyle(.plain)
        } else {
            content
        }
    }
}

/// A row: a title (and optional second line) on the left, anything on the right.
struct QuietRow<Trailing: View>: View {
    let title: String
    var subtitle: String? = nil
    var showsRule = true
    @ViewBuilder var trailing: () -> Trailing

    var body: some View {
        HStack(alignment: .center, spacing: 12) {
            VStack(alignment: .leading, spacing: 3) {
                Text(title)
                    .font(QuietType.body)
                    .foregroundStyle(Quiet.textPrimary)
                    .lineLimit(1)
                if let subtitle {
                    Text(subtitle)
                        .font(QuietType.caption)
                        .foregroundStyle(Quiet.textSecondary)
                        .lineLimit(1)
                }
            }
            Spacer(minLength: 8)
            trailing()
        }
        .frame(minHeight: subtitle == nil ? Quiet.rowHeight : Quiet.rowHeightTall)
        .overlay(alignment: .top) { if showsRule { QuietRule(soft: true) } }
        .contentShape(Rectangle())
    }
}

/// The value at the right of a plain row.
struct QuietRowValue: View {
    let text: String
    var secondary = false

    var body: some View {
        Text(text)
            .font(secondary ? QuietType.secondary : QuietType.body)
            .foregroundStyle(secondary ? Quiet.textSecondary : Quiet.textPrimary)
            .monospacedDigit()
            .lineLimit(1)
    }
}

/// The chart grammar at row scale: a track, the wearer's normal as a band in its middle third, and
/// a dot for the current reading. A dot left or right of the band is below or above normal.
struct QuietBandDot: View {
    let value: Double
    let normal: ClosedRange<Double>
    var tint: Color = Quiet.textPrimary

    /// 0…1 across the track. The band occupies the middle third, so a reading one band-width
    /// outside normal sits at either end.
    private var fraction: Double {
        let span = max(normal.upperBound - normal.lowerBound, 1e-9)
        let low = normal.lowerBound - span
        return min(1, max(0, (value - low) / (3 * span)))
    }

    var body: some View {
        GeometryReader { geo in
            let width = geo.size.width
            ZStack(alignment: .leading) {
                Capsule().fill(Quiet.track).frame(height: 2)
                Capsule().fill(Quiet.bandStrong).frame(width: width / 3, height: 6).offset(x: width / 3)
                Circle().fill(tint).frame(width: 8, height: 8)
                    .offset(x: min(width - 8, max(0, width * fraction - 4)))
            }
            .frame(height: geo.size.height)
        }
        .frame(width: 96, height: 12)
        .accessibilityHidden(true)
    }
}

/// The one filled button a screen may carry.
struct QuietPrimaryButton: View {
    let title: String
    var enabled = true
    var action: () -> Void

    var body: some View {
        Button(action: action) {
            Text(title)
                .font(QuietType.button)
                .foregroundStyle(Quiet.ground)
                .frame(maxWidth: .infinity)
                .frame(height: Quiet.buttonHeight)
                .background(Quiet.buttonFill.opacity(enabled ? 1 : 0.35), in: Capsule())
                .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .disabled(!enabled)
    }
}

/// The outlined partner of the primary button, for a second choice of equal weight.
struct QuietSecondaryButton: View {
    let title: String
    var action: () -> Void

    var body: some View {
        Button(action: action) {
            Text(title)
                .font(QuietType.button)
                .foregroundStyle(Quiet.textPrimary)
                .frame(maxWidth: .infinity)
                .frame(height: Quiet.buttonHeight)
                .overlay(Capsule().stroke(Quiet.buttonOutline, lineWidth: 1))
                .contentShape(Capsule())
        }
        .buttonStyle(.plain)
    }
}

/// One tab: its tag, its word, and the accent its dot takes when active.
struct QuietTabItem: Identifiable {
    let id: Int
    let title: String
    let accent: Color
}

/// The tab bar: words, with a dot under the active one. No icons.
struct QuietTabBar: View {
    @Binding var selection: Int
    let items: [QuietTabItem]
    /// Called when the active tab is tapped again (pop to root, then scroll to top).
    var onReselect: (Int) -> Void = { _ in }

    var body: some View {
        HStack(spacing: 0) {
            ForEach(items) { item in
                let active = selection == item.id
                Button {
                    if active { onReselect(item.id) } else { selection = item.id }
                } label: {
                    VStack(spacing: 7) {
                        Text(item.title)
                            .font(QuietType.tab)
                            .foregroundStyle(active ? Quiet.textPrimary : Quiet.textSecondary)
                        Circle()
                            .fill(active ? item.accent : Color.clear)
                            .frame(width: 4, height: 4)
                    }
                    .frame(maxWidth: .infinity)
                    .frame(height: Quiet.tabBarHeight)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(item.title)
                .accessibilityAddTraits(active ? [.isSelected] : [])
            }
        }
        .background(Quiet.ground.ignoresSafeArea(edges: .bottom))
        .overlay(alignment: .top) { QuietRule() }
    }
}

/// A small chevron that steps to the previous or next day, night or page.
struct QuietChevronButton: View {
    let symbol: String
    let label: String
    var action: () -> Void

    var body: some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(QuietType.chevron)
                .foregroundStyle(Quiet.textSecondary)
                .frame(width: 28, height: Quiet.minTap)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(label)
    }
}

/// One labelled entry: a caption, the typed value with an optional unit, and a rule beneath.
struct QuietField: View {
    let label: String
    @Binding var text: String
    var unit: String? = nil
    var keyboard: UIKeyboardType = .default
    var placeholder = ""
    var secure = false
    var onSubmit: (() -> Void)? = nil

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(label)
                .font(QuietType.caption)
                .foregroundStyle(Quiet.textSecondary)
            HStack(alignment: .lastTextBaseline, spacing: 6) {
                Group {
                    if secure {
                        SecureField(placeholder, text: $text)
                    } else {
                        TextField(placeholder, text: $text)
                    }
                }
                .font(QuietType.field)
                .foregroundStyle(Quiet.textPrimary)
                .keyboardType(keyboard)
                .autocorrectionDisabled(secure)
                .textInputAutocapitalization(secure ? .never : .sentences)
                .submitLabel(.done)
                .onSubmit { onSubmit?() }
                if let unit {
                    Text(unit)
                        .font(QuietType.caption)
                        .foregroundStyle(Quiet.textSecondary)
                }
            }
            .frame(minHeight: 32)
            QuietRule()
        }
        .padding(.top, 18)
    }
}

/// A short row of exclusive choices, marked the way the tab bar marks its active tab: with a dot.
struct QuietChoiceRow: View {
    let options: [String]
    @Binding var selection: Int
    var accent: Color = Quiet.mint

    var body: some View {
        HStack(spacing: 0) {
            ForEach(Array(options.enumerated()), id: \.offset) { index, option in
                let active = selection == index
                Button { selection = index } label: {
                    VStack(spacing: 6) {
                        Text(option)
                            .font(QuietType.secondary)
                            .foregroundStyle(active ? Quiet.textPrimary : Quiet.textSecondary)
                        Circle().fill(active ? accent : Color.clear).frame(width: 4, height: 4)
                    }
                    .frame(maxWidth: .infinity, minHeight: Quiet.minTap)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityAddTraits(active ? [.isSelected] : [])
            }
        }
    }
}
