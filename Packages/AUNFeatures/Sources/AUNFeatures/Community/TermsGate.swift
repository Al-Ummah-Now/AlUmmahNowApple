#if os(iOS) || os(macOS)
    import AUNCoreBridge
    import AUNDesign
    import SwiftUI

    /// Before a viewer's first comment, reply, post comment or chat message: sign in if needed, then the community
    /// guidelines once per account and version (App Store 1.2). Each writing surface owns one, so the sheet always opens
    /// over the screen that asked.
    @MainActor @Observable
    final class TermsGate {
        var isAsking = false
        @ObservationIgnored private var waiting: CheckedContinuation<Bool, Never>?
        @ObservationIgnored private var accepted = false

        /// True when the viewer may write now; false when they cancelled the sign-in or the guidelines.
        func allow(_ actions: ViewerActions) async -> Bool {
            guard await actions.ensureSignedIn() else { return false }
            if actions.hasAcceptedTerms { return true }
            waiting?.resume(returning: false)
            return await withCheckedContinuation { continuation in
                waiting = continuation
                accepted = false
                isAsking = true
            }
        }

        func answer(_ accepted: Bool, actions: ViewerActions) {
            if accepted { actions.acceptTerms() }
            self.accepted = accepted
            isAsking = false
        }

        /// The sheet is gone, so the caller may open its own, such as the reply editor. Swiped away is the same as Cancel.
        func dismissed() {
            waiting?.resume(returning: accepted)
            waiting = nil
        }
    }

    extension View {
        /// Shows the guidelines sheet while `gate` asks.
        func termsGate(_ gate: TermsGate, actions: ViewerActions?) -> some View {
            modifier(TermsGateModifier(gate: gate, actions: actions))
        }
    }

    private struct TermsGateModifier: ViewModifier {
        @Bindable var gate: TermsGate
        let actions: ViewerActions?

        func body(content: Content) -> some View {
            content.sheet(isPresented: $gate.isAsking, onDismiss: { gate.dismissed() }) {
                if let actions {
                    ViewerTermsSheet(environment: actions.environment) { accepted in
                        gate.answer(accepted, actions: actions)
                    }
                }
            }
        }
    }

    /// The community guidelines in short: what not to post, how to report and block, that what is written is filtered
    /// and reviewed, and where to read more or reach the team.
    struct ViewerTermsSheet: View {
        @Environment(\.l10n) private var l10n
        let environment: AppEnvironment
        let answer: (Bool) -> Void

        private let points: [(icon: String, key: String)] = [
            ("hand.raised", "viewer.terms.respect"),
            ("flag", "viewer.terms.report"),
            ("person.crop.circle.badge.xmark", "viewer.terms.block"),
            ("checkmark.shield", "viewer.terms.review"),
        ]

        var body: some View {
            NavigationStack {
                ScrollView {
                    VStack(alignment: .leading, spacing: FanousScale.spacingLg) {
                        Text(l10n("viewer.terms.intro")).fanousFont(.body).foregroundStyle(Fanous.textSecondary)
                            .fixedSize(horizontal: false, vertical: true)
                        ForEach(points, id: \.key) { point in
                            HStack(alignment: .top, spacing: FanousScale.spacingMd) {
                                Image(systemName: point.icon).font(.title3).foregroundStyle(Fanous.accent)
                                    .frame(width: 28)
                                    .accessibilityHidden(true)
                                Text(l10n(point.key)).fanousFont(.body).foregroundStyle(Fanous.textPrimary)
                                    .fixedSize(horizontal: false, vertical: true)
                                    .frame(maxWidth: .infinity, alignment: .leading)
                            }
                            .accessibilityElement(children: .combine)
                            .accessibilityIdentifier("terms-\(point.key.split(separator: ".").last ?? "")")
                        }
                        VStack(alignment: .leading, spacing: FanousScale.spacingSm) {
                            Link(
                                destination: AUNSupportLinks.communityGuidelines(
                                    language: l10n.language.rawValue, environment: environment)
                            ) {
                                Label(l10n("viewer.terms.readGuidelines"), systemImage: "doc.text")
                            }
                            .accessibilityIdentifier("terms-guidelines-link")
                            Link(
                                destination: AUNSupportLinks.contact(
                                    language: l10n.language.rawValue, environment: environment)
                            ) {
                                Label(l10n("viewer.terms.contact"), systemImage: "envelope")
                            }
                            .accessibilityIdentifier("terms-contact-link")
                        }
                        .fanousFont(.body)
                        .foregroundStyle(Fanous.link)
                        VStack(spacing: FanousScale.spacingSm) {
                            Button {
                                answer(true)
                            } label: {
                                Text(l10n("viewer.terms.accept")).frame(maxWidth: .infinity)
                            }
                            .buttonStyle(FanousButtonStyle(.primary))
                            .accessibilityIdentifier("terms-accept")
                            Button {
                                answer(false)
                            } label: {
                                Text(l10n("common.cancel")).frame(maxWidth: .infinity)
                            }
                            .buttonStyle(FanousButtonStyle(.secondary))
                            .accessibilityIdentifier("terms-cancel")
                        }
                        .padding(.top, FanousScale.spacingSm)
                    }
                    .padding(FanousScale.spacingXl)
                    .frame(maxWidth: 560)
                    .frame(maxWidth: .infinity)
                }
                .fanousPage()
                .navigationTitle(l10n("viewer.terms.title"))
                #if os(iOS)
                    .navigationBarTitleDisplayMode(.inline)
                #endif
            }
            .accessibilityIdentifier("terms-sheet")
            .environment(\.layoutDirection, l10n.language.isRTL ? .rightToLeft : .leftToRight)
            #if os(iOS)
                .presentationDetents([.large])
                .presentationBackground { FanousSurfaceKind(kind: .page, shape: .rect) }
            #else
                .frame(minWidth: 460, minHeight: 520)
            #endif
        }
    }
#endif
