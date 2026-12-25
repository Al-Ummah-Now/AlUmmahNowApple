import AUNCoreBridge
import AUNDesign
import AUNWidgetParts
import SwiftUI
import WidgetKit

/// Any Admin widget in any size, in the app's language and site theme.
public struct AdminWidgetView: View {
    @Environment(\.colorScheme) private var colorScheme
    let kind: AdminWidgetKind
    let size: WidgetSize
    let period: Int
    let preset: AdminWidgetPreset
    let state: AdminWidgetState
    let language: AppLanguage
    let themeID: FanousThemeID
    let oldAfter: TimeInterval
    let now: Date

    public init(
        kind: AdminWidgetKind, size: WidgetSize, period: Int = 30, preset: AdminWidgetPreset = .all, state: AdminWidgetState,
        language: AppLanguage, themeID: FanousThemeID = .fallback, oldAfter: TimeInterval = WidgetFrequency.often.oldAfter,
        now: Date
    ) {
        self.kind = kind
        self.size = size
        self.period = period
        self.preset = preset
        self.state = state
        self.language = language
        self.themeID = themeID
        self.oldAfter = oldAfter
        self.now = now
    }

    public var body: some View {
        content
            .containerBackground(for: .widget) {
                if !size.isAccessory { Self.ground(size).modifier(look).modifier(WidgetTextScale()) }
            }
            .widgetURL(AdminWidgetKind.link(kind.path))
            .modifier(look)
            .modifier(WidgetTextScale())
            .dynamicTypeSize(...DynamicTypeSize.accessibility1)
    }

    private var look: WidgetLook { WidgetLook(language: language, theme: FanousTheme(themeID, dark: colorScheme == .dark)) }

    /// The ground with its star pattern, quieter under the last line.
    public static func ground(_ size: WidgetSize) -> WidgetGround {
        WidgetGround { scale in PatternQuiet(strength: size == .small ? 1 : 0.6, foot: 16 + 18 * max(1, scale)) }
    }

    @ViewBuilder private var content: some View {
        if case .ready(let figures) = state {
            let faces = AdminWidgetFaces(figures: figures, period: period, preset: preset, l10n: L10n(language))
            switch Result(catching: { () throws(AdminWidgetGap) in try faces.face(kind) }) {
            case .success(let face):
                if size.isAccessory {
                    AdminAccessory(kind: kind, face: face, size: size)
                } else {
                    AdminFaceView(kind: kind, face: face, size: size, asOf: figures.asOf, isOld: isOld(figures))
                        // Hidden while the device is locked, for whoever has it lie open on a desk.
                        .privacySensitive(kind == .costs || kind == .cloud || kind == .overview)
                }
            case .failure(let gap): AdminWidgetMessage(kind: kind, icon: gap.icon, text: gap.key, size: size)
            }
        } else {
            AdminWidgetMessage(kind: kind, icon: state.icon, text: state.key, size: size)
        }
    }

    private func isOld(_ figures: AdminFigures) -> Bool { now.timeIntervalSince(figures.asOf) > oldAfter }
}

/// The states without numbers: what the widget is, and one plain sentence.
struct AdminWidgetMessage: View {
    @Environment(\.l10n) private var l10n
    let kind: AdminWidgetKind
    let icon: String
    let text: String
    let size: WidgetSize

    var body: some View {
        switch size {
        case .circular:
            ZStack {
                AccessoryWidgetBackground(); Image(systemName: icon).font(.title3)
            }
            .accessibilityElement(children: .ignore).accessibilityLabel(l10n(text))
        case .inline, .rectangular: Label(l10n(text), systemImage: icon).font(.caption).lineLimit(3)
        default:
            VStack(alignment: .leading, spacing: 6) {
                AdminWidgetHeader(kind: kind)
                Spacer(minLength: 0)
                Image(systemName: icon).font(.system(size: 22)).foregroundStyle(Fanous.textMuted)
                Text(l10n(text)).widgetText(.body, lines: 5).foregroundStyle(Fanous.textSecondary)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
            .accessibilityElement(children: .combine)
        }
    }
}

struct AdminWidgetHeader: View {
    @Environment(\.l10n) private var l10n
    @Environment(\.widgetTextScale) private var scale
    let kind: AdminWidgetKind
    var note: String?

    /// In large text the name needs its sign's room.
    var body: some View {
        if scale > 1 {
            ViewThatFits(in: .horizontal) {
                line(showsSign: true)
                line(showsSign: false)
            }
        } else {
            line(showsSign: true)
        }
    }

