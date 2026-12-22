#if os(iOS)
    import AUNCoreBridge
    import AUNDesign
    import SnapshotTesting
    import SwiftUI
    import Testing
    import UIKit

    @testable import AUNFeatures

    /// Every key screen in every site theme, light and dark, English and Arabic.
    ///
    /// References come from the CI simulator (iPhone 17): a missing reference is recorded and fails the run, and CI
    /// uploads `__Snapshots__` as an artifact to commit. `RECORD_SNAPSHOTS=1` re-records them all.
    @MainActor @Suite(.serialized) struct SnapshotTests {
        nonisolated static let themes = FanousThemeID.allCases
        nonisolated static let languages = [AppLanguage.en, .ar]
        nonisolated static let styles = [UIUserInterfaceStyle.light, .dark]

        private func assertView(
            _ view: some View, name: String, theme: FanousThemeID, language: AppLanguage, style: UIUserInterfaceStyle,
            line: UInt = #line
        ) {
            let root =
                view
                .fanousTheme(theme, dark: style == .dark)
                // Loops (loader breath, skeleton shine) land on their end state, so every render is the same.
                .transaction { $0.disablesAnimations = true }
                .environment(\.l10n, L10n(language))
                .environment(\.locale, language.locale)
                .environment(\.layoutDirection, language.isRTL ? .rightToLeft : .leftToRight)
            let host = UIHostingController(rootView: root)
            let traits = UITraitCollection(userInterfaceStyle: style)
            let record = ProcessInfo.processInfo.environment["RECORD_SNAPSHOTS"] == "1"
            // iOS 27.2 renders the native chat menu glyph differently on the dark Zujaj material.
            let version = ProcessInfo.processInfo.operatingSystemVersion
            let systemVariant =
                name == "live" && theme == .zujaj && style == .dark
                    && version.majorVersion == 27 && version.minorVersion >= 2 ? "-ios27-2" : ""
            let appearance = style == .dark ? "dark" : "light"
            withSnapshotTesting(record: record ? .all : .missing) {
                assertSnapshot(
                    of: host,
                    as: .image(precision: 0.97, perceptualPrecision: 0.95, size: CGSize(width: 393, height: 620), traits: traits),
                    named: "\(name)-\(theme.rawValue)-\(language.rawValue)-\(appearance)\(systemVariant)",
                    line: line)
            }
        }

        /// The fixtures a fixed number of days old, so their relative dates read the same on any day; the second has no
        /// views yet and shows its date alone.
        private func videos(_ language: AppLanguage) -> [Video] {
            var videos = FixtureCatalogService.videos(arabic: language == .ar)
            for index in videos.indices {
                videos[index].dateCreated = Date().addingTimeInterval(-(Double(index + 2) * 86_400 + 7_200))
            }
            videos[1].views = 0
            return videos
        }

        /// Title cards in the snapshot's language, as the app shows them.
        private func rails(_ language: AppLanguage) -> [HomeRail] {
            let videos = videos(language)
            return [
                HomeRail(kind: .trending, videos: Array(videos.prefix(3))),
                HomeRail(kind: .recent, videos: Array(videos.suffix(3))),
            ]
        }

        /// The first video with its own chapters, as the watch page loads them.
        private func content(_ language: AppLanguage) -> WatchContent {
            let video = videos(language)[0]
            return WatchContent(video: video, chapters: FixtureLibrary.chapters(viewerID: video.id))
        }

        @Test(arguments: themes, languages)
        func home(theme: FanousThemeID, language: AppLanguage) {
            for style in Self.styles {
                assertView(
                    HomeRailsContent(rails: rails(language), open: { _ in }), name: "home", theme: theme, language: language,
                    style: style)
            }
        }

        @Test(arguments: themes, languages)
        func states(theme: FanousThemeID, language: AppLanguage) {
            for style in Self.styles {
                assertView(
                    VStack(spacing: 0) {
                        HomeSkeleton().frame(height: 300).clipped()
                        ErrorStateView {}
                    }
                    .fanousPage(),
                    name: "states", theme: theme, language: language, style: style)
            }
        }

        @Test(arguments: themes, languages)
        func watchDetails(theme: FanousThemeID, language: AppLanguage) {
            for style in Self.styles {
                assertView(
                    WatchDetails(content: content(language), webBaseURL: AppEnvironment.qa.webBaseURL, seek: { _ in })
                        .padding()
                        .frame(maxHeight: .infinity, alignment: .top)
                        .fanousMaterial(.page),
                    name: "watch", theme: theme, language: language, style: style)
            }
        }

        /// Times are left out: they read in the machine's time zone.
        private func liveContent(_ language: AppLanguage, _ state: LiveState, _ mode: LiveMode) -> LiveContent {
            var stream = FixtureLiveService(language: language).all[0]
            stream.scheduledStart = nil
            return LiveContent(stream: stream, timed: TimedLiveState(state: state), mode: mode)
        }

        @Test(arguments: themes, languages)
        func live(theme: FanousThemeID, language: AppLanguage) {
            let fixture = FixtureLiveService(language: language)
            let onAir = liveContent(language, LiveState(status: .live, eventType: .halqa, chat: .init(enabled: true)), .live)
            for style in Self.styles {
                assertView(
                    VStack(spacing: FanousScale.spacingLg) {
                        LiveDetails(content: onAir, viewers: 128, webBaseURL: AppEnvironment.qa.webBaseURL)
                        LiveChatView(
                            streamID: onAir.stream.id,
                            webBaseURL: AppEnvironment.qa.webBaseURL,
                            messages: Array(fixture.messages.prefix(4)),
                            pinned: fixture.pinned,
                            isReplay: false
                        )
                        .frame(height: 400)
                    }
                    .padding().frame(maxHeight: .infinity, alignment: .top).fanousMaterial(.page),
                    name: "live", theme: theme, language: language, style: style)
            }
        }

        @Test(arguments: themes, languages)
        func livePremiere(theme: FanousThemeID, language: AppLanguage) {
            let coming = liveContent(language, LiveState(status: .scheduled, kind: .premiere), .soon)
            var card = FixtureLiveService(language: language).all[0]
            card.kind = .premiere
            for style in Self.styles {
                assertView(
                    VStack(spacing: FanousScale.spacingLg) {
                        LiveNotice(content: coming, untilStart: 7954)
                        LiveRail(streams: [card], open: { _ in }, seeAll: {})
                    }
                    .padding(.vertical).frame(maxHeight: .infinity, alignment: .top).fanousMaterial(.page),
                    name: "premiere", theme: theme, language: language, style: style)
            }
        }
    }
#endif
