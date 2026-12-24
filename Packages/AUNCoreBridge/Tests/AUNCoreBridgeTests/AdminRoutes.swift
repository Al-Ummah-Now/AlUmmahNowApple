import Foundation
import Testing

@testable import AUNCoreBridge

/// The admin-api routes this app may call: a copy of `apps/admin-api/contracts/native-admin-routes.json` in AlUmmahNow, where a
/// test checks that the server has each one. ``StubURLProtocol`` refuses any other, so a new call needs its route there first.
enum AdminRoutes {
    private static let known: [String] = {
        guard let url = Bundle.module.url(forResource: "native-admin-routes", withExtension: "json"),
            let routes = try? JSONDecoder().decode([String: [String]].self, from: Data(contentsOf: url))
        else { return [] }
        return routes["apple"] ?? []
    }()

    static func has(_ method: String, _ path: String) -> Bool {
        let asked = path.split(separator: "/", omittingEmptySubsequences: false)
        return known.contains { route in
            guard route.hasPrefix(method + " ") else { return false }
            let steps = route.dropFirst(method.count + 1).split(separator: "/", omittingEmptySubsequences: false)
            return steps.count == asked.count && zip(steps, asked).allSatisfy { $0.hasPrefix(":") ? !$1.isEmpty : $0 == $1 }
        }
    }
}

struct AdminRoutesTests {
    @Test func aRouteTheServerDoesNotHaveIsNoRoute() {
        #expect(AdminRoutes.has("GET", "/api/review/r1"))
        #expect(AdminRoutes.has("POST", "/api/review/audit/capture"))
        #expect(!AdminRoutes.has("POST", "/api/review/audit/recording"))
        #expect(!AdminRoutes.has("DELETE", "/api/review/r1"))
        #expect(!AdminRoutes.has("GET", "/api/review/"))
    }
}
