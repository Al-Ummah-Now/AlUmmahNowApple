import AUNCoreBridge
import AUNDesign
import SwiftUI

/// Support and legal links shared by the Studio Accounts sheet and the Identity menu.
struct StudioSupportLinksSection: View {
    @Environment(\.l10n) private var l10n
    let environment: AppEnvironment
    let idPrefix: String

    var body: some View {
        ForEach(StudioSupportLink.all(environment, l10n)) { link in
            Link(destination: link.url) { Label(link.title, systemImage: link.symbol) }
                .accessibilityIdentifier("\(idPrefix)-\(link.id)")
        }
    }
}

/// The same links as rows of the identity menu.
struct StudioSupportLinksMenuItems: View {
    @Environment(\.l10n) private var l10n
    let environment: AppEnvironment

    var body: some View {
        ForEach(StudioSupportLink.all(environment, l10n)) { link in
            FanousMenuLink(link.title, symbol: link.symbol, destination: link.url)
                .accessibilityIdentifier("identity-\(link.id)")
        }
    }
}

private struct StudioSupportLink: Identifiable {
    let id: String
    let title: String
    let symbol: String
    let url: URL

    static func all(_ environment: AppEnvironment, _ l10n: L10n) -> [Self] {
        let language = l10n.language.rawValue
        return [
            Self(
                id: "help", title: l10n("common.help"), symbol: "questionmark.circle",
                url: AUNSupportLinks.help(language: language, environment: environment)),
            Self(
                id: "contact", title: l10n("common.contact"), symbol: "envelope",
                url: AUNSupportLinks.contact(language: language, environment: environment)),
            Self(
                id: "privacy", title: l10n("common.privacyPolicy"), symbol: "hand.raised",
                url: AUNSupportLinks.privacy(language: language, environment: environment)),
            Self(
                id: "terms", title: l10n("common.termsOfService"), symbol: "doc.text",
                url: AUNSupportLinks.terms(language: language, environment: environment)),
        ]
    }
}
