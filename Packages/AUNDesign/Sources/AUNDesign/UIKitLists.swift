#if os(iOS)
    import UIKit

    /// The lists on open pages after a change from a right-to-left language to a left-to-right one.
    ///
    /// UIKit mirrors a list's layer for right to left and decides that only when the list gets its layout. SwiftUI keeps
    /// the list and its layout when the direction changes, so every open list and form showed English in mirror writing
    /// until its page was opened again. A list that gets its layout once more is right.
    @MainActor enum UIKitLists {
        /// SwiftUI gives a list on the screen its new direction with its next update.
        static func turnSoon(in windows: @escaping @MainActor () -> [UIWindow]) {
            soon {
                for list in windows().flatMap(lists) {
                    turn(list)
                    if list.window == nil { ReturnWatch.put(on: list) }
                }
            }
        }

        private static func soon(_ act: @escaping @MainActor () -> Void) {
            for delay in [0.0, 0.05, 0.3, 1.0] {
                DispatchQueue.main.asyncAfter(deadline: .now() + delay) { act() }
            }
        }

        private static func turn(_ list: UICollectionView) {
            if isLeftMirrored(list) { layOutAgain(list) }
        }

        /// A list behind another page or another tab is in no window, and SwiftUI gives it the new direction only when it
        /// comes back. This view in it tells when.
        private final class ReturnWatch: UIView {
            static func put(on list: UICollectionView) {
                guard !list.subviews.contains(where: { $0 is ReturnWatch }) else { return }
                let watch = ReturnWatch(frame: .zero)
                watch.isHidden = true
                list.addSubview(watch)
            }

            override func didMoveToWindow() {
                super.didMoveToWindow()
                guard window != nil, let list = superview as? UICollectionView else { return }
                UIKitLists.soon { [weak list] in
                    if let list { UIKitLists.turn(list) }
                }
                DispatchQueue.main.async { self.removeFromSuperview() }
            }
        }

        /// The list reads left to right and its layer still mirrors what is in it.
        private static func isLeftMirrored(_ list: UICollectionView) -> Bool {
            guard list.effectiveUserInterfaceLayoutDirection == .leftToRight, let outside = list.layer.superlayer else {
                return false
            }
            let probe = CALayer()
            list.layer.addSublayer(probe)
            defer { probe.removeFromSuperlayer() }
            return probe.convert(CGPoint(x: 1, y: 0), to: outside).x < probe.convert(CGPoint.zero, to: outside).x
        }

        private static func layOutAgain(_ list: UICollectionView) {
            let layout = list.collectionViewLayout
            let place = list.contentOffset
            let other = UICollectionViewCompositionalLayout.list(using: .init(appearance: .plain))
            list.setCollectionViewLayout(other, animated: false)
            list.layoutIfNeeded()
            list.setCollectionViewLayout(layout, animated: false)
            list.layoutIfNeeded()
            list.contentOffset = place
        }

        /// Also those on pages behind another page or another tab: they are in no window meanwhile.
        private static func lists(in window: UIWindow) -> [UICollectionView] {
            var found: [UICollectionView] = []
            var seen: Set<ObjectIdentifier> = []
            func search(_ view: UIView) {
                guard seen.insert(ObjectIdentifier(view)).inserted else { return }
                if let list = view as? UICollectionView { found.append(list) }
                view.subviews.forEach(search)
            }
            func search(_ controller: UIViewController) {
                if let view = controller.viewIfLoaded { search(view) }
                controller.children.forEach(search)
                if let page = controller.presentedViewController, page.presentingViewController === controller { search(page) }
            }
            search(window)
            if let root = window.rootViewController { search(root) }
            return found
        }
    }
#endif
