#if os(iOS) || os(macOS)
    import AUNCoreBridge
    import AUNDesign
    import SwiftUI

    /// One of our own ads. Only its link opens the sponsor's page; nothing on it moves, sounds or takes the focus.
    struct AdCard: View {
        enum Layout {
            /// A phone: a square picture beside all the texts.
            case compact
            /// Home and the video page on iPad and Mac: a wide picture.
            case wide
            /// The column beside the player: smaller, without the body.
            case side
        }

        /// A page at least this wide has room for the wide card.
        static let wideFrom: CGFloat = 600

        @Environment(\.l10n) private var l10n
        @Environment(\.fanous) private var theme
        @Environment(\.openURL) private var openURL
        @Environment(\.dynamicTypeSize) private var dynamicTypeSize
        /// 100 at the default text size: the label's own scale, for the space it takes in the name's first line.
        @ScaledMetric(relativeTo: .caption) private var labelScale: CGFloat = 100
        @State private var showsAbout = false
        @State private var hidesAfterAbout = false
        let ad: SponsorAd
        let layout: Layout
        let surface: AdSurface
        let webBaseURL: URL
        let open: () -> Void
        let hide: () -> Void

        private var isStacked: Bool { dynamicTypeSize.isAccessibilitySize }

        var body: some View {
            Group {
                if isStacked {
                    VStack(alignment: .leading, spacing: FanousScale.spacingMd) {
                        picture.aspectRatio(16 / 9, contentMode: .fit)
                        texts
                    }
                } else {
                    HStack(alignment: .top, spacing: gap) {
                        picture.frame(width: pictureSize.width, height: pictureSize.height)
                        // Beside a wide picture that is taller, the texts are in the middle of it.
                        texts.frame(minHeight: layout == .wide ? pictureSize.height : nil)
                    }
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(layout == .side ? 8 : 10)
            .overlay(alignment: .topTrailing) { if !isStacked { menu } }
            .fanousMaterial(.card) { .rounded($0.lg) }
            .accessibilityElement(children: .contain)
            .accessibilityLabel(l10n("ads.region", isolated(ad.sponsor)))
            .accessibilityIdentifier("ad-card")
            // Hidden once the sheet is gone: the card holds the sheet.
            .sheet(isPresented: $showsAbout) {
                if hidesAfterAbout { hide() }
            } content: {
                AboutAdSheet(ad: ad, report: report) { hidesAfterAbout = true }
            }
        }

        private var gap: CGFloat { layout == .side ? FanousScale.spacingSm : FanousScale.spacingMd }

        private var pictureSize: CGSize {
            switch layout {
            case .compact: CGSize(width: 104, height: 104)
            case .wide: CGSize(width: 224, height: 126)
            case .side: CGSize(width: 96, height: 54)
            }
        }

        private var picture: some View {
            Color(theme.colors.surfaceRaised)
                .overlay {
                    // No placeholder that moves: the space is there from the start.
                    if let local = LocalImage.load(ad.imageURL) {
                        local.resizable().scaledToFill()
                    } else {
                        AsyncImage(url: ad.imageURL) { phase in
                            if case .success(let image) = phase { image.resizable().scaledToFill() }
                        }
                    }
                }
                .clipShape(FanousShape.rounded(theme.radius.md))
                .accessibilityElement()
                .accessibilityLabel(ad.imageAlt)
                .accessibilityAddTraits(.isImage)
                .accessibilityIdentifier("ad-picture")
                .accessibilitySortPriority(2)
        }

        /// Beside the picture, the first lines leave room for the menu in the card's corner.
        private var menuRoom: CGFloat { isStacked ? 0 : 32 }

        private var texts: some View {
            VStack(alignment: .leading, spacing: 0) {
                if isStacked {
                    // Under the picture, which has no even ground for the menu.
                    HStack(alignment: .top, spacing: 0) {
                        sponsor.frame(maxWidth: .infinity, alignment: .leading)
                        menu
                    }
                } else {
                    sponsor.padding(.trailing, menuRoom)
                }
                Text(ad.headline)
                    .fanousFont(layout == .side ? .label : .body)
                    .fontWeight(.bold)
                    .foregroundStyle(Fanous.textPrimary)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.top, FanousScale.spacingXs)
                    .padding(.trailing, menuRoom)
                    .accessibilityIdentifier("ad-headline")
                    .accessibilitySortPriority(5)
                if let body = ad.body, layout != .side {
                    Text(body)
                        .fanousFont(.label)
                        .fontWeight(.regular)
                        .foregroundStyle(Fanous.textSecondary)
                        .lineLimit(isStacked ? nil : 2)
                        .padding(.top, 2)
                        .accessibilityIdentifier("ad-body")
                        .accessibilitySortPriority(4)
                }
                link
            }
            .multilineTextAlignment(.leading)
        }

        /// The label and the name. The contract gives the name two lines, and three in a narrow card; a wide one never needs
        /// the third. Its second line starts under the label. VoiceOver and About this ad always have it whole.
        private var sponsor: some View {
            ZStack(alignment: Alignment(horizontal: .leading, vertical: .firstTextBaseline)) {
                AdChip()
                Text("\(labelSpace)\(Text(verbatim: isolated(ad.sponsor)))")
                    .fanousFont(.label)
                    .fontWeight(.semibold)
                    .foregroundStyle(Fanous.textPrimary)
                    .lineLimit(isStacked ? nil : 3)
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityLabel(ad.sponsor)
            }
            .accessibilityElement(children: .combine)
            .accessibilityIdentifier("ad-sponsor")
            .accessibilitySortPriority(6)
        }

        /// As wide as the label with the gap after it: its own word unseen, then its padding. Known without measuring, so the
        /// name never wraps anew once it is on the screen.
        private var labelSpace: Text {
            let font = theme.font(.caption, arabic: l10n.language.isRTL, scale: labelScale / 100)
            let word = Text(verbatim: l10n("ads.label")).font(font).fontWeight(.bold).foregroundStyle(.clear)
            let gap = Image(size: CGSize(width: 2 * AdChip.padding + FanousScale.spacingSm, height: 1)) { _ in }
            return Text("\(word)\(gap)")
        }

        private var link: some View {
            Button(action: open) {
                // The address reads left to right, in Arabic too. The arrow is part of the text, so it follows the address's
                // end on the last line, and a space that doesn't break keeps it there.
                Text("\(Text(verbatim: linkText))\u{00A0}\(Image(systemName: arrow))")
                    .fixedSize(horizontal: false, vertical: true)
                    .imageScale(.small)
                    .fanousFont(.label)
                    .fontWeight(.semibold)
                    .foregroundStyle(Fanous.link)
                    .frame(minHeight: 36)
                    .contentShape(Rectangle().inset(by: -4))
            }
            .buttonStyle(.plain)
            .accessibilityLabel(l10n("ads.open", "\u{2066}\(ad.domain)\u{2069}"))
            .accessibilityRemoveTraits(.isButton)
            .accessibilityAddTraits(.isLink)
            .accessibilityIdentifier("ad-open")
            .accessibilitySortPriority(3)
        }

        private var arrow: String { l10n.language.isRTL ? "arrow.up.left" : "arrow.up.right" }
        private var linkText: String { l10n("ads.open", "\u{2066}\(Self.shownDomain(ad.domain))\u{2069}") }

        /// The end of a domain says whose page the link opens, so a long one loses its beginning, from 31 letters on as on the
        /// website. Lines break after a dot or a hyphen, not inside a word.
        nonisolated static func shownDomain(_ domain: String) -> String {
            let most = 30
            let shown = domain.count > most ? "…" + domain.suffix(most - 1) : domain
            return shown.replacing(/[.-]/) { "\($0.output)\u{200B}" }
        }

        private var menu: some View {
            Menu {
                Button {
                    showsAbout = true
                } label: {
                    Label(l10n("ads.about"), systemImage: "info.circle")
                }
                .accessibilityIdentifier("ad-about")
                Button(action: report) { Label(l10n("ads.report"), systemImage: "flag") }
                    .accessibilityIdentifier("ad-report")
                Button(action: hide) { Label(l10n("ads.hide"), systemImage: "eye.slash") }
                    .accessibilityIdentifier("ad-hide")
            } label: {
                Image(systemName: "ellipsis")
                    .rotationEffect(.degrees(90))
                    .font(.body.weight(.semibold))
                    .foregroundStyle(Fanous.textPrimary)
                    .frame(width: 44, height: 44)
                    .contentShape(Rectangle())
                    .accessibilityLabel(l10n("ads.options"))
            }
            .menuIndicator(.hidden)
            .buttonStyle(.plain)
            .accessibilityIdentifier("ad-menu")
            .accessibilitySortPriority(1)
        }

        /// The website's report page, in the system browser, as for videos.
        private func report() {
            openURL(
                ViewerReportURL.ad(
                    id: ad.id, surface: surface, language: l10n.language.rawValue, webBaseURL: webBaseURL))
        }
    }

    /// The label every ad starts with, our own too.
    private struct AdChip: View {
        static let padding = FanousScale.spacingSm
        @Environment(\.l10n) private var l10n
        @Environment(\.fanous) private var theme

        var body: some View {
            Text(l10n("ads.label"))
                .fanousFont(.caption)
                .fontWeight(.bold)
                .foregroundStyle(Fanous.textPrimary)
                .lineLimit(1)
                .fixedSize()
                .padding(.horizontal, Self.padding)
                .overlay { FanousShape.rounded(theme.radius.sm).stroke(Color(theme.colors.textSecondary), lineWidth: 1) }
                .layoutPriority(1)
        }
    }

    /// A name inside a sentence of the other direction keeps its own.
    func isolated(_ name: String) -> String { "\u{2068}\(name)\u{2069}" }

    // MARK: - About this ad

    /// What About this ad says.
    struct AboutAd {
        let from: String
        let why: String
        let unused: String

        init(_ ad: SponsorAd, platform: AdPlatform, _ l10n: L10n) {
            let sponsor = isolated(ad.sponsor)
            if let paidBy = ad.paidBy {
                from = l10n("ads.about.from.paidBy", sponsor, isolated(paidBy))
            } else {
                from = l10n(ad.kind == .own ? "ads.about.from.own" : "ads.about.from.sponsor", sponsor)
            }
            let days = Self.days(ad, l10n.language)
            why = l10n("ads.about.why.\(platform.rawValue)", days.first, days.last)
            unused = ad.kind == .own ? l10n("ads.about.unused.own") : l10n("ads.about.unused.sponsor", sponsor)
        }

        /// US Eastern days, as our team set them. The year only where the two differ.
        private static func days(_ ad: SponsorAd, _ language: AppLanguage) -> (first: String, last: String) {
            var calendar = DisplayFormat.gregorian
            calendar.timeZone = SponsorAd.timeZone
            let days = ad.days
            let sameYear = calendar.component(.year, from: days.first) == calendar.component(.year, from: days.last)
            let style = Date.FormatStyle(timeZone: SponsorAd.timeZone).day().month(.wide)
            let text = { DisplayFormat.date($0, sameYear ? style : style.year(), language) }
            return (text(days.first), text(days.last))
        }
    }

    struct AboutAdSheet: View {
        @Environment(\.l10n) private var l10n
        @Environment(\.dismiss) private var dismiss
        @Environment(\.dynamicTypeSize) private var dynamicTypeSize
        #if os(iOS)
            @Environment(\.verticalSizeClass) private var verticalSizeClass
        #endif
        @State private var headerHeight: CGFloat = 76
        @State private var textHeight: CGFloat = 344
        /// What the text has to show itself in.
        @State private var room: CGFloat = .infinity
        let ad: SponsorAd
        var platform: AdPlatform = .current ?? .ios
        let report: () -> Void
        let hide: () -> Void

        var body: some View {
            VStack(spacing: 0) {
                header
                #if os(macOS)
                    page.fanousSheetHeight()
                #else
                    ScrollView { page }
                        .scrollBounceBehavior(.basedOnSize)
                        .onGeometryChange(for: CGFloat.self) {
                            $0.size.height
                        } action: {
                            room = $0
                        }
                #endif
            }
            #if !os(macOS)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            #endif
            .fanousPage()
            .environment(\.layoutDirection, l10n.language.isRTL ? .rightToLeft : .leftToRight)
            #if os(iOS)
                .presentationDetents(dynamicTypeSize.isAccessibilitySize ? [.large] : [.height(headerHeight + textHeight)])
                .presentationBackground { FanousSurfaceKind(kind: .page, shape: .rect) }
            #else
                .frame(width: 460)
            #endif
        }

        /// A phone on its side: little height.
        private var isLow: Bool {
            #if os(iOS)
                verticalSizeClass == .compact
            #else
                false
            #endif
        }

        /// The title and ✕ stay while the text scrolls. So that the text keeps its room, the title grows with the person's text
        /// size only so far, as the system's own bars do.
        private var header: some View {
            HStack(alignment: .firstTextBaseline) {
                Text(l10n("ads.about"))
                    .fanousFont(.title)
                    .fontWeight(.bold)
                    .foregroundStyle(Fanous.textPrimary)
                    .lineLimit(isLow ? 1 : 2)
                    .minimumScaleFactor(0.7)
                    .accessibilityAddTraits(.isHeader)
                    .accessibilityIdentifier("ad-about-title")
                Spacer(minLength: FanousScale.spacingSm)
                Button {
                    dismiss()
                } label: {
                    Image(systemName: "xmark")
                        .font(.body.weight(.medium))
                        .foregroundStyle(Fanous.textSecondary)
                        .frame(width: 44, height: 44)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .keyboardShortcut(.cancelAction)
                .accessibilityLabel(l10n("common.dismiss"))
                .accessibilityIdentifier("ad-about-close")
            }
            .dynamicTypeSize(...(isLow ? DynamicTypeSize.xxLarge : .accessibility2))
            .padding(.horizontal, FanousScale.spacingXl)
            .padding(.top, isLow ? FanousScale.spacingSm : FanousScale.spacingXl)
            .padding(.bottom, FanousScale.spacingXs)
            .frame(maxWidth: 560)
            .frame(maxWidth: .infinity)
            .overlay(alignment: .bottom) { if textHeight > room + 1 { Divider() } }
            #if os(iOS)
                .onGeometryChange(for: CGFloat.self) {
                    $0.size.height
                } action: { height in
                    if height > 0 { headerHeight = ceil(height) }
                }
            #endif
        }

        private var page: some View {
            let about = AboutAd(ad, platform: platform, l10n)
            return VStack(alignment: .leading, spacing: FanousScale.spacingLg) {
                part("ads.about.from", about.from, id: "ad-about-from")
                part("ads.about.why", about.why, id: "ad-about-why")
                part("ads.about.unused", about.unused, id: "ad-about-unused")
                ViewThatFits(in: .horizontal) {
                    // At its own width: a row offers each button half, which cuts the longer one.
                    HStack(spacing: FanousScale.spacingLg) { buttons }.fixedSize()
                    VStack(alignment: .leading, spacing: FanousScale.spacingSm) { buttons }
                        .multilineTextAlignment(.leading)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            .padding([.horizontal, .bottom], FanousScale.spacingXl)
            .padding(.top, FanousScale.spacingLg - FanousScale.spacingXs)
            .frame(maxWidth: 560, alignment: .leading)
            .frame(maxWidth: .infinity)
            #if os(iOS)
                .onGeometryChange(for: CGFloat.self) {
                    $0.size.height
                } action: { height in
                    if height > 0 { textHeight = ceil(height) }
                }
            #endif
        }

        private func part(_ key: String, _ text: String, id: String) -> some View {
            VStack(alignment: .leading, spacing: 2) {
                Text(l10n(key)).fanousFont(.label).fontWeight(.regular).foregroundStyle(Fanous.textSecondary)
                Text(text).fanousFont(.body).foregroundStyle(Fanous.textPrimary)
                    .accessibilityIdentifier(id)
            }
            .fixedSize(horizontal: false, vertical: true)
        }

        @ViewBuilder private var buttons: some View {
            Button {
                dismiss()
                report()
            } label: {
                Label(l10n("ads.report"), systemImage: "flag").padding(.vertical, FanousScale.spacingXs)
            }
            .buttonStyle(FanousButtonStyle(.secondary))
            .accessibilityIdentifier("ad-about-report")
            Button {
                hide()
                dismiss()
            } label: {
                Text(l10n("ads.hide"))
                    .fanousFont(.label)
                    .fontWeight(.semibold)
                    .foregroundStyle(Fanous.link)
                    .frame(minHeight: 44)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityIdentifier("ad-about-hide")
        }
    }
#endif
