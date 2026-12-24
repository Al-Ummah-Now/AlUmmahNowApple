import AUNCoreBridge
import AUNDesign
import Foundation
import Observation
import SwiftUI

/// Why something could not be read or done.
enum AdminFailure: Equatable {
    case offline, forbidden, signedOut, passkey, missing, off, server

    init(_ error: any Error) {
        switch error {
        case CoreError.offline: self = .offline
        case CoreError.forbidden, ReviewError.notStaff: self = .forbidden
        case CoreError.signInRequired: self = .signedOut
        case CoreError.notFound: self = .missing
        case CoreError.featureOff: self = .off
        case ReviewError.passkeyRequired: self = .passkey
        case let refusal as AdminRefusal where refusal.code == "passkey_required": self = .passkey
        case let refusal as AdminRefusal where refusal.itemHasChanged: self = .missing
        default: self = .server
        }
    }

    var name: String {
        switch self {
        case .offline: "offline"
        case .forbidden: "forbidden"
        case .off: "off"
        // The session closes the app on its own; until it has, the page says that loading failed.
        case .signedOut, .passkey, .missing, .server: "failed"
        }
    }

    var icon: String {
        switch self {
        case .offline: "wifi.slash"
        case .forbidden: "lock"
        case .off: "power"
        case .signedOut, .passkey, .missing, .server: "exclamationmark.arrow.triangle.2.circlepath"
        }
    }
}

/// Something read from the server: the last good answer stays while it is read again or when that fails.
@MainActor @Observable
final class Fetched<Value: Sendable> {
    private(set) var value: Value?
    private(set) var failure: AdminFailure?
    private(set) var isLoading = false
    private(set) var readAt: Date?
    /// Told about every failure, for the session to close when the sign-in is over.
    @ObservationIgnored var onFailure: (AdminFailure) -> Void = { _ in }
    @ObservationIgnored private var asked = 0

    /// The newest call wins: an answer that comes after a later question is dropped. Without `keepsOld` the last answer goes
    /// away when this one fails, because it is about something else.
    func load(keepsOld: Bool = true, _ read: @Sendable () async throws -> Value) async {
        asked += 1
        let mine = asked
        isLoading = true
        do {
            let value = try await read()
            guard mine == asked else { return }
            self.value = value
            failure = nil
            readAt = .now
        } catch {
            guard mine == asked else { return }
            // Leaving a page cancels its reading; that is not a failure to show.
            if !Task.isCancelled, !(error is CancellationError), (error as? URLError)?.code != .cancelled {
                let why = AdminFailure(error)
                AUNLog.admin.error("Reading failed: \(why.name, privacy: .public)")
                failure = why
                // What a person may no longer see goes away at once, and so does what has been switched off.
                if [.forbidden, .signedOut, .passkey, .off].contains(why) || !keepsOld { value = nil }
                onFailure(why)
            }
        }
        isLoading = false
    }

    /// Forgets the answer, and drops one that is on its way.
    func clear() {
        asked += 1
        value = nil
        failure = nil
        isLoading = false
        readAt = nil
    }

    func isOlder(than seconds: TimeInterval) -> Bool { readAt.map { -$0.timeIntervalSinceNow > seconds } ?? true }
}

/// The content once it is there; before that a wait or the reason there is none, and over old content a line saying so.
struct FetchedContent<Value: Sendable, Content: View>: View {
    let source: Fetched<Value>
    let retry: () async -> Void
    @ViewBuilder let content: (Value) -> Content

    var body: some View {
        if let value = source.value {
            if let failure = source.failure { StaleLine(failure: failure, readAt: source.readAt, retry: retry) }
            content(value)
        } else if let failure = source.failure {
            FailureCard(failure: failure, retry: retry)
        } else {
            LoadingCard()
        }
    }
}

struct LoadingCard: View {
    @Environment(\.l10n) private var l10n

    var body: some View {
        ProgressView().controlSize(.large).tint(Fanous.accent).frame(maxWidth: .infinity, minHeight: 220)
            .accessibilityLabel(l10n("common.loading")).accessibilityIdentifier("state-loading")
    }
}

struct FailureCard: View {
    @Environment(\.l10n) private var l10n
    let failure: AdminFailure
    let retry: () async -> Void

    var body: some View {
        NothingCard(
            icon: failure.icon, title: l10n("admin.state.\(failure.name)"), message: l10n("admin.state.\(failure.name).message"),
            actionTitle: l10n("common.retry")
        ) { Task { await retry() } }
        .accessibilityElement(children: .contain).accessibilityIdentifier("state-\(failure.name)")
    }
}

/// A part of the figures: its card, or why this account or this moment has none.
struct PartContent<Value: Sendable, Content: View>: View {
    @Environment(\.l10n) private var l10n
    let part: AdminPart<Value>
    @ViewBuilder let content: (Value) -> Content

    var body: some View {
        switch part {
        case .ok(let value): content(value)
        case .forbidden: nothing("lock", "forbidden")
        case .unavailable: nothing("chart.xyaxis.line", "unavailable")
        }
    }

    private func nothing(_ icon: String, _ name: String) -> some View {
        NothingCard(icon: icon, title: l10n("admin.state.\(name)"), message: l10n("admin.state.\(name).message"))
            .accessibilityElement(children: .contain).accessibilityIdentifier("state-\(name)")
    }
}

/// Above figures that could not be brought up to date.
private struct StaleLine: View {
    @Environment(\.l10n) private var l10n
    let failure: AdminFailure
    let readAt: Date?
    let retry: () async -> Void

    var body: some View {
        HStack(spacing: FanousScale.spacingSm) {
            Image(systemName: failure.icon).accessibilityHidden(true)
            Text(l10n("admin.state.old", readAt.map { Figures.time($0, l10n.language) } ?? ""))
                .frame(maxWidth: .infinity, alignment: .leading)
            Button(l10n("common.retry")) { Task { await retry() } }.buttonStyle(FanousButtonStyle(.secondary))
        }
        .fanousFont(.label).foregroundStyle(Fanous.textSecondary)
        .accessibilityElement(children: .contain).accessibilityIdentifier("state-old")
    }
}
