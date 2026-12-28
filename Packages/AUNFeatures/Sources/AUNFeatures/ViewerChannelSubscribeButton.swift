import AUNAccount
import AUNCoreBridge
import AUNDesign
import SwiftUI

struct ViewerSubscriptionSession: Sendable {
    var generation = 0
    var viewerID: String?
    var loading = false
    var requestSignIn: (@MainActor @Sendable () -> Void)?
}

extension ViewerSubscriptionSession {
    @MainActor
    init(_ session: ViewerSession, requestSignIn: (@MainActor @Sendable () -> Void)? = nil) {
        self.init(
            generation: session.generation, viewerID: session.isSignedIn ? session.account?.id : nil,
            loading: session.phase == .loading, requestSignIn: requestSignIn)
    }

    @MainActor
    func canSubscribe(to id: String?, ownerID: String? = nil) -> Bool {
        !loading && ViewerOwnershipStore.shared.canSubscribe(to: id, viewerID: viewerID, ownerID: ownerID)
    }
}

extension EnvironmentValues {
    @Entry var viewerSubscriptionSession = ViewerSubscriptionSession()
}

struct ViewerChannelSubscribeButton: View {
    @Environment(\.l10n) private var l10n
    @Environment(\.viewerSubscriptionSession) private var session
    @State private var status: ViewerChannelSubscription?
    @State private var busy = true
    @State private var failed = false
    @State private var signInRequired = false

    let id: String
    let profile: ViewerChannelProfile
    let service: any ViewerCollectionsServing
    let showsCount: Bool
    /// The subscriber count each time the server reports it, for a page that shows the count itself.
    var onCount: ((Int) -> Void)?

    var body: some View {
        Group {
            if showsCount {
                #if os(tvOS)
                    // Beside the count, under the channel's name and handle, not across the screen from them.
                    HStack(spacing: 32) {
                        subscriberCount
                        subscriptionAction
                    }
                #else
                    countAndAction
                #endif
            } else {
                subscriptionAction
            }
        }
        .task(id: session.generation) {
            busy = true
            defer { busy = false }
            status = try? await service.channelSubscription(id: id)
        }
        .onChange(of: status?.subscriberCount) { _, count in
            if let count { onCount?(count) }
        }
        .fanousAlert(l10n("viewer.channel.subscriptionError"), isPresented: $failed) {
            Button(l10n("common.cancel"), role: .cancel) {}
        }
        .fanousAlert(l10n("viewer.channel.subscriptionSignIn"), isPresented: $signInRequired) {
            Button(l10n("common.cancel"), role: .cancel) {}
        }
    }

    private var countAndAction: some View {
        ViewThatFits(in: .horizontal) {
            HStack(spacing: 12) {
                subscriberCount
                Spacer(minLength: 12)
                subscriptionAction
            }
            VStack(alignment: .leading, spacing: 8) {
                subscriberCount
                subscriptionAction
            }
        }
    }

    @ViewBuilder private var subscriberCount: some View {
        if showsCount, let count = status?.subscriberCount ?? profile.subscribersCount {
            Text(DisplayFormat.subscribers(count, l10n))
                .foregroundStyle(Fanous.textMuted)
                .fixedSize(horizontal: true, vertical: false)
        }
    }

    @ViewBuilder private var subscriptionAction: some View {
        if session.canSubscribe(to: id, ownerID: profile.userId) {
            Button(l10n(status?.isSubscribed == true ? "viewer.channel.unsubscribe" : "viewer.channel.subscribe")) {
                Task { await toggle() }
            }
            .buttonStyle(FanousButtonStyle(.primary, size: .tenFoot))
            .disabled(busy)
        }
    }

    @MainActor private func toggle() async {
        guard !busy else { return }
        busy = true
        defer { busy = false }
        do {
            let current: ViewerChannelSubscription
            if let status {
                current = status
            } else {
                current = try await service.channelSubscription(id: id)
            }
            status = try await SubscriptionChanges.shared.changing(id, to: !current.isSubscribed) {
                try await service.setChannelSubscription(id: id, subscribed: !current.isSubscribed)
            }
        } catch CoreError.signInRequired {
            if let requestSignIn = session.requestSignIn {
                requestSignIn()
            } else {
                signInRequired = true
            }
        } catch {
            status = (try? await service.channelSubscription(id: id)) ?? status
            failed = true
        }
    }
}
