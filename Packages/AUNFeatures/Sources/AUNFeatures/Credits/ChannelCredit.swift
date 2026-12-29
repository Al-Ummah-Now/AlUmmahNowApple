import AUNCoreBridge
import AUNDesign
import SwiftUI

/// One channel of a credit: the item's own channel first, then its collaborators in the order that channel chose.
struct CreditedChannel: Identifiable, Hashable, Sendable {
    let id: String
    let name: String
    var avatarURL: URL?
    var subscribers: Int?
    /// Nil until it is known.
    var isSubscribed: Bool?

    init(
        id: String, name: String, avatarURL: URL? = nil, subscribers: Int? = nil, isSubscribed: Bool? = nil
    ) {
        self.id = id
        self.name = name
        self.avatarURL = avatarURL
        self.subscribers = subscribers
        self.isSubscribed = isSubscribed
    }

    init(_ channel: VideoCollaborator, _ language: AppLanguage) {
        self.init(
            id: channel.id, name: channel.displayName(language), avatarURL: channel.avatarURL,
            subscribers: channel.subscriberCount, isSubscribed: channel.isSubscribed)
    }

    /// Owner first. Empty when nobody is credited, or the item names no channel of its own: the page then shows what it
    /// always did.
    static func list(owner: CreditedChannel?, _ others: [VideoCollaborator], _ language: AppLanguage) -> [CreditedChannel] {
        let others = others.filter { $0.id != owner?.id }
        guard let owner, !owner.name.isEmpty, !others.isEmpty else { return [] }
        return [owner] + others.map { CreditedChannel($0, language) }
    }
}

extension Video {
    func credits(_ language: AppLanguage) -> [CreditedChannel] {
        guard !collaborators.isEmpty else { return [] }
        return CreditedChannel.list(
            owner: .init(id: channelID ?? "", name: ChannelLabel.name(self, language), avatarURL: channelAvatarURL),
            collaborators, language)
    }

    /// The channels on one line where only text goes: the player's title, the lock screen.
    func creditLine(_ language: AppLanguage) -> String? {
        let credits = credits(language)
        return credits.isEmpty ? displayChannelName(language) : CreditText.line(credits.map(\.name), L10n(language))
    }
}

extension LiveStream {
    func credits(_ language: AppLanguage) -> [CreditedChannel] {
        guard !collaborators.isEmpty else { return [] }
        return CreditedChannel.list(
            owner: .init(id: channelID ?? "", name: channelName ?? "", avatarURL: channelAvatarURL), collaborators, language)
    }

    func creditLine(_ language: AppLanguage) -> String? {
        let credits = credits(language)
        return credits.isEmpty ? channelName : CreditText.line(credits.map(\.name), L10n(language))
    }
}

/// The words of a credit.
enum CreditText {
    /// "and 3 more": how many channels follow the first name.
    static func more(_ others: Int, _ l10n: L10n) -> String { DisplayFormat.counted(others, "collab.more", l10n) }

    /// "and B". The Arabic «و» joins an Arabic name and stands apart from any other.
    static func second(_ name: String, _ l10n: L10n) -> String {
        let isArabic = name.unicodeScalars.first { $0.properties.isAlphabetic }.map { (0x0600...0x06FF).contains($0.value) }
        let line = l10n(isArabic == true ? "collab.second" : "collab.second.latin", DisplayFormat.isolate(name))
        return l10n.language == .ar ? "\u{200F}" + line : line
    }

    /// The whole credit on one line, for a screen reader and wherever text can't be measured. Two channels are both
    /// named; from three it is the first and how many follow.
    static func line(_ names: [String], _ l10n: L10n) -> String {
        guard let first = names.first else { return "" }
        guard names.count > 1 else { return first }
        let rest = names.count == 2 ? second(names[1], l10n) : more(names.count - 1, l10n)
        return (l10n.language == .ar ? "\u{200F}" : "") + DisplayFormat.isolate(first) + " " + rest
    }
}

/// The channels' pictures: the first in front at the reading side, each next one tucked behind it.
struct ChannelStack: View {
    @Environment(\.layoutDirection) private var direction
    let channels: [CreditedChannel]
    var size: CGFloat = 20

    private var covered: CGFloat { (size * 0.3).rounded() }