    private func line(showsSign: Bool) -> some View {
        HStack(spacing: 6) {
            if showsSign {
                Image(systemName: kind.icon).widgetText(.body, weight: .semibold).foregroundStyle(Fanous.accent)
                    .widgetAccentable()
            }
            Text(l10n(kind.titleKey)).widgetText(.title, neverCut: scale > 1).foregroundStyle(Fanous.textPrimary)
                .layoutPriority(1)
            Spacer(minLength: 0)
            if let note { Text(note).widgetText(.note).foregroundStyle(Fanous.textSecondary) }
        }
    }
}

/// A face on the Home Screen or the desktop.
struct AdminFaceView: View {
    @Environment(\.l10n) private var l10n
    let kind: AdminWidgetKind
    let face: AdminWidgetFace
    let size: WidgetSize
    let asOf: Date
    let isOld: Bool

    var body: some View {
        WidgetFit(steps: 2, always: size == .large || (size == .medium && kind == .overview)) { step in
            switch size {
            case .medium: medium(step)
            case .large: large(step)
            default: small(step)
            }
        }
    }

    // MARK: Sizes

    private func small(_ step: Int) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            AdminWidgetHeader(kind: kind)
            if face.headline == nil {
                Spacer(minLength: 0)
                let rows = face.rows(most: 4 - step)
                AdminWidgetEven(rows: rows, columns: 1) { rows, showsSigns in
                    VStack(alignment: .leading, spacing: 2) {
                        ForEach(rows) { line($0, detailed: false, showsSign: showsSigns) }
                    }
                }
                Spacer(minLength: 0)
            } else {
                figure(.figure)
                caption
                if step == 0 {
                    if let meter = face.meter {
                        Spacer(minLength: 2)
                        WidgetShareBar(share: meter, isAlert: face.isAlert)
                        Spacer(minLength: 2)
                    } else if face.chart != nil {
                        chart.frame(minHeight: 14, maxHeight: .infinity).padding(.top, 2)
                    } else {
                        Spacer(minLength: 2)
                    }
                } else {
                    Spacer(minLength: 0)
                }
                aside(.note)
            }
            foot(showsPeriod: false)
        }
    }

    private func medium(_ step: Int) -> some View {
        // A share has a bar under its name.
        let most = face.rows.contains { $0.share != nil } ? 3 : 4
        return VStack(alignment: .leading, spacing: 4) {
            AdminWidgetHeader(kind: kind, note: face.headline == nil ? face.caption : nil)
            if face.headline == nil {
                // The rows are the person's choice: only the eight of "All" may lose two, where they do not fit.
                let rows = face.rows(most: step == 0 ? 8 : 6)
                AdminWidgetEven(rows: rows, columns: 2) { columns($0, showsSigns: $1) }
            } else if face.rows.isEmpty || isChartFirst {
                HStack(alignment: .center, spacing: 14) {
                    lead.frame(maxWidth: 130, alignment: .leading)
                    chart.frame(maxWidth: .infinity, minHeight: 20, maxHeight: .infinity)
                }
                .frame(maxHeight: .infinity)
            } else {
                HStack(alignment: .center, spacing: 14) {
                    lead.frame(maxWidth: 118, alignment: .leading)
                    Rectangle().fill(Fanous.divider).frame(width: 1)
                    list(Array(face.rows.prefix(most - step))).frame(maxWidth: .infinity)
                }
                .frame(maxHeight: .infinity)
            }
            foot(showsPeriod: true)
        }
    }

    /// Titles can be of any length, so they are cut on their own; names are read whole in one size.
    @ViewBuilder private func list(_ rows: [AdminWidgetFace.Row]) -> some View {
        if rows.contains(where: \.isTitle) {
            VStack(spacing: 5) { ForEach(rows) { line($0, detailed: false) } }
        } else {
            AdminWidgetEven(rows: rows, columns: 1) { rows, showsSigns in
                VStack(spacing: 5) { ForEach(rows) { line($0, detailed: false, showsSign: showsSigns) } }
            }
        }
    }

    /// A trend says more in half a widget than the list under it.
    private var isChartFirst: Bool { [.visits, .playback, .health, .jobs, .costs].contains(kind) }

    private func large(_ step: Int) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            AdminWidgetHeader(kind: kind, note: face.headline == nil ? face.caption : nil)
            if face.headline != nil {
                HStack(alignment: .center, spacing: 8) {
                    VStack(alignment: .leading, spacing: 0) {
                        WidgetFigure(text: face.headline ?? "", role: .largeFigure, neverCut: true)
                        caption
                    }
                    Spacer(minLength: 0)
                    VStack(alignment: .trailing, spacing: 1) {
                        if let change = face.change { WidgetChange(change: change) }
                        aside(.body)
                    }
                }
                // The rows share what is left.
                .layoutPriority(2)
                if let meter = face.meter { WidgetShareBar(share: meter, isAlert: face.isAlert) }
                if face.chart != nil { chart.frame(minHeight: 34, maxHeight: .infinity) }
                if !face.stats.isEmpty {
                    WidgetDivider()
                    HStack(alignment: .top, spacing: 10) {
                        ForEach(face.stats) { WidgetStat(label: $0.name, value: $0.value) }
                    }
                }
            }
            if !face.rows.isEmpty { list(step) }
            if face.chart == nil { Spacer(minLength: 0) }
            foot(showsPeriod: true)
        }
    }

    @ViewBuilder private func list(_ step: Int) -> some View {
        if face.headline != nil { WidgetDivider() }
        if let title = face.rowsTitle, step == 0 { Text(title).widgetText(.note).foregroundStyle(Fanous.textSecondary) }
        if kind == .health {
            columns(Array(face.rows.prefix(16 - 4 * step)))
        } else {
            let most = face.chart != nil ? (face.stats.isEmpty ? 5 : 4) : 8
            VStack(spacing: face.chart == nil ? 7 : 4) {
                ForEach(face.rows.prefix(most - step)) {
                    // Without a chart the rows share the room, up to a height that still reads as one list.
                    line($0, detailed: face.chart == nil).frame(maxHeight: face.chart == nil ? 36 : nil)
                }
            }
            .layoutPriority(1)
        }
    }

    // MARK: Pieces

    private var lead: some View {
        VStack(alignment: .leading, spacing: 1) {
            figure(.figure)
            caption
            aside(.note)
            if let meter = face.meter { WidgetShareBar(share: meter, isAlert: face.isAlert).padding(.top, 4) }
        }
    }

    @ViewBuilder private func figure(_ role: WidgetTextRole) -> some View {
        if let headline = face.headline {
            // A state in words is no number to shout.
            if headline.contains(where: \.isNumber) {
                WidgetFigure(text: headline, role: role, neverCut: true)
            } else {
                Text(headline).widgetText(.value, lines: 2).foregroundStyle(
                    face.isAlert && !face.hasPlainHeadline
                        ? AnyShapeStyle(Fanous.errorText) : AnyShapeStyle(Fanous.textPrimary))
            }
        }
    }

    private var caption: some View { AdminWidgetCaption(text: face.caption, change: size == .large ? nil : face.change) }

    @ViewBuilder private func aside(_ role: WidgetTextRole) -> some View {
        if let aside = face.aside {
            let isRed = face.isAlert && !face.hasPlainAside
            HStack(spacing: 3) {
                if isRed { Image(systemName: "exclamationmark.triangle.fill").imageScale(.small) }
                Text(aside)
            }
            .widgetText(role)
            .foregroundStyle(isRed ? AnyShapeStyle(Fanous.errorText) : AnyShapeStyle(Fanous.textSecondary))
        }
    }

    @ViewBuilder private var chart: some View {
        switch face.chart {
        case .days(let days, let previous, let style):
            WidgetChart(
                values: size == .small ? days.last(14).counts : days.counts, previous: size == .small ? nil : previous,
                style: size == .small ? .bars : style, showsTop: size == .large)
        case .hours(let hours): WidgetChart(values: size == .small ? Array(hours.suffix(12)) : hours, style: .bars)
        case .uptime(let days): UptimeBars(days: days, height: nil)
        case nil: EmptyView()
        }
    }

    private func columns(_ rows: [AdminWidgetFace.Row], showsSigns: Bool = true) -> some View {
        let half = (rows.count + 1) / 2
        return HStack(alignment: .top, spacing: 14) {
            ForEach(0..<2, id: \.self) { index in
                VStack(spacing: kind == .health ? 4 : 6) {
                    ForEach(index == 0 ? rows.prefix(half) : rows.dropFirst(half)) {
                        line($0, detailed: size == .large, showsSign: showsSigns).frame(maxHeight: kind == .health ? nil : 26)
                    }
                }
                .frame(maxWidth: .infinity, maxHeight: kind == .health ? nil : .infinity, alignment: .top)
            }
        }
    }

    @ViewBuilder private func line(_ row: AdminWidgetFace.Row, detailed: Bool, showsSign: Bool = true) -> some View {
        let content = AdminWidgetLine(
            row: row, detailed: detailed && kind != .health, fit: size == .large ? .all : .name, showsSign: showsSign)
        if let link = row.path.flatMap(AdminWidgetKind.link), size != .small {
            AdminWidgetLink(url: link) { content }
        } else {
            content
        }
    }

    private func foot(showsPeriod: Bool) -> some View {
        HStack(spacing: 4) {
            if showsPeriod, kind.hasPeriod {
                Text(l10n("widget.period", DisplayFormat.days(face.dayCount ?? 30, l10n))).foregroundStyle(Fanous.textMuted)
            }
            Spacer(minLength: 0)
            if isOld { Image(systemName: "clock.arrow.circlepath") }
            Text(updated)
        }
        .widgetText(.note)
        .foregroundStyle(isOld ? AnyShapeStyle(Fanous.accent) : AnyShapeStyle(Fanous.textMuted))
    }

    private var updated: String {
        let time = DisplayFormat.date(asOf, .dateTime.hour().minute(), l10n.language)
        return size == .small ? time : l10n("widget.updated", time)
    }
}

