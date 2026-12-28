#if os(iOS)
    import SwiftUI
    import UIKit

    /// Behind a form row's whole content: has the row measured again when it is too low for it. A row whose content grows
    /// while the form scrolls keeps the height it had, and shows the content cut off at both ends.
    struct RowHeight: UIViewRepresentable {
        func makeUIView(context: Context) -> Place {
            let place = Place()
            place.isUserInteractionEnabled = false
            place.accessibilityElementsHidden = true
            return place
        }

        func updateUIView(_ place: Place, context: Context) {}

        /// As high as the content.
        final class Place: UIView {
            private static let maxRequests = 20
            private var check: Task<Void, Never>?

            override func layoutSubviews() {
                super.layoutSubviews()
                fitRow()
            }

            override func didMoveToWindow() {
                super.didMoveToWindow()
                if window == nil { check?.cancel() } else { fitRow() }
            }

            private func fitRow() {
                check?.cancel()
                check = Task { [weak self] in
                    var requests = 0
                    while requests < Self.maxRequests {
                        try? await Task.sleep(for: .milliseconds(100))
                        guard !Task.isCancelled, let self, let (row, form) = place, bounds.height > row.bounds.height else {
                            return
                        }
                        // While it scrolls, and for a row out of sight, the form does not listen.
                        if form.isTracking || form.isDecelerating || !row.frame.intersects(form.bounds) { continue }
                        requests += 1
                        row.invalidateIntrinsicContentSize()
                    }
                }
            }

            /// Nil outside a form, as on the Live pages.
            private var place: (row: UICollectionViewCell, form: UICollectionView)? {
                var row: UICollectionViewCell?
                var parent = superview
                while let view = parent {
                    if let form = view as? UICollectionView { return row.map { ($0, form) } }
                    row = view as? UICollectionViewCell ?? row
                    parent = view.superview
                }
                return nil
            }
        }
    }
#endif
