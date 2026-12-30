// Profile creation prompt runs on iPhone, iPad and Mac; Apple TV has no sign-in in the app.
#if !os(tvOS)
    import AUNCoreBridge
    import AUNDesign
    import SwiftUI

    /// Shown after sign-in (or launch while signed in) only when `GET /api/profile` answers `404`.
    /// Only Display name is required; submits `POST /api/profiles` with `{ displayName, timezone }`.
    public struct CreateProfileSheet: View {
        @Environment(\.l10n) private var l10n
        @Bindable private var gate: VideosProfileGate
        @FocusState private var nameFocused: Bool
        @ScaledMetric(relativeTo: .title2) private var titleSize: CGFloat = 20
        @ScaledMetric(relativeTo: .body) private var bodySize: CGFloat = 15
        @ScaledMetric(relativeTo: .subheadline) private var labelSize: CGFloat = 14

        private let account: StudioAccount
        private let onCreated: (_ accountID: String, _ displayName: String) async -> Void
        private let onSignOut: (() async -> Void)?

        public init(
            account: StudioAccount,
            gate: VideosProfileGate,
            onCreated: @escaping (_ accountID: String, _ displayName: String) async -> Void = { _, _ in },
            onSignOut: (() async -> Void)? = nil
        ) {
            self.account = account
            self.gate = gate
            self.onCreated = onCreated
            self.onSignOut = onSignOut
        }

        public var body: some View {
            ScrollView {
                VStack(spacing: FanousScale.spacingLg) {
                    heading
                    displayNameField
                    errorView
                    actions
                }
                .padding(FanousScale.spacingXl)
                .frame(maxWidth: 440)
                .frame(maxWidth: .infinity)
            }
            .scrollBounceBehavior(.basedOnSize)
            .interactiveDismissDisabled(true)
            .onAppear { nameFocused = true }
            .fanousPage()
            .environment(\.layoutDirection, l10n.language.isRTL ? .rightToLeft : .leftToRight)
            #if os(iOS)
                .presentationDetents([.medium, .large])
                .presentationBackground { FanousSurfaceKind(kind: .page, shape: .rect) }
            #elseif os(macOS)
                .frame(width: 440)
                .fixedSize(horizontal: false, vertical: true)
            #endif
        }

        private var heading: some View {
            VStack(spacing: FanousScale.spacingSm) {
                Image(systemName: "person.crop.circle.badge.plus")
                    .font(.largeTitle)
                    .foregroundStyle(Fanous.accent)
                    .accessibilityHidden(true)
                Text(l10n("profile.create.title"))
                    .font(.system(size: titleSize, weight: .bold))
                    .foregroundStyle(Fanous.textPrimary)
                    .multilineTextAlignment(.center)
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityAddTraits(.isHeader)
                    .accessibilityIdentifier("create-profile-title")
                Text(l10n("profile.create.subtitle"))
                    .font(.system(size: bodySize))
                    .foregroundStyle(Fanous.textSecondary)
                    .multilineTextAlignment(.center)
                    .fixedSize(horizontal: false, vertical: true)
                if let email = account.email?.trimmingCharacters(in: .whitespacesAndNewlines), !email.isEmpty {
                    OneLineAddress(email)
                        .font(.system(size: labelSize))
                        .foregroundStyle(Fanous.textSecondary)
                        .accessibilityIdentifier("create-profile-email")
                }
            }
        }

        private var displayNameField: some View {
            let label = l10n("profile.create.displayNameLabel")
            return VStack(alignment: .leading, spacing: FanousScale.spacingXs) {
                Text(label)
                    .font(.system(size: labelSize, weight: .semibold))
                    .foregroundStyle(Fanous.textPrimary)
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityHidden(true)
                TextField(
                    "",
                    text: $gate.displayName,
                    prompt: fanousPrompt(l10n("profile.create.displayNamePlaceholder"))
                )
                .textFieldStyle(.plain)
                .fanousFieldFont(.body)
                .foregroundStyle(Fanous.part(\.formInputText))
                .fanousFieldAlignment()
                #if os(iOS)
                    .textContentType(.name)
                    .submitLabel(.done)
                #endif
                .focused($nameFocused)
                .disabled(gate.isSubmitting)
                .onSubmit { submit() }
                .fanousFieldBox()
                .accessibilityLabel(label)
                .accessibilityIdentifier("create-profile-display-name")
                Text(l10n("profile.create.displayNameHint"))
                    .font(.caption)
                    .foregroundStyle(Fanous.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }

        @ViewBuilder private var errorView: some View {
            if let key = gate.errorKey {
                Text(l10n(key))
                    .font(.system(size: labelSize, weight: .medium))
                    .foregroundStyle(Fanous.errorText)
                    .multilineTextAlignment(.center)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(FanousScale.spacingMd)
                    .frame(maxWidth: .infinity)
                    .fanousMaterial(.card) { .rounded($0.md) }
                    .accessibilityIdentifier("create-profile-error")
                    .onAppear { AccessibilityNotification.Announcement(l10n(key)).post() }
                    .onChange(of: key) { _, newKey in AccessibilityNotification.Announcement(l10n(newKey)).post() }
            }
        }

        private var actions: some View {
            VStack(spacing: FanousScale.spacingSm) {
                if let onSignOut {
                    Button {
                        Task { await onSignOut() }
                    } label: {
                        Text(l10n("studio.account.signOut"))
                            .font(.system(size: labelSize, weight: .medium))
                    }
                    .buttonStyle(FanousButtonStyle(.ghost))
                    .disabled(gate.isSubmitting)
                    .accessibilityIdentifier("create-profile-sign-out")
                }
                Button {
                    submit()
                } label: {
                    HStack(spacing: FanousScale.spacingSm) {
                        if gate.isSubmitting {
                            ProgressView()
                                .controlSize(.small)
                                .tint(Fanous.part(\.buttonPrimaryText))
                        }
                        Text(l10n(gate.isSubmitting ? "profile.create.submitting" : "profile.create.submit"))
                            .font(.system(size: labelSize, weight: .semibold))
                    }
                    .frame(maxWidth: .infinity)
                }
                .buttonStyle(FanousButtonStyle(.primary))
                .disabled(!gate.canSubmit)
                .keyboardShortcut(.defaultAction)
                .accessibilityIdentifier("create-profile-submit")
            }
        }

        private func submit() {
            Task {
                await gate.submit(onCreated: onCreated)
            }
        }
    }
#endif
