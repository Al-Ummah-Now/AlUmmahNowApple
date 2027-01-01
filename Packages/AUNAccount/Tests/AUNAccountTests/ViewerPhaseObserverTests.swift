import AUNCoreBridge
import Foundation
import Observation
import Testing

@testable import AUNAccount

/// SwiftUI can read a screen's state again the moment it is told of a change. An observer that reads then must get the new
/// value: nothing tells it a second time, and the screen kept its old state for good.
@MainActor
struct ViewerPhaseObserverTests {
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

    @Test func anObserverReadsTheNewStateWhenItIsTold() async {
        let session = ViewerSession(
            services: .fixtures(signedIn: true), authenticator: FixtureWebAuthenticator())
        let phase = Reader { session.phase }
        let generation = Reader { session.generation }
        await session.start()
        #expect(phase.read == [.signedIn])
        #expect(generation.read == [1])
        await session.signOut()
        #expect(phase.read == [.signedIn, .signedOut])
        #expect(generation.read == [1, 2])
    }
}
