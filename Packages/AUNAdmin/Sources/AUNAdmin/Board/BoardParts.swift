import AUNAdminWidgets
import AUNCoreBridge
import AUNDesign
import AUNWidgetParts
import SwiftUI

/// A page's scrolling column of cards; on a wide screen the cards fill two or three columns.
struct BoardPage<Content: View>: View {
    var columns = true
    @ViewBuilder let content: Content

    var body: some View {
        ScrollView {
            Group {
                if columns {
                    CardColumns(spacing: FanousScale.spacingLg) { content }
                } else {
                    VStack(alignment: .leading, spacing: FanousScale.spacingLg) { content }.frame(maxWidth: 760)
                }
            }
            .padding(FanousScale.spacingLg)
            .frame(maxWidth: 1320)
            .frame(maxWidth: .infinity)
        }
        .fanousPage()
    }
}

/// Cards of their own height in as many columns as fit: each goes under the shortest one.
struct CardColumns: Layout {
    var spacing: CGFloat
    var narrowest: CGFloat = 340

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let width = proposal.replacingUnspecifiedDimensions(by: CGSize(width: narrowest, height: 0)).width
        let frames = frames(width, subviews)
        return CGSize(width: width, height: frames.map(\.maxY).max() ?? 0)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        for (view, frame) in zip(subviews, frames(bounds.width, subviews)) {
            // Without a height, as it was measured: told its own height, a card cuts a title of two lines to one.
            view.place(
                at: CGPoint(x: bounds.minX + frame.minX, y: bounds.minY + frame.minY),
                proposal: ProposedViewSize(width: frame.width, height: nil))
        }
    }

    private func frames(_ width: CGFloat, _ subviews: Subviews) -> [CGRect] {
        let count = min(3, max(1, Int((width + spacing) / (narrowest + spacing))))
        let column = (width - spacing * CGFloat(count - 1)) / CGFloat(count)
        var bottoms = [CGFloat](repeating: 0, count: count)
        return subviews.map { view in
            let index = bottoms.indices.min { bottoms[$0] < bottoms[$1] - 1 } ?? 0
            let height = view.sizeThatFits(ProposedViewSize(width: column, height: nil)).height
            let frame = CGRect(x: CGFloat(index) * (column + spacing), y: bottoms[index], width: column, height: height)
            bottoms[index] += height + spacing
            return frame
        }
    }
}

/// A titled card. With `action` the whole card is a button to the page its figures come from.
struct BoardCard<Content: View>: View {
    @Environment(\.l10n) private var l10n
    let title: String
    var icon: String?
    var note: String?
    var identifier: String?
    var action: (() -> Void)?
    @ViewBuilder let content: Content

    var body: some View {
        if let action {
            Button(action: action) { card }.buttonStyle(CardPress())
                .accessibilityIdentifier(identifier ?? "")
        } else {
            card
        }
    }

    private var card: some View {
        VStack(alignment: .leading, spacing: FanousScale.spacingMd) {
            HStack(spacing: FanousScale.spacingSm) {
                if let icon { Image(systemName: icon).foregroundStyle(Fanous.accent).accessibilityHidden(true) }
                Text(title).fanousFont(.label).fontWeight(.semibold).foregroundStyle(Fanous.textPrimary)
                    .accessibilityAddTraits(.isHeader)
                Spacer(minLength: 0)
                if let note { Text(note).fanousFont(.caption).foregroundStyle(Fanous.textSecondary) }
                if action != nil { Chevron() }
            }
            content
        }
        .padding(FanousScale.spacingLg)
        .frame(maxWidth: .infinity, alignment: .leading)
        .fanousMaterial(.card) { .rounded($0.xl) }
        .contentShape(Rectangle())
    }
}

private struct CardPress: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label.opacity(configuration.isPressed ? 0.75 : 1)
    }
}

/// The way on, pointing to the reading direction's end.
struct Chevron: View {
    var body: some View {
        Image(systemName: "chevron.forward").font(.system(size: 12, weight: .semibold)).foregroundStyle(Fanous.textMuted)
            .accessibilityHidden(true)
    }
}

/// A row that opens something: icon, words, a figure at the end.
struct BoardRow<Trailing: View>: View {
    var icon: String?
    let title: String
    var detail: String?
    var isAlert = false
    var action: (() -> Void)?
    @ViewBuilder let trailing: Trailing