extension AdminWidgetFace {
    fileprivate var dayCount: Int? { if case .days(let days, _, _) = chart { days.counts.count } else { nil } }
}

/// What the number is of, beside its change; under it where large text leaves no room for both.
private struct AdminWidgetCaption: View {
    let text: String
    let change: Double?

    var body: some View {
        if change != nil {
            ViewThatFits(in: .horizontal) {
                HStack(alignment: .firstTextBaseline, spacing: 5) { parts }
                VStack(alignment: .leading, spacing: 0) { parts }
            }
        } else {
            HStack(alignment: .firstTextBaseline, spacing: 5) { parts }
        }
    }

    @ViewBuilder private var parts: some View {
        if let change { WidgetChange(change: change, role: .body) }
        Text(text).widgetText(.note, neverCut: true).foregroundStyle(Fanous.textSecondary)
    }
}

/// A row that opens its own page; plain in pictures, where nothing opens it.
private struct AdminWidgetLink<Content: View>: View {
    @Environment(\.hasWidgetLinks) private var hasLinks
    let url: URL
    @ViewBuilder let content: Content

    var body: some View { if hasLinks { Link(destination: url) { content } } else { content } }
}

/// Rows with names, alike: in the largest size where every name fits its column, and with a sign on every alarm or
/// on none (the red numbers stay).
private struct AdminWidgetEven<Content: View>: View {
    @Environment(\.widgetTextScale) private var scale
    let rows: [AdminWidgetFace.Row]
    let columns: Int
    @ViewBuilder let content: (_ rows: [AdminWidgetFace.Row], _ showsSigns: Bool) -> Content

