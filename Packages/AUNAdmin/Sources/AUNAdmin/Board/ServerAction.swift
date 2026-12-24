import AUNCoreBridge
import AUNDesign
import Foundation
import Observation

/// Something a person asks the server to do. One at a time; nothing on the screen changes until the server has taken it,
/// and what it refuses says why beside what it was about.
@MainActor @Observable
final class ServerAction {
    struct Refusal: Equatable {
        /// What it was about.
        let id: String
        /// A key of the strings.
        let key: String
    }

    /// What is on its way.
    private(set) var sending: String?
    private(set) var refusal: Refusal?
    /// Asks for a new sign-in; true when it was given.
    @ObservationIgnored var signInAgain: () async -> Bool = { false }
    @ObservationIgnored var isOffline: () -> Bool = { false }
    @ObservationIgnored private let onFailure: (AdminFailure) -> Void

    init(onFailure: @escaping (AdminFailure) -> Void) { self.onFailure = onFailure }

    func forgetRefusal() { refusal = nil }

    /// What the server answered, or nil when it did not take it. `readAgain` runs when the thing may have changed meanwhile,
    /// so that the page shows it as it is now.
    func run<Answer: Sendable>(
        _ id: String, readAgain: () async -> Void = {}, _ work: @Sendable () async throws -> Answer
    ) async -> Answer? {
        guard sending == nil else { return nil }
        refusal = nil
        guard !isOffline() else {
            refusal = Refusal(id: id, key: "admin.refused.offline")
            return nil
        }
        sending = id
        defer { sending = nil }
        do {
            do {
                return try await work()
            } catch ReviewError.stepUpRequired {
                guard await signInAgain() else { throw ReviewError.stepUpRequired }
                return try await work()
            }
        } catch {
            await refuse(id, error, readAgain)
            return nil
        }
    }

    private func refuse(_ id: String, _ error: any Error, _ readAgain: () async -> Void) async {
        let refusal = error as? AdminRefusal
        let failure = AdminFailure(error)
        let name =
            switch error {
            case is AdminRefusal: refusal?.code ?? "failed"
            case ReviewError.stepUpRequired: "signIn"
            case CoreError.notFound: "gone"
            // The server may have taken it although nothing came back.
            case CoreError.offline: "unconfirmed"
            default: failure == .forbidden ? "forbidden" : "failed"
            }
        AUNLog.admin.error("An action was refused: \(name, privacy: .public)")
        self.refusal = Refusal(id: id, key: "admin.refused.\(name)")
        if failure == .signedOut { onFailure(failure) }
        if refusal?.itemHasChanged == true || failure == .offline || failure == .missing { await readAgain() }
    }
}