    var body: some View {
        if let action {
            Button(action: action) { line }.buttonStyle(CardPress())
        } else {
            line
        }
    }

    private var line: some View {
        HStack(spacing: FanousScale.spacingMd) {
            if let icon {
                Image(systemName: icon).frame(width: 26)
                    .foregroundStyle(isAlert ? AnyShapeStyle(Fanous.errorText) : AnyShapeStyle(Fanous.accent))
                    .accessibilityHidden(true)
            }
            VStack(alignment: .leading, spacing: 2) {
                Text(title).fanousFont(.body).foregroundStyle(Fanous.textPrimary).lineLimit(2)
                if let detail {
                    Text(detail).fanousFont(.caption)
                        .foregroundStyle(isAlert ? AnyShapeStyle(Fanous.errorText) : AnyShapeStyle(Fanous.textSecondary))
                        .lineLimit(3)
                }
            }
            .multilineTextAlignment(.leading)
            Spacer(minLength: FanousScale.spacingSm)
            trailing
            if action != nil { Chevron() }
        }
        .frame(minHeight: 44)
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
    }
}

extension BoardRow where Trailing == EmptyView {
    init(icon: String? = nil, title: String, detail: String? = nil, isAlert: Bool = false, action: (() -> Void)? = nil) {
        self.init(icon: icon, title: title, detail: detail, isAlert: isAlert, action: action) { EmptyView() }
    }
}

/// A quiet name at one side and its value at the other.
struct FactLine: View {
    let name: String
    let value: String
    var isAlert = false

    var body: some View {
        HStack(alignment: .firstTextBaseline) {
            Text(name).foregroundStyle(Fanous.textSecondary)
            Spacer(minLength: FanousScale.spacingMd)
            Text(value).monospacedDigit().multilineTextAlignment(.trailing)
                .foregroundStyle(isAlert ? AnyShapeStyle(Fanous.errorText) : AnyShapeStyle(Fanous.textPrimary))
        }
        .fanousFont(.label)
        .accessibilityElement(children: .combine)
    }
}

struct BoardDivider: View {
    var body: some View { Rectangle().fill(Fanous.divider).frame(height: 1).accessibilityHidden(true) }
}

/// Rows with a line between each two.
struct DividedRows<Item: Identifiable, Row: View>: View {
    let items: [Item]
    @ViewBuilder let row: (Item) -> Row

    var body: some View {
        VStack(spacing: FanousScale.spacingSm) {
            ForEach(items) { item in
                if item.id != items.first?.id { BoardDivider() }
                row(item)
            }
        }
    }
}

/// "▲ 14%", with the arrow for whoever does not see the colour.
struct ChangeMark: View {
    @Environment(\.l10n) private var l10n
    let change: Double?
    /// More of it is bad: errors, costs.
    var moreIsWorse = false

    var body: some View {
        if let change {
            let shown = (abs(change) * 100).rounded() > 0
            HStack(spacing: 3) {
                if shown {
                    Image(systemName: change > 0 ? "arrowtriangle.up.fill" : "arrowtriangle.down.fill").font(.system(size: 9))
                }
                Text(DisplayFormat.percent(abs(change), l10n.language)).fanousFont(.label).monospacedDigit()
            }
            .foregroundStyle(style(shown, change > 0))
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(
                l10n(change > 0 ? "admin.change.up" : "admin.change.down", DisplayFormat.percent(abs(change), l10n.language)))
        }
    }

    private func style(_ shown: Bool, _ rises: Bool) -> AnyShapeStyle {
        guard shown else { return AnyShapeStyle(Fanous.textSecondary) }
        return rises != moreIsWorse ? AnyShapeStyle(Fanous.successText) : AnyShapeStyle(Fanous.errorText)
    }
}

/// How much of a whole: a gold bar, red past the end. `mark` is where it is heading.
struct MeterBar: View {
    let share: Double
    var mark: Double?

