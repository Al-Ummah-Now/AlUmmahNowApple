import SwiftUI

/// UI automation (`-AUNScrollTo <id>`): a screen with that section scrolls it to the top once its content is in, so
/// a screenshot of the lower part starts at a section edge instead of mid-card.
public enum ScrollTarget {
    /// The requested section's id.
    public static var requested: String? { request?.id }

    /// Points to scroll past the section's landing edge (`-AUNScrollTo <id>+<points>`), so a review frame's bottom edge
    /// falls between two rows instead of through one. Zero without an offset.
    public static var offset: CGFloat { request?.offset ?? 0 }

    private static var request: (id: String, offset: CGFloat)? {
        guard let raw = UserDefaults.standard.string(forKey: "AUNScrollTo"), !raw.isEmpty else { return nil }
        let parts = raw.split(separator: "+", maxSplits: 1)
        guard parts.count == 2, let points = Double(parts[1]) else { return (raw, 0) }
        return (String(parts[0]), CGFloat(points))
    }

    /// Space between the header and a section scrolled to the top: the page's own top padding.
    public static let landingGap = FanousScale.spacingLg

    /// The section to land on among `ids`, following `aliases` (a target that also opens something in that section).
    public static func target(among ids: [String], aliases: [String: String] = [:]) -> String? {
        requested.map { aliases[$0] ?? $0 }.flatMap { ids.contains($0) ? $0 : nil }
    }
}

/// Room after the last section while a target is requested, so a section near the end of a short page still scrolls
/// all the way up instead of stopping wherever the page ends; the landing edge is then the same in every language,
/// however tall each language's type is. Content, not a scroll inset: `contentMargins` threw `scrollTo` off by
/// hundreds of points on iOS. Put it last in the scroll view's content.
public struct ScrollTargetRoom: View {
    private let shows: Bool

    public init(among ids: [String], aliases: [String: String] = [:]) {
        shows = ScrollTarget.target(among: ids, aliases: aliases) != nil
    }

    public var body: some View {
        if shows { Color.clear.frame(height: 1_400).accessibilityHidden(true) }
    }
}

extension View {
    /// Marks the top edge of a section `-AUNScrollTo` can land on. The marker spans the page's top gap above the
    /// section (negative padding keeps it out of the layout), so the section lands that gap below the header, as the
    /// first section does at the top of the page. Never put one inside a `ViewThatFits`: it keeps every candidate
    /// layout, so the id would exist once per candidate. Mark the `ViewThatFits` itself. In a lazy stack use `.id` on
    /// the `ForEach` child instead: the stack only knows those ids before a row is built.
    public func scrollSection(_ id: String) -> some View {
        overlay(alignment: .top) {
            Color.clear.frame(height: ScrollTarget.landingGap)
                .id(id)
                .padding(.top, -ScrollTarget.landingGap + ScrollTarget.offset)
                .allowsHitTesting(false).accessibilityHidden(true)
        }
    }

    /// Scrolls `proxy` to the requested section, if this screen has it, once `ready`. The scroll content ends with a
    /// `ScrollTargetRoom` for the same ids.
    ///
    /// A modifier type rather than `task(id:)` returned straight from this public function: with whole-module
    /// optimization (Release and QA archives) Xcode 27.1 inlined `task(id:)`'s opaque return type into callers in
    /// other modules, and its descriptor lives in SwiftUICore, which an app may not link directly ("not an allowed
    /// client"), so the archive failed with an undefined symbol.
    public func scrollsToRequestedSection(
        _ proxy: ScrollViewProxy, among ids: [String], aliases: [String: String] = [:], ready: Bool
    ) -> some View {
        modifier(
            ScrollToRequestedSectionModifier(
                proxy: proxy, target: ScrollTarget.target(among: ids, aliases: aliases), ready: ready))
    }
}

/// `scrollsToRequestedSection`'s work: 400 ms after the screen is `ready` (on appear or when it turns ready), scrolls
/// to `target`; a change of `ready` or leaving the screen cancels a pending scroll.
private struct ScrollToRequestedSectionModifier: ViewModifier {
    let proxy: ScrollViewProxy
    let target: String?
    let ready: Bool
    @State private var scrollTask: Task<Void, Never>?

    func body(content: Content) -> some View {
        content
            .onAppear { schedule(ready: ready) }
            .onChange(of: ready) { _, isReady in schedule(ready: isReady) }
            .onDisappear {
                scrollTask?.cancel()
                scrollTask = nil
            }
    }

    private func schedule(ready: Bool) {
        scrollTask?.cancel()
        scrollTask = nil
        guard ready, let target else { return }
        let proxy = proxy
        scrollTask = Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(400))
            guard !Task.isCancelled else { return }
            proxy.scrollTo(target, anchor: .top)
        }
    }
}
