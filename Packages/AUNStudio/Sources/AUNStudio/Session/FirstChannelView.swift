import AUNDesign
import SwiftUI

/// Shared by Dashboard, channel-specific sections, All channels and Upload.
struct FirstChannelView: View {
    @Environment(\.l10n) private var l10n
    let session: StudioSession

    var body: some View {
        GeometryReader { bounds in
            ScrollViewReader { scroll in
                ScrollView {
                    VStack(spacing: FanousScale.spacingLg) {
                        // Creating a channel ends the page.
                        if asksName { invitations }
                        page
                        if !asksName { invitations }
                    }
                    .padding(FanousScale.spacingLg)
                    .frame(maxWidth: .infinity, minHeight: bounds.size.height)
                }
                .scrollDismissesKeyboard(.interactively)
                // The keyboard leaves less room: the name and Create stay above it.
                .onChange(of: bounds.size.height) { before, now in
                    if now < before { withAnimation { scroll.scrollTo(FirstChannelCard.createID, anchor: .bottom) } }
                }
            }
        }
        .fanousPage()
    }

    private var asksName: Bool {
        session.channelsState == .loaded && session.firstChannel?.step == .form
    }

    private var invitations: some View { FirstInvitations(session: session).frame(maxWidth: 520) }

    @ViewBuilder private var page: some View {
        if session.channelsState == .failed {
            retry(session.channelReadError ?? "common.error.load") { Task { await session.loadChannels() } }
        } else if session.channelsState == .loaded, let model = session.firstChannel {
            switch model.step {
            case .loading: ThemeLoader()
            case .failed(let key): retry(key) { Task { await model.refresh(session) } }
            default:
                if model.askingTerms, let gate = session.creatorTerms.gate {
                    VStack {
                        CreatorTermsGateView(
                            session: session, gate: gate, bodyKey: "studio.first.termsBody", titleKey: "studio.first.termsTitle",
                            onAccepted: { await model.submit(session, agreed: true) })
                        Button(l10n("common.cancel")) { model.cancelTerms(session) }
                            .buttonStyle(FanousButtonStyle(.ghost)).disabled(gate.saving)
                    }
                } else {
                    FirstChannelCard(session: session, model: model)
                        .accessibilityElement(children: .contain)
                        .accessibilityIdentifier("no-channels")
                }
            }
        } else {
            ThemeLoader()
        }
    }

    private func retry(_ key: String, action: @escaping () -> Void) -> some View {
        VStack(spacing: FanousScale.spacingLg) {
            Text(l10n(key)).fanousFont(.body).foregroundStyle(Fanous.textPrimary).multilineTextAlignment(.center)
            Button(l10n("common.retry"), action: action).buttonStyle(FanousButtonStyle(.primary))
                .accessibilityIdentifier("retry")
        }
        .padding(FanousScale.spacingXl)
        .frame(maxWidth: 420)
        .fanousMaterial(.raised) { .rounded($0.xl) }
    }
}

private struct FirstChannelCard: View {
    static let createID = "first-channel-create"

    @Environment(\.l10n) private var l10n
    @FocusState private var editing: Bool
    /// One width for the list's icons, so its lines start together.
    @ScaledMetric(relativeTo: .body) private var iconWidth: CGFloat = 28
    let session: StudioSession
    let model: FirstChannelModel

    var body: some View {
        VStack(alignment: .leading, spacing: FanousScale.spacingMd) {
            switch model.step {
            case .form:
                heading("studio.first.title", "studio.first.body")
                uses
                refresh
                Divider().overlay(Fanous.divider)
                form
            case .invitation, .unavailable:
                if model.step == .invitation {
                    heading("studio.first.invitationTitle", "studio.first.unavailableBody")
                } else {
                    heading("studio.first.unavailableTitle", "studio.first.unavailableBody")
                }
                Text(l10n("studio.first.member")).accessibilityIdentifier("first-channel-member")
                uses
            case .suspended: heading("studio.first.suspendedTitle", "studio.first.suspendedBody")
            case .deletion: heading("studio.first.deletionTitle", "studio.first.deletionBody")
            case .loading, .failed: EmptyView()
            }
            if model.step != .form {
                feedback
                Divider().overlay(Fanous.divider)
                refresh
            }
        }
        .fanousFont(.body).foregroundStyle(Fanous.textSecondary)
        .fixedSize(horizontal: false, vertical: true)
        .padding(FanousScale.spacingXl)
        .frame(maxWidth: 520, alignment: .leading)
        .fanousMaterial(.card) { .rounded($0.xl) }
    }