    private struct Try {
        var scale: Double
        var showsSigns: Bool
        var isBrief = false
    }

    private static var smaller: [Double] { [0.93, 0.86, 0.8, 0.74] }

    private var tries: [Try] {
        let least = min(1, scale)
        let larger = scale > 1 ? [1, 0.75, 0.5, 0.25].map { 1 + (scale - 1) * $0 } : []
        return (larger + [least]).flatMap { [Try(scale: $0, showsSigns: true), Try(scale: $0, showsSigns: false)] }
            + Self.smaller.map { Try(scale: least * $0, showsSigns: false) }
            // A total with the sign, where the words about what is wrong do not fit.
            + ([1] + Self.smaller).map { Try(scale: least * $0, showsSigns: false, isBrief: true) }
    }

    var body: some View {
        ViewThatFits(in: .horizontal) {
            ForEach(Array(tries.enumerated()), id: \.offset) { _, one in
                let rows = one.isBrief ? rows.map(\.briefly) : rows
                ZStack {
                    widest(rows, one.showsSigns)
                    content(rows, one.showsSigns).frame(minWidth: 0, idealWidth: 0, maxWidth: .infinity)
                }
                .environment(\.widgetTextScale, one.scale)
            }
            // Too narrow for all of them: each line shrinks on its own.
            content(rows.map(\.briefly), false).environment(\.widgetTextScale, min(1, scale))
        }
    }

    /// As wide as the longest name needs in every column, and nothing to see: the rows themselves have no say.
    private func widest(_ rows: [AdminWidgetFace.Row], _ showsSigns: Bool) -> some View {
        HStack(spacing: 14) {
            ForEach(0..<columns, id: \.self) { _ in
                VStack(spacing: 0) {
                    ForEach(rows) { AdminWidgetLine(row: $0, detailed: false, fit: .name, showsSign: showsSigns).least }
                }
            }
        }
        .frame(height: 0).hidden().accessibilityHidden(true)
    }
}

/// A name and its value, with a bar for a share.
private struct AdminWidgetLine: View {
    /// What a tight line does first.
    enum Fit {
        /// Everything gets a little smaller; a title is cut.
        case all
        /// The change goes: a number means nothing without its name.
        case name
    }

