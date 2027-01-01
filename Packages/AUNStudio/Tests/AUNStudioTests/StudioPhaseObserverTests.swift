import AUNCoreBridge
import Foundation
import Observation
import Testing

@testable import AUNStudio

/// SwiftUI can read a screen's state again the moment it is told of a change. An observer that reads then must get the new
/// value: nothing tells it a second time, and the screen kept its old state for good.
@MainActor
struct StudioPhaseObserverTests {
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

    @Test(arguments: [true, false]) func anObserverReadsTheNewPhaseWhenItIsTold(signedIn: Bool) async throws {
        let session = StudioSession(
            services: .fixtures(signedIn: signedIn), authenticator: FixtureWebAuthenticator(),
            defaults: try #require(UserDefaults(suiteName: "studio-phase-\(UUID().uuidString)")))
        let reader = Reader { session.phase }
        await session.start()
        #expect(reader.read == [signedIn ? .signedIn : .signedOut])
    }
}
