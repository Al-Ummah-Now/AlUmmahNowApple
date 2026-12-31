#if os(iOS) || os(macOS)
    import AUNCoreBridge
    import AUNDesign
    import Observation
    import SwiftUI

    /// Finds a post from its link, which carries the post's id alone: the server says which channel it is on, to those
    /// who may see it.
    @MainActor @Observable
    final class ViewerPostModel {
        enum Phase: Equatable { case loading, found(channelID: String), missing, failed }

        private(set) var phase = Phase.loading
        @ObservationIgnored private let id: String
        @ObservationIgnored private let actions: ViewerActions

        init(id: String, actions: ViewerActions) {
            self.id = id
            self.actions = actions
        }

        func load() async {
            if case .found = phase {} else { phase = .loading }
            do {
                phase = .found(channelID: try await actions.community.channelID(ofPost: id))
            } catch CoreError.cancelled {
                return
            } catch let error as CoreError where Self.isMissing(error) {
                phase = .missing
            } catch {
                phase = .failed
            }
        }

        /// Not there, not for this viewer, or community posts are off: the same answer, so nothing says which.
        nonisolated static func isMissing(_ error: CoreError) -> Bool {
            switch error {
            case .notFound, .forbidden, .signInRequired, .featureOff: true
            default: false
            }
        }
    }

    /// A community post opened by its link or a notification: its card and comments, or that it was not found.
    struct ViewerPostScreen: View {
        @Environment(\.l10n) private var l10n
        @State private var model: ViewerPostModel
        @State private var attempt = 0
        private let id: String
        private let actions: ViewerActions
        private let openVideo: (String) -> Void

        init(id: String, actions: ViewerActions, openVideo: @escaping (String) -> Void) {
            self.id = id
            self.actions = actions
            self.openVideo = openVideo
            _model = State(initialValue: ViewerPostModel(id: id, actions: actions))
        }

        var body: some View {
            Group {
                switch model.phase {
                case .loading: ThemeLoader().frame(maxWidth: .infinity, maxHeight: .infinity)
                case .failed: ErrorStateView { attempt += 1 }
                case .missing: PostNotFoundView()
                case .found(let channelID): ChannelPostPage(postID: id, channelID: channelID, openVideo: openVideo)
                }
            }
            .fanousPage()
            .navigationTitle(l10n("viewer.post.title"))
            // Again after signing in: a post for subscribers is found then.
            .task(id: [actions.identityKey ?? "", "\(attempt)"]) { await model.load() }
        }
    }

    /// A post that is not there, or not for this viewer.
    struct PostNotFoundView: View {
        @Environment(\.l10n) private var l10n

        var body: some View {
            EmptyStateView(title: l10n("viewer.post.notFound"), message: l10n("viewer.post.notFound.message"))
                .accessibilityElement(children: .contain)
                .accessibilityIdentifier("post-not-found")
        }
    }

    /// One post's comments under it, on its own page.
    struct PostCommentsBlock: View {
        @State private var model: CommentsModel
        @State private var forms = CommentForms()
        private let changed: (Int) -> Void

        init(post: CommunityPost, actions: ViewerActions, changed: @escaping (Int) -> Void) {
            _model = State(initialValue: CommentsModel(service: actions.community.comments(of: post), actions: actions))
            self.changed = changed
        }

        var body: some View {
            CommentsSection(model: model, forms: forms)
                .commentForms(forms, model: model)
                .onChange(of: model.count) { _, count in if model.phase == .loaded { changed(count) } }
        }
    }
#endif
