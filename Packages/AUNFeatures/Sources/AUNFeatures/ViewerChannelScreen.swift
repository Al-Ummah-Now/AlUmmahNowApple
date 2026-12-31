import AUNCoreBridge
import SwiftUI

/// A channel's page opened by id: from the watch page's channel row, a post, or a channel link.
struct ViewerChannelScreen: View {
    let id: String
    /// Opens on the Posts tab.
    var posts = false
    let core: CoreBridge
    let openVideo: (String) -> Void

    var body: some View {
        if let service = core.catalog as? any ViewerCollectionsServing {
            ViewerCollectionView(
                id: id, title: "", playlist: false, tab: posts ? "posts" : "home", service: service, openVideo: openVideo)
        }
    }
}
