import AUNCoreBridge
import AUNDesign
import SwiftUI

#if canImport(UIKit)
    import UIKit
#elseif canImport(AppKit)
    import AppKit
#endif

/// A review frame decoded in memory only: fetched through the private session, held in view state, gone when the view
/// is. Never the system async image view (it uses the shared URL cache, which writes to disk); not dragged or copied.
struct PrivateImage: View {
    @Environment(\.l10n) private var l10n
    let reviewID: String
    let picture: ReviewFinding.Picture
    let blurred: Bool
    let service: any ReviewServicing
    /// Says in words that a picture is gone or could not be loaded, where there is room for them.
    let explains: Bool
    @State private var image: Image?
    @State private var failure: Failure?

    private enum Failure { case gone, failed }

    init(
        reviewID: String, picture: ReviewFinding.Picture, blurred: Bool, service: any ReviewServicing, explains: Bool = false
    ) {
        self.reviewID = reviewID
        self.picture = picture
        self.blurred = blurred
        self.service = service
        self.explains = explains
    }

    var body: some View {
        Color.clear
            .aspectRatio(16 / 9, contentMode: .fit)
            .background(Fanous.surfaceRaised)
            .overlay {
                if let image {
                    image.resizable().scaledToFill()
                        .blur(radius: blurred ? 28 : 0, opaque: true)
                        .accessibilityHidden(true)
                } else if let failure, explains {
                    PictureNote(text: l10n(failure == .gone ? "admin.flag.noPicture" : "admin.flag.pictureFailed"))
                } else if failure != nil {
                    Image(systemName: "photo").foregroundStyle(Fanous.textMuted).accessibilityHidden(true)
                } else {
                    ProgressView().accessibilityHidden(true)
                }
            }
            .overlay {
                if blurred, failure == nil {
                    Image(systemName: "eye.slash").font(.title3).foregroundStyle(Fanous.textPrimary)
                        .padding(FanousScale.spacingSm).background(Fanous.surface, in: Circle())
                        .accessibilityHidden(true)
                }
            }
            .clipped()
            .task(id: picture) { await load() }
    }

    private func load() async {
        failure = nil
        switch picture {
        case .stored(let key):
            do {
                image = Self.decode(try await service.media(reviewID, key: key))
                if image == nil { failure = .failed }
            } catch CoreError.notFound {
                failure = .gone
            } catch {
                failure = .failed
            }
        case .published(let url):
            image = await Self.load(url)
            if image == nil { failure = .failed }
        }
    }

    /// A picture at a signed address, read without a trace on the disk. A sample's is a file of the app.
    static func load(_ url: URL) async -> Image? {
        if url.isFileURL { return (try? Data(contentsOf: url)).flatMap(decode) }
        guard let (data, response) = try? await PrivateMediaSession.shared.data(for: PrivateMediaSession.request(url)),
            (response as? HTTPURLResponse)?.statusCode == 200
        else { return nil }
        return decode(data)
    }

    /// Bytes to an image, in memory.
    static func decode(_ data: Data) -> Image? {
        #if canImport(UIKit)
            UIImage(data: data).map { Image(uiImage: $0) }
        #else
            NSImage(data: data).map { Image(nsImage: $0) }
        #endif
    }
}