    private var refresh: some View {
        Button {
            editing = false
            Task { await model.refresh(session) }
        } label: {
            Label(l10n(model.refreshing ? "studio.first.refreshing" : "studio.first.refresh"), systemImage: "arrow.clockwise")
                .frame(maxWidth: .infinity)
        }
        .buttonStyle(FanousButtonStyle(.ghost))
        .disabled(model.creating || model.refreshing)
        .accessibilityIdentifier("first-channel-refresh")
    }

    @ViewBuilder private func heading(_ title: String, _ body: String) -> some View {
        Text(l10n(title)).fanousFont(.headline).foregroundStyle(Fanous.textPrimary).accessibilityAddTraits(.isHeader)
        Text(l10n(body))
    }

    private var action: String {
        if model.creating { return "studio.first.creating" }
        switch model.message {
        case "studio.first.termsRequired": return "studio.first.reviewTerms"
        case "studio.first.noProfile": return "studio.first.createProfile"
        case "studio.first.failed", "studio.error.offline": return "common.retry"
        default: return "studio.first.create"
        }
    }

    @ViewBuilder private var form: some View {
        VStack(alignment: .leading, spacing: FanousScale.spacingXs) {
            Text(l10n("studio.first.name")).fanousFont(.label).accessibilityHidden(true)
            TextField(
                l10n("studio.first.name"), text: Binding(get: { model.name }, set: model.rename), prompt: Text(verbatim: "")
            )
            .textFieldStyle(.plain).fanousFieldFont(.body).foregroundStyle(Fanous.part(\.formInputText))
            .autocorrectionDisabled().fanousFieldAlignment().focused($editing)
            .submitLabel(.done).onSubmit { editing = false }
            .fanousFieldBox()
            .disabled(model.creating)
            .accessibilityIdentifier("first-channel-name")
            feedback
        }
        Button {
            editing = false
            Task { await model.submit(session) }
        } label: {
            Text(l10n(action)).frame(maxWidth: .infinity)
        }
        .buttonStyle(FanousButtonStyle(.primary, textRole: .body))
        .disabled(!model.canSubmit || session.accountBusy)
        .accessibilityIdentifier(Self.createID)
        .id(Self.createID)
    }

    @ViewBuilder private var feedback: some View {
        if let key = model.message {
            Text(l10n(key)).fanousFont(.body).foregroundStyle(Fanous.errorText)
                .accessibilityIdentifier("first-channel-error")
                .onChange(of: key, initial: true) { _, key in AccessibilityNotification.Announcement(l10n(key)).post() }
        } else if model.unchanged {
            Text(l10n("studio.first.unchanged"))
                .onAppear { AccessibilityNotification.Announcement(l10n("studio.first.unchanged")).post() }
        }
    }

    private var uses: some View {
        VStack(alignment: .leading, spacing: FanousScale.spacingSm) {
            Text(l10n("studio.first.uses")).fanousFont(.label).foregroundStyle(Fanous.textPrimary)
                .accessibilityAddTraits(.isHeader)
            if model.step != .form || session.creator?.canUpload == true {
                use("studio.first.upload", "icloud.and.arrow.up.fill")
            }
            use("studio.first.edit", "pencil")
            use("studio.first.views", "chart.line.uptrend.xyaxis")
        }
    }

    private func use(_ key: String, _ icon: String) -> some View {
        Label {
            Text(l10n(key))
        } icon: {
            Image(systemName: icon).foregroundStyle(Fanous.accent).frame(width: iconWidth).accessibilityHidden(true)
        }
    }
}
