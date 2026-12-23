import AUNCoreBridge
import AUNDesign
import AUNStudioWidgets
import SwiftUI

extension View {
    /// Tells the widgets about the session, and keeps their numbers fresh while Studio is open.
    func updatesStudioWidgets(_ session: StudioSession) -> some View { modifier(StudioWidgetHost(session: session)) }
}

private struct StudioWidgetHost: ViewModifier {
    @Environment(StudioWidgetUpdater.self) private var updater: StudioWidgetUpdater?
    @Environment(\.l10n) private var l10n
    @Environment(\.fanous) private var theme
    @Environment(\.scenePhase) private var scenePhase
    let session: StudioSession

    /// Everything the widgets show that is not a number.
    private struct Context: Equatable {
        var phase: StudioSession.Phase
        var account: String?
        var state: StudioSession.ChannelsState
        var channels: [StudioChannel]
        var channel: String?
        var language: AppLanguage
        var theme: FanousThemeID
    }

    /// When a new round of readings starts.
    private struct Round: Equatable {
        var isOpen: Bool
        var account: String?
        var channel: String?
    }

    private var context: Context {
        Context(
            phase: session.phase, account: session.account?.id, state: session.channelsState, channels: session.channels,
            channel: session.channel?.id, language: l10n.language, theme: theme.id)
    }

    /// On iPhone and iPad: on the screen. On the Mac: running, whatever is in front of it.
    private var isOpen: Bool {
        guard session.channelsState == .loaded else { return false }
        #if os(macOS)
            return true
        #else
            return scenePhase == .active
        #endif
    }

    func body(content: Content) -> some View {
        content
            .onChange(of: context, initial: true) { _, now in updater?.update(language: now.language, themeID: now.theme.rawValue)
            }
            .onChange(of: Round(isOpen: isOpen, account: session.account?.id, channel: session.channel?.id), initial: true) {
                _, now in
                updater?.follow(isOpen: now.isOpen)
            }
            .onChange(of: scenePhase) { _, phase in
                if phase == .background { updater?.left() }
            }
    }
}
