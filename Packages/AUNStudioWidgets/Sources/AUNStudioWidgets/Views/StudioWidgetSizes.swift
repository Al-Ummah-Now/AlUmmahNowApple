import AUNWidgetParts

extension StudioWidgetKind {
    /// The sizes of the spec, plus the Lock Screen for the widgets with one number to show there.
    public var sizes: [WidgetSize] {
        switch self {
        case .overview: [.small, .medium, .large]
        case .views: [.small, .medium, .large, .circular, .rectangular, .inline]
        case .subscribers, .watchTime, .live: [.small, .medium, .circular, .rectangular, .inline]
        case .latest, .topVideos, .audience: [.medium, .large]
        }
    }
}
