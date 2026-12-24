import AUNCoreBridge
import AUNDesign
import AUNWidgetParts
import SwiftUI

/// What failed and why, with Retry; and the server's jobs.
struct ErrorsPage: View {
    @Environment(\.l10n) private var l10n
    @Bindable var model: BoardModel

    var body: some View {
        BoardPage(columns: model.showsJobs) {
            if model.showsJobs {
                if let jobs = model.overview.value?.jobs.value {
                    JobsCard(jobs: jobs)
                    PipelinesCard(pipelines: jobs.pipelines)
                }
                JobList(model: model)
            } else if model.causes.isEmpty {
                NothingCard(icon: "checkmark.seal", title: l10n("admin.causes.none"), message: l10n("admin.causes.none.message"))
            } else {
                ForEach(model.causes) { cause in CauseCard(cause: cause, model: model) }
            }
        }
        .safeAreaInset(edge: .top, spacing: 0) {
            if model.access.seesErrors, model.access.seesJobs { filter }
        }
        .accessibilityElement(children: .contain).accessibilityIdentifier("page-errors")
    }

    private var filter: some View {
        ChoiceChips(
            choices: [
                .init(
                    value: false, title: l10n("admin.causes.title"), icon: "exclamationmark.triangle",
                    count: DisplayFormat.number(model.causes.count, l10n.language), identifier: "errors-causes"),
                .init(
                    value: true, title: l10n("admin.jobs.title"), icon: "gearshape.arrow.triangle.2.circlepath",
                    count: DisplayFormat.number(model.board.jobs.count, l10n.language), identifier: "errors-jobs"),
            ], selection: $model.showsJobs
        )
        .background { FanousSurfaceKind(kind: .page, shape: .rect) }
    }
}

/// One reason things fail: what stopped, why, how much of it can be tried again.
private struct CauseCard: View {
    @Environment(\.l10n) private var l10n
    let cause: AdminCause
    let model: BoardModel

    var body: some View {
        FanousCard {
            Button {
                model.show(.cause(cause.id))
            } label: {
                VStack(alignment: .leading, spacing: 6) {
                    HStack {
                        Text(cause.part).fanousFont(.caption).foregroundStyle(Fanous.accent)
                        Spacer()
                        Text(Figures.ago(cause.lastSeen, model.board.figures.asOf, l10n.language)).fanousFont(.caption)
                            .foregroundStyle(Fanous.textMuted)
                    }
                    HStack(alignment: .firstTextBaseline) {
                        Text(cause.title).fanousFont(.body).fontWeight(.semibold).foregroundStyle(Fanous.textPrimary)
                        Spacer(minLength: FanousScale.spacingSm)
                        Chevron()
                    }
                    Text(cause.reason).fanousFont(.label).foregroundStyle(Fanous.textSecondary)
                }
                .multilineTextAlignment(.leading).contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityIdentifier("cause-\(cause.id)")
        } status: {
            Text(cause.state(l10n)).fanousFont(.label)
                .foregroundStyle(Fanous.textSecondary)
        } actions: {
            CauseActions(cause: cause, model: model)
        }
    }
}

extension AdminCause {
    /// "5 items stopped · 3 can be tried again": the second part only when it is not all of them.
    func state(_ l10n: L10n) -> String {
        let some = retryable > 0 && retryable < count ? DisplayFormat.counted(retryable, "admin.cause.some", l10n) : nil
        return DisplayFormat.meta([DisplayFormat.counted(count, "admin.cause.items", l10n), some], l10n.language)
    }

    /// "Retry all 5", or "Retry 3" when only those can be.
    func retryTitle(_ l10n: L10n) -> String {
        DisplayFormat.counted(retryable, retryable < count ? "admin.cause.retrySome" : "admin.cause.retry", l10n)
    }
}

private struct CauseActions: View {
    @Environment(\.l10n) private var l10n
    let cause: AdminCause
    let model: BoardModel

    var body: some View {
        if cause.retryable > 0 {
            Button {
                model.finish(cause.id, l10n("admin.cause.retried", cause.title), l10n)
            } label: {
                Label(cause.retryTitle(l10n), systemImage: "arrow.clockwise")
            }
            .buttonStyle(FanousButtonStyle(.primary))
            .accessibilityIdentifier("cause-retry")
        } else {
            Button(l10n("admin.cause.close")) { model.finish(cause.id, l10n("admin.cause.closed", cause.title), l10n) }
                .buttonStyle(FanousButtonStyle(.secondary))
                .accessibilityIdentifier("cause-close")
        }
    }
}

struct CausePage: View {
    @Environment(\.l10n) private var l10n
    let cause: AdminCause
    let model: BoardModel

