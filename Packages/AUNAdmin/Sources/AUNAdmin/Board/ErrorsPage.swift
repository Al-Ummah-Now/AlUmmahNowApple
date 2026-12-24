import AUNCoreBridge
import AUNDesign
import AUNWidgetParts
import SwiftUI

/// What failed and why, with Retry; and the site's jobs.
struct ErrorsPage: View {
    @Environment(\.l10n) private var l10n
    @Bindable var model: BoardModel

    private var work: WorkModel { model.work }

    var body: some View {
        BoardPage(columns: model.showsJobs) {
            if model.showsJobs {
                if let jobs = model.overview.value?.jobs.value {
                    JobsCard(jobs: jobs)
                    PipelinesCard(pipelines: jobs.pipelines)
                }
                FetchedContent(source: work.jobs, retry: { await work.loadJobs() }) { JobList(list: $0, model: model) }
            } else {
                FetchedContent(source: work.causes, retry: { await work.loadCauses() }) { causes($0) }
            }
        }
        .refreshable { await load() }
        .task(id: model.showsJobs) { await load(ifOlderThan: 30) }
        .safeAreaInset(edge: .top, spacing: 0) {
            if model.access.seesErrors, model.access.seesJobs { filter }
        }
        .accessibilityElement(children: .contain).accessibilityIdentifier("page-errors")
    }

    private func load(ifOlderThan seconds: TimeInterval = 0) async {
        if model.showsJobs {
            await model.loadOverview(ifOlderThan: seconds)
            await work.loadJobs(ifOlderThan: seconds)
        } else {
            await work.loadCauses(ifOlderThan: seconds)
        }
    }

    @ViewBuilder private func causes(_ list: AdminCauseList) -> some View {
        if list.causes.isEmpty {
            NothingCard(icon: "checkmark.seal", title: l10n("admin.causes.none"), message: l10n("admin.causes.none.message"))
        } else {
            ForEach(list.causes) { cause in CauseCard(cause: cause, work: work) { model.show(.cause(cause.id)) } }
            if list.total > list.causes.count { MoreLine() }
        }
    }

    private var filter: some View {
        ChoiceChips(
            choices: [
                .init(
                    value: false, title: l10n("admin.causes.title"), icon: "exclamationmark.triangle",
                    count: count(work.causes.value?.total, .errors),
                    identifier: "errors-causes"),
                .init(
                    value: true, title: l10n("admin.jobs.title"), icon: "gearshape.arrow.triangle.2.circlepath",
                    count: count(work.jobs.value?.failed, .jobs),
                    identifier: "errors-jobs"),
            ], selection: $model.showsJobs
        )
        .background { FanousSurfaceKind(kind: .page, shape: .rect) }
    }

    /// What its page says once it is read, before that the overview's count; no number while neither is known.
    private func count(_ read: Int?, _ kind: AdminWaiting.Kind) -> String? {
        let waiting = model.overview.value?.waiting.value.map { rows in rows.first { $0.kind == kind }?.count ?? 0 }
        return (read ?? waiting).map { DisplayFormat.number($0, l10n.language) }
    }
}

/// Under a list that is not all there is.
struct MoreLine: View {
    @Environment(\.l10n) private var l10n

    var body: some View {
        Text(l10n("admin.list.more")).fanousFont(.caption).foregroundStyle(Fanous.textSecondary)
            .frame(maxWidth: .infinity).padding(.vertical, FanousScale.spacingSm).accessibilityIdentifier("list-more")
    }
}

/// One reason things fail: what stopped, why, how much of it can be tried again.
private struct CauseCard: View {
    @Environment(\.l10n) private var l10n
    let cause: AdminCause
    let work: WorkModel
    let open: () -> Void

    var body: some View {
        FanousCard {
            Button(action: open) {
                VStack(alignment: .leading, spacing: 6) {
                    HStack {
                        Text(l10n.reason("admin.part", cause.app)).fanousFont(.caption).foregroundStyle(Fanous.accent)
                        Spacer()
                        Text(Figures.ago(cause.lastSeen, .now, l10n.language)).fanousFont(.caption)
                            .foregroundStyle(Fanous.textMuted)
                    }
                    HStack(alignment: .firstTextBaseline) {
                        Text(cause.name(l10n)).fanousFont(.body).fontWeight(.semibold).foregroundStyle(Fanous.textPrimary)
                        Spacer(minLength: FanousScale.spacingSm)
                        Chevron()
                    }
                    Text(cause.why(l10n)).fanousFont(.label).foregroundStyle(Fanous.textSecondary)
                }
                .multilineTextAlignment(.leading).contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityIdentifier("cause-\(cause.id)")
        } status: {
            VStack(alignment: .leading, spacing: 4) {
                Text(cause.state(l10n)).fanousFont(.label).foregroundStyle(Fanous.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)
                RefusalLine(id: cause.id, action: work.action)
            }
        } actions: {
            CauseActions(cause: cause, work: work, isWhole: false)
        }
    }
}

/// Try again, where that can be; and "fixed", asked again first because it closes everything the cause stopped.
private struct CauseActions: View {
    @Environment(\.l10n) private var l10n
    let cause: AdminCause
    let work: WorkModel
    /// On the cause's own page both are there.
    let isWhole: Bool
    @State private var asks = false