    var body: some View {
        GeometryReader { proxy in
            let whole = max(1, share, mark ?? 0)
            // Red as soon as the month is heading over the budget, not only once it is spent.
            let fill = whole > 1 ? AnyShapeStyle(Fanous.errorText) : AnyShapeStyle(Fanous.primary)
            ZStack(alignment: .leading) {
                Capsule().fill(Fanous.divider)
                if let mark {
                    Capsule().fill(fill).opacity(0.3)
                        .frame(width: proxy.size.width * mark / whole)
                }
                Capsule().fill(fill)
                    .frame(width: max(share > 0 ? 6 : 0, proxy.size.width * share / whole))
                if whole > 1 {
                    // Where the budget ends.
                    Rectangle().fill(Fanous.textPrimary).frame(width: 2).offset(x: proxy.size.width / whole)
                }
            }
        }
        .frame(height: 8)
        .accessibilityHidden(true)
    }
}

/// Shares of a total as rows with a bar each.
struct ShareRows: View {
    @Environment(\.l10n) private var l10n
    let shares: [AdminShare]
    /// The strings' group: `admin.source` for `admin.source.search`.
    let names: String
    var money = false

    var body: some View {
        let total = max(shares.reduce(0) { $0 + $1.amount }, 1)
        VStack(spacing: FanousScale.spacingMd) {
            ForEach(shares) { share in
                VStack(spacing: 5) {
                    HStack(alignment: .firstTextBaseline) {
                        Text(l10n.name(names, share.id)).foregroundStyle(Fanous.textPrimary)
                        Spacer()
                        Text(
                            money
                                ? Figures.money(share.amount, l10n.language)
                                : DisplayFormat.count(Int(share.amount), l10n.language)
                        )
                        .monospacedDigit().foregroundStyle(Fanous.textPrimary)
                        Text(DisplayFormat.percent(share.amount / total, l10n.language)).monospacedDigit()
                            .foregroundStyle(Fanous.textSecondary).frame(minWidth: 40, alignment: .trailing)
                    }
                    .fanousFont(.label)
                    MeterBar(share: share.amount / total)
                }
                .accessibilityElement(children: .combine)
            }
        }
    }
}

/// Days as a gold curve or bars, with the highest value and the first, middle and last day written beside them.
struct DayChart: View {
    @Environment(\.l10n) private var l10n
    let days: AdminDays
    var previous: [Double]?
    var style: WidgetChart.Style = .area
    var height: CGFloat = 150
    let label: String
    var text: (Double, AppLanguage) -> String = { DisplayFormat.count(Int($0), $1) }

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(l10n("admin.chart.top", text(days.counts.max() ?? 0, l10n.language))).fanousFont(.caption)
                .foregroundStyle(Fanous.textMuted)
            WidgetChart(values: days.counts, previous: previous, style: style, showsTop: true).frame(height: height)
            HStack {
                ForEach(marks, id: \.self) { index in
                    if index != marks.first { Spacer(minLength: 0) }
                    Text(ChartScale.day(days.day(index), l10n.language))
                }
            }
            .fanousFont(.caption).foregroundStyle(Fanous.textMuted)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(label)
        .accessibilityValue(text(days.total, l10n.language))
    }

    private var marks: [Int] {
        guard days.counts.count > 2 else { return Array(days.counts.indices) }
        return [0, (days.counts.count - 1) / 2, days.counts.count - 1]
    }
}

/// Buttons in a row that scrolls: one is chosen.
struct ChoiceChips<Value: Hashable>: View {
    struct Choice: Identifiable {
        let value: Value
        let title: String
        var icon: String?
        var count: String?
        var identifier: String

        var id: Value { value }
    }

    let choices: [Choice]
    @Binding var selection: Value

    var body: some View {
        ScrollViewReader { proxy in
            ScrollView(.horizontal) {
                HStack(spacing: FanousScale.spacingSm) {
                    ForEach(choices) { choice in chip(choice).id(choice.value) }
                }
                .padding(.horizontal, FanousScale.spacingLg)
                .padding(.vertical, FanousScale.spacingSm)
            }
            .scrollIndicators(.never)
            // A right-to-left row moves to its start once it is laid out, which undoes a scroll made while it appears.
            .task(id: selection) {
                try? await Task.sleep(for: .milliseconds(100))
                if !Task.isCancelled { withAnimation { proxy.scrollTo(selection, anchor: .center) } }
            }
        }
    }

