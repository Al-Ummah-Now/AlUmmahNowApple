import Testing

@testable import AUNCoreBridge

struct ViewerDuplicateAccessTests {
    @Test func guestHasNoDuplicateEntryAndMakesNoLibraryRequests() async throws {
        let routes = LibraryProbe()
        var core = CoreBridge.fixtures(signedIn: false, duplicateLibraryEnabled: true)
        core.duplicateLibrary = routes
        let collections = try await core.loadDuplicateLibrary()
        #expect(collections.isEmpty)
        #expect(await routes.requests == 0)
    }

    @Test func signedInViewerLoadsEligibleCollections() async throws {
        let routes = LibraryProbe()
        var core = CoreBridge.fixtures(signedIn: true, duplicateLibraryEnabled: true)
        core.duplicateLibrary = routes
        let collections = try await core.loadDuplicateLibrary()
        #expect(collections.map(\.id) == [.watchLater])
        #expect(await routes.requests == 1)
    }

    private actor LibraryProbe: ViewerDuplicateLibraryServicing {
        private(set) var requests = 0

        func collections() async throws -> [DuplicateLibraryCollection] {
            requests += 1
            return [DuplicateLibraryCollection(id: .watchLater, title: nil)]
        }
    }
}
