import SwiftUI

/// An icon by name: the app's own where it draws one, else an SF Symbol.
public struct FanousIcon: View {
    /// A tall frame with a play mark; SF Symbols has only the wide one.
    public nonisolated static let shorts = "shorts"

    private let name: String

    public init(_ name: String) { self.name = name }

    /// For a tab bar, which takes only an image.
    public static func image(_ name: String) -> Image {
        name == shorts ? Image("shorts", bundle: .module) : Image(systemName: name)
    }

    public var body: some View { Self.image(name) }
}
