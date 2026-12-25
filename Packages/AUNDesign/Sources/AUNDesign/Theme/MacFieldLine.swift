#if os(macOS)
    import AppKit
    import SwiftUI

    // SwiftUI looks up the line height of a Mac field's font in a small cache that goes by the font object's address. When a
    // font is freed and another one takes its address, the field gets the old font's line height, for as long as that entry
    // stays (seen on macOS 27, with a plain `.font` too). The field was then too tall, or too short for its letters, and its
    // text stood off the centre of its box. AppKit and `Text` always know the right height.

    /// A field of one line, as tall as the line of text that comes last. Everything starts at the top.
    struct FieldLine: Layout {
        func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
            guard let field = subviews.first, let line = subviews.last else { return .zero }
            return CGSize(width: field.sizeThatFits(proposal).width, height: line.sizeThatFits(.unspecified).height)
        }

        func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
            for view in subviews {
                view.place(at: bounds.origin, anchor: .topLeading, proposal: ProposedViewSize(bounds.size))
            }
        }
    }

    /// Gives the AppKit field at the same place its own height back when SwiftUI has set another.
    struct FieldHeight: NSViewRepresentable {
        func makeNSView(context: Context) -> Keeper { Keeper() }
        func updateNSView(_ keeper: Keeper, context: Context) { keeper.needsLayout = true }

        final class Keeper: NSView {
            private weak var field: NSTextField?

            override func layout() {
                super.layout()
                if field == nil || field?.window !== window || !isAtTheSamePlace(field) { follow(fieldAtTheSamePlace()) }
                keepHeight()
            }

            override func hitTest(_ point: NSPoint) -> NSView? { nil }

            private func follow(_ found: NSTextField?) {
                if let field {
                    NotificationCenter.default.removeObserver(self, name: NSView.frameDidChangeNotification, object: field)
                }
                field = found
                guard let found else { return }
                found.postsFrameChangedNotifications = true
                NotificationCenter.default.addObserver(
                    self, selector: #selector(keepHeight), name: NSView.frameDidChangeNotification, object: found)
            }

            @objc private func keepHeight() {
                guard let field, let box = field.superview else { return }
                let own = field.intrinsicContentSize.height
                // SwiftUI's own rounding differs by up to a point, which is no fault.
                guard own > 0, abs(field.frame.height - own) > 1.5 else { return }
                // The text starts at the top, so the top stays.
                let top = box.isFlipped ? 0 : box.bounds.height - own
                field.frame = NSRect(x: field.frame.minX, y: top, width: field.frame.width, height: own)
            }

            private func fieldAtTheSamePlace() -> NSTextField? {
                var place = superview
                while let view = place {
                    if let found = fields(in: view).first(where: isAtTheSamePlace) { return found }
                    place = view.superview
                }
                return nil
            }

            private func fields(in view: NSView) -> [NSTextField] {
                view.subviews.flatMap { ($0 as? NSTextField).map { [$0] } ?? fields(in: $0) }
            }

            private func isAtTheSamePlace(_ field: NSTextField?) -> Bool {
                // SwiftUI's box around the field: the field itself is a little wider.
                guard let box = field?.superview else { return false }
                let (its, own) = (box.convert(box.bounds, to: nil), convert(bounds, to: nil))
                return abs(its.minX - own.minX) < 1 && abs(its.width - own.width) < 1 && abs(its.maxY - own.maxY) < 1
            }
        }
    }
#endif
