import AUNCoreBridge
import AUNDesign
import SwiftUI

/// The videos the check only recorded, or let through: nothing waits here, but what the check said can be answered.
struct ReviewListPage: View {
    @Environment(\.l10n) private var l10n
    let model: BoardModel
    let session: AdminSession
    @State private var list: QueueModel

    init(tab: ReviewTab, model: BoardModel, session: AdminSession) {
        self.model = model
        self.session = session
        _list = State(initialValue: QueueModel(service: session.services.review, senior: session.isSenior, tab: tab))
    }

    var body: some View {
        ScrollView {
            LazyVStack(spacing: FanousScale.spacingMd) {
                if list.isOffline { OfflineLine(lastUpdated: list.lastUpdated) }
                if list.items.isEmpty { nothing }
                ForEach(list.items) { item in
                    Button {
                        model.show(.decision("\(AdminDecision.Kind.videos.rawValue)-\(item.id)"))
                    } label: {
                        QueueRow(item: item, tab: list.tab, me: session.profile?.userID)
                            .multilineTextAlignment(.leading)
                            .padding(FanousScale.spacingLg)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .fanousMaterial(.card) { .rounded($0.lg) }
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                }
                MoreRows(model: list)
            }
            .padding(FanousScale.spacingLg)
            .frame(maxWidth: 760)
            .frame(maxWidth: .infinity)
        }
        .refreshable { await list.load() }
        .fanousPage()
        .task { await list.load() }
        .accessibilityElement(children: .contain).accessibilityIdentifier("page-reviews")
    }

    @ViewBuilder private var nothing: some View {
        if list.failed {
            VStack(spacing: FanousScale.spacingMd) {
                Text(l10n("admin.queue.failed")).fanousFont(.body).foregroundStyle(Fanous.textSecondary)
                Button(l10n("common.retry")) { Task { await list.load() } }.buttonStyle(FanousButtonStyle(.secondary))
            }
        } else if list.lastUpdated == nil {
            if !list.isOffline { LoadingCard() }
        } else {
            Text(l10n(list.tab.emptyKey)).fanousFont(.body).foregroundStyle(Fanous.textSecondary)
                .accessibilityIdentifier("reviews-empty")
        }
    }
}