    var body: some View {
        BoardPage(columns: false) {
            VStack(alignment: .leading, spacing: FanousScale.spacingSm) {
                Text(cause.part).fanousFont(.label).foregroundStyle(Fanous.accent)
                Text(cause.title).fanousFont(.headline).foregroundStyle(Fanous.textPrimary).accessibilityAddTraits(.isHeader)
            }
            BoardCard(title: l10n("admin.cause.why"), icon: "questionmark.circle") {
                Text(cause.reason).fanousFont(.body).foregroundStyle(Fanous.textPrimary)
            }
            HStack {
                CauseActions(cause: cause, model: model)
                if cause.retryable > 0 {
                    Button(l10n("admin.cause.close")) {
                        model.finish(cause.id, l10n("admin.cause.closed", cause.title), l10n)
                    }
                    .buttonStyle(FanousButtonStyle(.secondary))
                }
            }
            BoardCard(
                title: l10n("admin.cause.stopped"), icon: "film.stack", note: DisplayFormat.number(cause.count, l10n.language)
            ) {
                VStack(alignment: .leading, spacing: FanousScale.spacingSm) {
                    ForEach(cause.items, id: \.self) { item in
                        if item != cause.items.first { BoardDivider() }
                        Text(item).fanousFont(.body).foregroundStyle(Fanous.textPrimary)
                    }
                    if cause.count > cause.items.count {
                        Text(DisplayFormat.counted(cause.count - cause.items.count, "admin.andMore", l10n)).fanousFont(.caption)
                            .foregroundStyle(Fanous.textMuted)
                    }
                }
            }
            BoardCard(title: l10n("admin.facts"), icon: "info.circle") {
                let now = model.board.figures.asOf
                FactLine(name: l10n("admin.cause.times"), value: DisplayFormat.number(cause.times, l10n.language))
                FactLine(name: l10n("admin.cause.first"), value: Figures.ago(cause.firstSeen, now, l10n.language))
                FactLine(name: l10n("admin.cause.last"), value: Figures.ago(cause.lastSeen, now, l10n.language))
                FactLine(
                    name: l10n("admin.cause.retryable"),
                    value: l10n(
                        "admin.meter.of", DisplayFormat.number(cause.retryable, l10n.language),
                        DisplayFormat.number(cause.count, l10n.language)))
            }
        }
        .accessibilityElement(children: .contain).accessibilityIdentifier("page-cause")
    }
}

/// Which kinds of work are busy.
private struct PipelinesCard: View {
    @Environment(\.l10n) private var l10n
    let pipelines: [AdminPipeline]

    var body: some View {
        if !pipelines.isEmpty {
            BoardCard(title: l10n("admin.pipelines"), icon: "square.stack.3d.up") {
                DividedRows(items: pipelines) { pipeline in
                    HStack {
                        Text(l10n("admin.pipeline.\(pipeline.id)")).foregroundStyle(Fanous.textPrimary)
                        Spacer()
                        Text(counts(pipeline)).foregroundStyle(
                            pipeline.failed > 0 ? AnyShapeStyle(Fanous.errorText) : AnyShapeStyle(Fanous.textSecondary))
                    }
                    .fanousFont(.label)
                    .accessibilityElement(children: .combine)
                }
            }
        }
    }

    private func counts(_ pipeline: AdminPipeline) -> String {
        let parts = [("failed", pipeline.failed), ("running", pipeline.running), ("queued", pipeline.queued)]
        return DisplayFormat.meta(
            parts.filter { $0.1 > 0 }.map {
                "\(DisplayFormat.number($0.1, l10n.language)) \(l10n("admin.job.\($0.0)"))"
            }, l10n.language)
    }
}

private struct JobList: View {
    @Environment(\.l10n) private var l10n
    let model: BoardModel

