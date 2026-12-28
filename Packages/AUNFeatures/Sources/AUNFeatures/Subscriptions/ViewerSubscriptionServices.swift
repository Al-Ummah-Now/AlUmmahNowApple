import AUNCoreBridge
import SwiftUI

/// What the pages about subscriptions read, wherever they are opened from. Each shell sets it.
struct ViewerSubscriptionServices {
    var feed: (any SubscriptionFeedServing)?
    var catalog: (any ViewerCollectionsServing)?

    init() {}

    @MainActor init(_ core: CoreBridge) {
        feed = core.subscriptions
        catalog = core.catalog as? any ViewerCollectionsServing
    }
}

extension EnvironmentValues {
    @Entry var viewerSubscriptions = ViewerSubscriptionServices()
}