    private func chip(_ choice: Choice) -> some View {
        let selected = selection == choice.value
        return Button {
            selection = choice.value
        } label: {
            HStack(spacing: 6) {
                if let icon = choice.icon { Image(systemName: icon).font(.system(size: 13)) }
                Text(choice.title)
                if let count = choice.count {
                    Text(count).monospacedDigit().foregroundStyle(
                        selected ? AnyShapeStyle(Fanous.part(\.drawerActiveText)) : AnyShapeStyle(Fanous.textSecondary))
                }
            }
            .fanousFont(.label)
            .foregroundStyle(selected ? AnyShapeStyle(Fanous.part(\.drawerActiveText)) : AnyShapeStyle(Fanous.textPrimary))
            .padding(.horizontal, 14).frame(minHeight: 38)
            .background { FanousSurfaceKind(kind: selected ? .active : .card, shape: .rounded(19)) }
            .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(selected ? .isSelected : [])
        .accessibilityIdentifier(choice.identifier)
    }
}

/// A count in a pill, red when something in it is late.
struct CountPill: View {
    @Environment(\.l10n) private var l10n
    let count: Int
    /// The server stopped counting there.
    var hasMore = false
    var isAlert = false

    var body: some View {
        Text(DisplayFormat.number(count, l10n.language) + (hasMore ? "+" : "")).fanousFont(.label).fontWeight(.bold)
            .monospacedDigit()
            .foregroundStyle(isAlert ? AnyShapeStyle(Fanous.onBadge) : AnyShapeStyle(Fanous.textPrimary))
            .padding(.horizontal, 10).frame(minWidth: 34, minHeight: 26)
            .background(Capsule().fill(isAlert ? AnyShapeStyle(Fanous.badge) : AnyShapeStyle(Fanous.divider)))
    }
}

/// Nothing here, and why.
struct NothingCard: View {
    let icon: String
    let title: String
    let message: String
    var actionTitle: String?
    var action: (() -> Void)?

    var body: some View {
        VStack(spacing: FanousScale.spacingMd) {
            Image(systemName: icon).font(.system(size: 34)).foregroundStyle(Fanous.accent).accessibilityHidden(true)
            Text(title).fanousFont(.title).foregroundStyle(Fanous.textPrimary).accessibilityAddTraits(.isHeader)
            Text(message).fanousFont(.body).foregroundStyle(Fanous.textSecondary).fixedSize(horizontal: false, vertical: true)
            if let actionTitle, let action {
                Button(actionTitle, action: action).buttonStyle(FanousButtonStyle(.primary))
                    .accessibilityIdentifier("nothing-action")
            }
        }
        .multilineTextAlignment(.center)
        .padding(FanousScale.spacingXl)
        .frame(maxWidth: .infinity)
        .fanousMaterial(.card) { .rounded($0.xl) }
    }
}

/// The forms of numbers this app adds to `DisplayFormat`.
enum Figures {
    static func money(_ dollars: Double, _ language: AppLanguage) -> String {
        DisplayFormat.money(Decimal((dollars * 100).rounded()) / 100, currency: "USD", language)
    }

    static func ago(_ date: Date, _ now: Date, _ language: AppLanguage) -> String {
        DisplayFormat.relative(date, to: now, language, unitsStyle: .full)
    }

    static func time(_ date: Date, _ language: AppLanguage) -> String {
        DisplayFormat.date(date, .dateTime.hour().minute(), language)
    }

    /// "Aug 11, 2026", «١١ أغسطس ٢٠٢٦»: one value, so without the comma the system writes before an Arabic year.
    static func day(_ date: Date, _ language: AppLanguage) -> String {
        let day = DisplayFormat.day(date, language)
        return language == .ar ? day.replacing("،", with: "") : day
    }

    /// "Aug 11, 2026 · 5:00 PM", «١١ أغسطس ٢٠٢٦، ٥:٠٠ م»: the month by its name, as on the charts.
    static func dayAndTime(_ date: Date, _ language: AppLanguage) -> String {
        DisplayFormat.meta([day(date, language), time(date, language)], language)
    }

    /// "Yesterday 21:14" would need the day too: a day and a time.
    static func moment(_ date: Date, _ now: Date, _ language: AppLanguage) -> String {
        DisplayFormat.meta([DisplayFormat.shortDay(date, language, now: now), time(date, language)], language)
    }

    /// 1284 s as "21 min": minutes and hours, never seconds.
    static func span(_ seconds: Double, _ l10n: L10n) -> String {
        let minutes = Int(seconds / 60)
        return minutes < 60
            ? DisplayFormat.counted(minutes, "admin.span.minutes", l10n)
            : DisplayFormat.counted(minutes / 60, "admin.span.hours", l10n)
    }
}
