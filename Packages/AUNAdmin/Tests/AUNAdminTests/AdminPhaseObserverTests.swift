import AUNCoreBridge
import AUNStudio
import Foundation
import Observation
import Testing

@testable import AUNAdmin

/// SwiftUI can read a screen's state again the moment it is told of a change. An observer that reads then must get the new
/// value: nothing tells it a second time, and the screen kept its old state for good.
@MainActor
struct AdminPhaseObserverTests {
    /// Reads the value each time it is told of a change, as a view that is drawn at once.
    @MainActor private final class Reader<Value> {
        private(set) var read: [Value] = []
        private let value: @MainActor () -> Value

        init(_ value: @escaping @MainActor () -> Value) {
            self.value = value
            watch()
        }

        private func watch() {
            withObservationTracking {
                _ = value()
            } onChange: { [self] in
                MainActor.assumeIsolated {
                    read.append(value())
                    watch()
                }
            }
        }
    }

    @Test func anObserverReadsTheNewPhaseWhenItIsTold() async {
        let review = FixtureReviewService(role: .reviewer)
        let account = StudioAccount(id: "fx-reviewer", displayName: "Fixture Reviewer")
        let session = AdminSession(
            services: AdminServices(
                accounts: FixtureAccountService(signedIn: [account]), review: review, push: review,
                passkeys: FixturePasskeyService(outcome: .success)),
            authenticator: FixtureWebAuthenticator(),
            passkeyAuthenticator: FixturePasskeyAuthenticator(outcome: .success), lock: FixtureDeviceUnlock(),
            installID: "install-test-1", network: NetworkMonitor(forcedOffline: false))
        let reader = Reader { session.phase }
        await session.start()
        await session.unlock(reason: "")
        #expect(reader.read == [.locked, .checking, .ready])
        await session.signOut()
        #expect(reader.read.last == .signedOut)
    }
}