    @Environment(\.widgetTextScale) private var scale
    @Environment(\.l10n) private var l10n
    let row: AdminWidgetFace.Row
    let detailed: Bool
    let fit: Fit
    var showsSign = true

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            if detailed, let detail = row.detail {
                ViewThatFits(in: .horizontal) {
                    line(showsChange: true, detail: detail)
                    line(showsChange: true, detail: detail, detailScale: min(1, scale))
                    line(showsChange: true)
                }
            } else if fit == .name, row.change != nil {
                ViewThatFits(in: .horizontal) {
                    line(showsChange: true)
                    line(showsChange: false)
                }
            } else if row.isTitle, let brief = row.brief {
                ViewThatFits(in: .horizontal) {
                    line(showsChange: true)
                    line(showsChange: true, value: brief)
                }
            } else {
                line(showsChange: true)
            }
            if let share = row.share { WidgetShareBar(share: share, isAlert: row.isAlert) }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(DisplayFormat.meta(row.spoken + [change], l10n.language))
    }

    private var change: String? { row.change.map { DisplayFormat.percent($0, l10n.language, signed: true) } }

    /// The least the line needs to be read whole.
    var least: some View { line(showsChange: false).fixedSize() }

    private func line(showsChange: Bool, value: String? = nil, detail: String? = nil, detailScale: Double? = nil) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 5) {
            // A neutral value has nothing else to mark it.
            if row.isAlert, showsSign || row.hasPlainValue {
                Image(systemName: "exclamationmark.triangle.fill").widgetText(.note).foregroundStyle(Fanous.errorText)
            }
            Text(row.name).widgetText(.body, smallest: 0.85, neverCut: !row.isTitle).foregroundStyle(Fanous.textPrimary)
            Spacer(minLength: 2)
            if let detail {
                Text(detail).widgetText(.note).environment(\.widgetTextScale, detailScale ?? scale).foregroundStyle(
                    row.isAlert && !row.hasPlainDetail ? AnyShapeStyle(Fanous.errorText) : AnyShapeStyle(Fanous.textMuted))
            }
            if showsChange, let change = row.change { WidgetChange(change: change, role: .note) }
            Text(value ?? row.value).widgetText(.body, weight: .semibold).layoutPriority(1).foregroundStyle(
                row.isAlert && !row.hasPlainValue ? AnyShapeStyle(Fanous.errorText) : AnyShapeStyle(Fanous.textPrimary))
        }
    }
}

/// The Lock Screen sizes: one number in the system's own colour.
struct AdminAccessory: View {
    @Environment(\.l10n) private var l10n
    let kind: AdminWidgetKind
    let face: AdminWidgetFace
    let size: WidgetSize

    var body: some View {
        switch size {
        case .circular:
            ZStack {
                AccessoryWidgetBackground()
                VStack(spacing: 0) {
                    Image(systemName: icon).font(.system(size: 13, weight: .semibold))
                    if let short {
                        Text(short).font(.system(size: 16, weight: .bold)).monospacedDigit().minimumScaleFactor(0.5).lineLimit(1)
                            .widgetAccentable()
                    }
                }
                .padding(.horizontal, 5)
            }
            .accessibilityElement(children: .ignore).accessibilityLabel(spoken)
        case .inline: Label(spoken, systemImage: icon)
        default:
            HStack(spacing: 8) {
                VStack(alignment: .leading, spacing: 0) {
                    Label(l10n(kind.titleKey), systemImage: kind.icon).font(.caption).fontWeight(.semibold).widgetAccentable()
                    Text(face.headline ?? "").font(.title2).fontWeight(.bold).monospacedDigit()
                    Text(DisplayFormat.meta([change, face.aside ?? face.caption], l10n.language)).font(.caption2)
                        .foregroundStyle(.secondary)
                }
                .lineLimit(1).minimumScaleFactor(0.6)
                Spacer(minLength: 0)
                if case .days(let days, _, _) = face.chart {
                    WidgetChart(values: days.last(14).counts).frame(maxWidth: 52, maxHeight: 40)
                }
            }
        }
    }

    private var icon: String {
        kind == .health ? (face.isAlert ? "exclamationmark.triangle.fill" : "checkmark.circle") : kind.icon
    }
    /// Words do not fit a circle.
    private var short: String? { face.headline.flatMap { $0.contains(where: \.isNumber) ? $0 : nil } }
    private var change: String? { face.change.map { DisplayFormat.percent($0, l10n.language, signed: true) } }
    private var spoken: String { DisplayFormat.meta([l10n(kind.titleKey), face.headline], l10n.language) }
}