    var body: some View {
        HStack(spacing: FanousScale.spacingSm) {
            if cause.canRetry > 0 {
                Button {
                    Task { await work.retry(cause, l10n) }
                } label: {
                    SendingLabel(isSending: work.action.sending == cause.id) {
                        Label(cause.retryTitle(l10n), systemImage: "arrow.clockwise")
                    }
                }
                .buttonStyle(FanousButtonStyle(.primary))
                .accessibilityIdentifier("cause-retry")
            }
            if isWhole || (cause.canRetry == 0 && cause.retrying == 0) {
                Button(l10n("admin.cause.close")) { asks = true }
                    .buttonStyle(FanousButtonStyle(.secondary))
                    .accessibilityIdentifier("cause-close")
            }
        }
        .disabled(work.action.sending != nil)
        .confirmationDialog(
            DisplayFormat.counted(cause.count, "admin.cause.close.ask", l10n), isPresented: $asks, titleVisibility: .visible
        ) {
            Button(l10n("admin.cause.close")) { Task { await work.close(cause, l10n) } }
            Button(l10n("common.cancel"), role: .cancel) {}
        } message: {
            Text(l10n("admin.cause.close.about"))
        }
    }
}

/// A button's words, with a spinner in their place while the server is asked.
struct SendingLabel<Words: View>: View {
    @Environment(\.l10n) private var l10n
    let isSending: Bool
    @ViewBuilder let words: Words

    var body: some View {
        ZStack {
            words.opacity(isSending ? 0 : 1)
            if isSending { ProgressView().accessibilityLabel(l10n("common.loading")) }
        }
    }
}

struct CausePage: View {
    @Environment(\.l10n) private var l10n
    let id: String
    let work: WorkModel

    var body: some View {
        BoardPage(columns: false) {
            FetchedContent(source: work.causes, retry: { await work.loadCauses() }) { list in
                if let cause = list.causes.first(where: { $0.id == id }) {
                    facts(cause)
                } else {
                    NothingCard(
                        icon: "checkmark.seal", title: l10n("admin.cause.gone"), message: l10n("admin.cause.gone.message")
                    )
                    .accessibilityElement(children: .contain).accessibilityIdentifier("cause-gone")
                }
            }
        }
        .refreshable { await work.loadCauses() }
        .task {
            work.action.forgetRefusal()
            await work.loadCauses(ifOlderThan: 30)
        }
        .accessibilityElement(children: .contain).accessibilityIdentifier("page-cause")
    }

    @ViewBuilder private func facts(_ cause: AdminCause) -> some View {
        VStack(alignment: .leading, spacing: FanousScale.spacingSm) {
            Text(l10n.reason("admin.part", cause.app)).fanousFont(.label).foregroundStyle(Fanous.accent)
            Text(cause.name(l10n)).fanousFont(.headline).foregroundStyle(Fanous.textPrimary).accessibilityAddTraits(.isHeader)
        }
        BoardCard(title: l10n("admin.cause.why"), icon: "questionmark.circle") {
            VStack(alignment: .leading, spacing: FanousScale.spacingSm) {
                Text(cause.why(l10n)).fanousFont(.body).foregroundStyle(Fanous.textPrimary)
                if let words = cause.reason, words != cause.why(l10n) {
                    // The site's own words, in English.
                    Text(words).fanousFont(.caption).foregroundStyle(Fanous.textMuted).textSelection(.enabled)
                        .environment(\.layoutDirection, .leftToRight)
                }
            }
            .fixedSize(horizontal: false, vertical: true)
        }
        VStack(alignment: .leading, spacing: FanousScale.spacingSm) {
            RefusalLine(id: cause.id, action: work.action)
            CauseActions(cause: cause, work: work, isWhole: true)
            if cause.retrying > 0 {
                Label(DisplayFormat.counted(cause.retrying, "admin.cause.retrying", l10n), systemImage: "arrow.clockwise")
                    .fanousFont(.label).foregroundStyle(Fanous.textSecondary)
            }
        }
        BoardCard(title: l10n("admin.cause.stopped"), icon: "film.stack", note: DisplayFormat.number(cause.count, l10n.language))
        {
            VStack(alignment: .leading, spacing: FanousScale.spacingSm) {
                ForEach(cause.items) { item in
                    if item.id != cause.items.first?.id { BoardDivider() }
                    Text(DisplayFormat.meta([item.kind.flatMap { l10n.found("admin.item.\($0)") }, item.name], l10n.language))
                        .fanousFont(.body).foregroundStyle(Fanous.textPrimary)
                }
                if cause.count > cause.items.count {
                    Text(DisplayFormat.counted(cause.count - cause.items.count, "admin.andMore", l10n)).fanousFont(.caption)
                        .foregroundStyle(Fanous.textMuted)
                }
            }
        }
        BoardCard(title: l10n("admin.facts"), icon: "info.circle") {
            FactLine(name: l10n("admin.cause.times"), value: DisplayFormat.number(cause.times, l10n.language))
            FactLine(name: l10n("admin.cause.first"), value: Figures.ago(cause.firstSeen, .now, l10n.language))
            FactLine(name: l10n("admin.cause.last"), value: Figures.ago(cause.lastSeen, .now, l10n.language))
            FactLine(
                name: l10n("admin.cause.retryable"),
                value: l10n(
                    "admin.meter.of", DisplayFormat.number(cause.retryable, l10n.language),
                    DisplayFormat.number(cause.count, l10n.language)))
        }
    }
}
