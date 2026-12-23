import Foundation

/// Where a channel's views in a range came from (`traffic` of `GET /api/analytics/channels/:id`). The server counts small
/// groups together as `other`, so no row here can point at a single viewer.
public struct AudienceStats: Hashable, Sendable, Decodable {
    /// The server's name for the groups it folds together.
    public static let otherKey = "other"

    /// One named group and its views.
    public struct Row: Hashable, Sendable, Codable, Identifiable {
        public var key: String
        public var views: Int
        /// The group's part of every view in the range, 0–1.
        public var share: Double
        public var id: String { key }

        public init(key: String, views: Int, share: Double) {
            self.key = key
            self.views = views
            self.share = share
        }
    }

    public var totalViews: Int
    /// Views per ISO country code.
    public var countries: [String: Int]
    /// Views per device class: phone, tablet, desktop, tv.
    public var devices: [String: Int]

    public init(totalViews: Int, countries: [String: Int] = [:], devices: [String: Int] = [:]) {
        self.totalViews = totalViews
        self.countries = countries
        self.devices = devices
    }

    private enum CodingKeys: String, CodingKey { case totalViews, countries, devices }

    public init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        func counts(_ key: CodingKeys) -> [String: Int] {
            ((try? c.decodeIfPresent([String: Double].self, forKey: key)) ?? [:]).mapValues { Int($0) }
        }
        totalViews = Int(try c.decodeIfPresent(Double.self, forKey: .totalViews) ?? 0)
        countries = counts(.countries)
        devices = counts(.devices)
    }

    /// The groups by views, the same rows as the web Studio's (`originRows`): named groups first, at most `limit` of them,
    /// and everything else in one `other` row at the end.
    public static func rows(_ counts: [String: Int], totalViews: Int, limit: Int) -> [Row] {
        guard totalViews > 0 else { return [] }
        let named = counts.filter { $0.key != otherKey && $0.value > 0 }
            .sorted { ($1.value, $0.key) < ($0.value, $1.key) }
        let rest = named.dropFirst(limit).reduce(counts[otherKey] ?? 0) { $0 + $1.value }
        let kept = named.prefix(limit).map { ($0.key, $0.value) } + (rest > 0 ? [(otherKey, rest)] : [])
        return kept.map { Row(key: $0.0, views: $0.1, share: Double($0.1) / Double(totalViews)) }
    }
}
