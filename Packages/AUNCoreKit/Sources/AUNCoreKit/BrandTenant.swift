import AUNCoreBridge
import AunCore
import Foundation

extension Tenant {
    /// The brand an app environment belongs to, with that environment's hosts. Core keeps Al Ummah Now's (`default`)
    /// files and keys where they always were and puts another brand's under `aun-tenants/<id>/`.
    convenience init(environment: AppEnvironment) throws {
        func origin(_ url: URL) -> String {
            url.absoluteString.hasSuffix("/") ? String(url.absoluteString.dropLast()) : url.absoluteString
        }
        try self.init(
            config: TenantConfig(
                id: environment.brand.id, auth: origin(environment.authIssuer), api: origin(environment.apiBaseURL),
                adminApi: origin(environment.adminAPIBaseURL), web: environment.site.hosts.web,
                shortLinks: environment.site.hosts.shortLinks, zones: environment.brand.zones))
    }
}
