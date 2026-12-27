import SwiftUI

/// Opens another screen of the app (a channel from the watch page, a video from a post). Each shell sets one.
public struct OpenViewerDestination {
    private let handler: (ViewerDestination) -> Void

    public init(_ handler: @escaping (ViewerDestination) -> Void) { self.handler = handler }

    public func callAsFunction(_ destination: ViewerDestination) { handler(destination) }
}

extension EnvironmentValues {
    @Entry public var openViewerDestination: OpenViewerDestination?
}