    var body: some View {
        let jobs = model.board.jobs.filter { !model.answered.contains($0.id) }
        BoardCard(title: l10n("admin.jobs.list"), icon: "list.bullet") {
            if jobs.isEmpty {
                Text(l10n("admin.jobs.none")).fanousFont(.body).foregroundStyle(Fanous.textSecondary)
            } else {
                DividedRows(items: jobs) { job in
                    BoardRow(
                        icon: job.state.icon, title: job.title,
                        detail: DisplayFormat.meta(
                            [l10n("admin.pipeline.\(job.pipeline)"), job.reason ?? job.channel], l10n.language),
                        isAlert: job.state == .failed, action: { model.show(.job(job.id)) }
                    ) {
                        if let progress = job.progress {
                            Text(DisplayFormat.percent(progress, l10n.language)).fanousFont(.label).monospacedDigit()
                                .foregroundStyle(Fanous.textPrimary)
                        }
                    }
                    .accessibilityIdentifier("job-\(job.id)")
                }
            }
        }
    }
}

extension AdminJob.State {
    var icon: String {
        switch self {
        case .failed: "exclamationmark.triangle"
        case .running: "play.circle"
        case .queued: "tray"
        case .waiting: "clock"
        }
    }
}

struct JobPage: View {
    @Environment(\.l10n) private var l10n
    let job: AdminJob
    let model: BoardModel

    var body: some View {
        BoardPage(columns: false) {
            VStack(alignment: .leading, spacing: FanousScale.spacingSm) {
                Label(l10n("admin.job.\(job.state.rawValue)"), systemImage: job.state.icon).fanousFont(.label)
                    .foregroundStyle(job.state == .failed ? AnyShapeStyle(Fanous.errorText) : AnyShapeStyle(Fanous.accent))
                Text(job.title).fanousFont(.headline).foregroundStyle(Fanous.textPrimary).accessibilityAddTraits(.isHeader)
                Text(DisplayFormat.meta([l10n("admin.pipeline.\(job.pipeline)"), job.channel], l10n.language)).fanousFont(.body)
                    .foregroundStyle(Fanous.textSecondary)
            }
            if let reason = job.reason {
                BoardCard(title: l10n("admin.cause.why"), icon: "questionmark.circle") {
                    Text(reason).fanousFont(.body).foregroundStyle(Fanous.textPrimary)
                }
            }
            if job.state == .failed {
                Button {
                    model.finish(job.id, l10n("admin.job.retried", job.title), l10n)
                } label: {
                    Label(l10n("admin.job.retry"), systemImage: "arrow.clockwise")
                }
                .buttonStyle(FanousButtonStyle(.primary)).accessibilityIdentifier("job-retry")
            } else {
                Button {
                    model.finish(job.id, l10n("admin.job.cancelled", job.title), l10n)
                } label: {
                    Label(l10n("admin.job.cancel"), systemImage: "stop.circle")
                }
                .buttonStyle(FanousButtonStyle(.secondary)).accessibilityIdentifier("job-cancel")
            }
            if let progress = job.progress {
                BoardCard(
                    title: l10n("admin.job.progress"), icon: "hourglass", note: DisplayFormat.percent(progress, l10n.language)
                ) {
                    MeterBar(share: progress)
                }
            }
            if !job.lines.isEmpty {
                BoardCard(title: l10n("admin.job.log"), icon: "list.bullet.rectangle") {
                    VStack(alignment: .leading, spacing: FanousScale.spacingSm) {
                        ForEach(job.lines) { line in
                            HStack(alignment: .firstTextBaseline, spacing: FanousScale.spacingMd) {
                                Text(Figures.time(line.at, l10n.language)).monospacedDigit().foregroundStyle(Fanous.textMuted)
                                Text(line.text).foregroundStyle(Fanous.textPrimary)
                            }
                            .fanousFont(.label)
                            .accessibilityElement(children: .combine)
                        }
                    }
                }
            }
            BoardCard(title: l10n("admin.facts"), icon: "info.circle") {
                FactLine(
                    name: l10n("admin.job.attempt"),
                    value: l10n(
                        "admin.job.attemptOf", DisplayFormat.number(job.attempt, l10n.language),
                        DisplayFormat.number(job.attempts, l10n.language)))
                FactLine(
                    name: l10n("admin.job.updated"), value: Figures.ago(job.updatedAt, model.board.figures.asOf, l10n.language))
            }
        }
        .accessibilityElement(children: .contain).accessibilityIdentifier("page-job")
    }
}
