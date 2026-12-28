#if os(iOS)
    import SwiftUI
    import UIKit

    /// Behind a TextField of several lines: gives what is typed to `write` during the keystroke itself, and shows what it
    /// answers. SwiftUI hands a changed text back to the field only with its next update. Letters typed until then went
    /// into the old text, so of "fiqh, Prayer" typed quickly a letter was lost.
    ///
    /// It also keeps the field in sight: each new row of tags moves it down, in the end behind the keyboard.
    struct TypedText: UIViewRepresentable {
        let focusRequests: Int
        /// The text in the field, and the text that stays there.
        let write: @MainActor (String) -> String

        func makeUIView(context: Context) -> Place {
            let place = Place()
            place.isUserInteractionEnabled = false
            place.accessibilityElementsHidden = true
            place.write = write
            place.focusRequests = focusRequests
            return place
        }

        func updateUIView(_ place: Place, context: Context) {
            place.write = write
            guard place.focusRequests != focusRequests else { return }
            place.focusRequests = focusRequests
            place.reveal()
        }

        /// Lies where the field is: a TextField does not tell which text view it uses.
        final class Place: UIView {
            /// Below the field, for its message.
            private static let messageHeight: CGFloat = 64

            var write: (@MainActor (String) -> String)?
            var focusRequests = 0
            private var reveals: Task<Void, Never>?

            override init(frame: CGRect) {
                super.init(frame: frame)
                NotificationCenter.default.addObserver(
                    self, selector: #selector(changed), name: UITextView.textDidChangeNotification, object: nil)
            }

            @available(*, unavailable) required init?(coder: NSCoder) { nil }

            @objc private func changed(_ notification: Notification) {
                guard let view = notification.object as? UITextView, let window, view.window === window,
                    // Letters a keyboard is still composing are not text yet.
                    view.markedTextRange == nil
                else { return }
                let box = view.convert(view.bounds, to: nil)
                guard convert(bounds, to: nil).contains(CGPoint(x: box.midX, y: box.midY)), let write else { return }
                let typed = view.text ?? ""
                let left = write(typed)
                if left != typed { view.text = left }
                reveal()
            }

            /// Scrolls the form as far as the field needs, once the row has its new height.
            func reveal() {
                reveals?.cancel()
                reveals = Task { [weak self] in
                    try? await Task.sleep(for: .milliseconds(150))
                    guard !Task.isCancelled, let self else { return }
                    var parent = superview
                    while let view = parent, !(view is UIScrollView) { parent = view.superview }
                    guard let form = parent as? UIScrollView else { return }
                    var place = convert(bounds, to: form)
                    place.size.height += Self.messageHeight
                    form.scrollRectToVisible(place, animated: true)
                }
            }
        }
    }
#endif