    var body: some View {
        HStack(spacing: -covered) {
            ForEach(Array(channels.prefix(3).enumerated()), id: \.element.id) { index, channel in
                ChannelAvatar(url: channel.avatarURL, name: channel.name, size: size, covered: index == 0 ? 0 : covered)
                    .clipShape(
                        TuckedCircle(
                            step: index == 0 ? 0 : size - covered, gap: size >= 32 ? 2 : 1.5,
                            isMirrored: direction == .rightToLeft))
            }
        }
        .fixedSize()
        .accessibilityHidden(true)
    }
}

/// A circle without the part the circle before it lies over, and a gap around that one: whatever is behind the stack
/// shows between the pictures.
private struct TuckedCircle: Shape {
    let step: CGFloat
    let gap: CGFloat
    let isMirrored: Bool

    var layoutDirectionBehavior: LayoutDirectionBehavior { .fixed }

    func path(in rect: CGRect) -> Path {
        let circle = Path(ellipseIn: rect)
        guard step > 0 else { return circle }
        let front = rect.offsetBy(dx: isMirrored ? step : -step, dy: 0).insetBy(dx: -gap, dy: -gap)
        return circle.subtracting(Path(ellipseIn: front))
    }
}

/// Around a `ViewThatFits` of texts in a view as wide as its text. That width is measured once and offered again when it
/// is drawn, less a rounding: the whole text then no longer fits, and the short one stands in its room. A point more
/// than offered keeps the choice.
struct SteadyFit: Layout {
    private func room(_ proposal: ProposedViewSize) -> ProposedViewSize {
        ProposedViewSize(width: proposal.width.map { $0 + 1 }, height: proposal.height)
    }

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache _: inout ()) -> CGSize {
        subviews.first?.sizeThatFits(room(proposal)) ?? .zero
    }

    func placeSubviews(in bounds: CGRect, proposal _: ProposedViewSize, subviews: Subviews, cache _: inout ()) {
        subviews.first?.place(at: bounds.origin, proposal: room(ProposedViewSize(bounds.size)))
    }
}

/// "A and B" where both names fit whole, else "A and 1 more"; from three channels always "A and 3 more". Only the first
/// name is ever cut.
struct ChannelNames: View {
    @Environment(\.l10n) private var l10n
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    let channels: [CreditedChannel]

    private var line: String { CreditText.line(channels.map(\.name), l10n) }

    var body: some View {
        Group {
            if dynamicTypeSize.isAccessibilitySize {
                Text(line).fixedSize(horizontal: false, vertical: true)
            } else if channels.count == 2 {
                SteadyFit {
                    ViewThatFits(in: .horizontal) {
                        Text(line).lineLimit(1)
                        short
                    }
                }
            } else {
                short
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(line)
    }

    private var short: some View {
        HStack(spacing: 4) {
            Text(channels.first?.name ?? "").lineLimit(1).truncationMode(.tail)
            Text(CreditText.more(channels.count - 1, l10n)).lineLimit(1).fixedSize()
        }
    }
}

/// The channel line of a card whose item credits other channels.
struct CardCredit: View {
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    let channels: [CreditedChannel]
    #if os(tvOS)
        var size: CGFloat = 36
    #else
        var size: CGFloat = 20
    #endif

    var body: some View {
        HStack(spacing: size * 0.3) {
            if !dynamicTypeSize.isAccessibilitySize { ChannelStack(channels: channels, size: size) }
            ChannelNames(channels: channels)
        }
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("card-credit")
    }
}

/// Beside a comment's author: the video's own channel (filled), or a channel credited on it (outlined). Both are words,
/// so neither depends on its colour.
struct CommentRoleBadge: View {
    @Environment(\.l10n) private var l10n
    let role: CommentAuthorRole

    var body: some View {
        Text(l10n(role == .creator ? "collab.creator" : "collab.collaborator"))
            .liveFont(.caption).fontWeight(.semibold)
            .foregroundStyle(role == .creator ? AnyShapeStyle(Fanous.link) : AnyShapeStyle(Fanous.textPrimary))
            .lineLimit(1)
            .padding(.horizontal, 8)
            .padding(.vertical, 1)
            .background { if role == .creator { FanousShape.rounded(6).fill(Fanous.accent.opacity(0.2)) } }
            .overlay { if role == .collaborator { FanousShape.rounded(6).strokeBorder(Fanous.outline, lineWidth: 1) } }
            .fixedSize()
            .accessibilityIdentifier("comment-role-\(role.rawValue)")
    }
}
