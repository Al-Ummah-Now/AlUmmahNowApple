import AUNCoreBridge
import AUNDesign
import AUNWidgetParts
import SwiftUI

/// Which kinds of work are busy.
struct PipelinesCard: View {
    @Environment(\.l10n) private var l10n
    let pipelines: [AdminPipeline]

    var body: some View {
        if !pipelines.isEmpty {
            BoardCard(title: l10n("admin.pipelines"), icon: "square.stack.3d.up") {
                DividedRows(items: pipelines) { pipeline in
                    HStack {
                        Text(l10n.reason("admin.pipeline", pipeline.id)).foregroundStyle(Fanous.textPrimary)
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

struct JobList: View {
    @Environment(\.l10n) private var l10n
    let list: AdminJobList
    let model: BoardModel

    var body: some View {
        BoardCard(title: l10n("admin.jobs.list"), icon: "list.bullet") {
            if list.jobs.isEmpty {
                Text(l10n("admin.jobs.none")).fanousFont(.body).foregroundStyle(Fanous.textSecondary)
            } else {
                DividedRows(items: list.jobs) { job in
                    BoardRow(
                        icon: job.state.icon, title: job.name(l10n), detail: job.about(l10n), isAlert: job.state.hasFailed,
                        action: { model.show(.job(job.id)) }
                    ) {
                        if let progress = job.progress {
                            Text(DisplayFormat.percent(progress, l10n.language)).fanousFont(.label).monospacedDigit()
                                .foregroundStyle(Fanous.textPrimary)
                        }
                    }
                    .accessibilityIdentifier("job-\(job.id)")
                }
                if list.hasMore { MoreLine() }
            }
        }
    }
}

extension AdminJob.State {
    var icon: String {
        switch self {
        case .failed, .dlq: "exclamationmark.triangle"
        case .running: "play.circle"
        case .queued: "tray"
        case .waiting: "pause.circle"
        case .retrying: "clock.arrow.circlepath"
        case .succeeded: "checkmark.circle"
        case .cancelling, .cancelled: "stop.circle"
        case .skipped: "forward.end"
        }
    }
}

extension AdminJob {
    func kindName(_ l10n: L10n) -> String { l10n.reason("admin.jobKind", AdminCause.code(kind)) }

    /// What it works on, or what it is when that has no name.
    func name(_ l10n: L10n) -> String { title ?? kindName(l10n) }

    /// Why it is where it is: the reason, else the step it is at.
    func why(_ l10n: L10n) -> String? {
        if let reason { return Self.reason(reason, l10n) }
        return state == .running || state == .waiting ? phase.flatMap { l10n.found("admin.jobPhase.\($0)") } : nil
    }

    func about(_ l10n: L10n) -> String {
        DisplayFormat.meta(
            [title == nil ? l10n.reason("admin.pipeline", pipeline) : kindName(l10n), why(l10n) ?? channel], l10n.language)
    }

    /// The code itself for one this app does not know: never hidden, never guessed.
    static func reason(_ code: String, _ l10n: L10n) -> String {
        l10n.found("admin.jobReason.\(code)") ?? l10n("admin.jobReason.other", code)
    }
}

extension AdminJob.Line {
    func text(_ l10n: L10n) -> String {
        let event = l10n.reason("admin.jobEvent", code)
        let more =
            reason.map { AdminJob.reason($0, l10n) } ?? phase.flatMap { l10n.found("admin.jobPhase.\($0)") }
            ?? progress.map { DisplayFormat.percent($0, l10n.language) }
        return more.map { $0 == event ? event : l10n("admin.jobEvent.with", event, $0) } ?? event
    }
}

struct JobPage: View {
    @Environment(\.l10n) private var l10n
    let id: String
    let work: WorkModel
    @State private var asksToStop = false

    var body: some View {
        let source = work.job(id)
        BoardPage(columns: false) {
            if source.failure == .missing {
                NothingCard(icon: "checkmark.seal", title: l10n("admin.job.gone"), message: l10n("admin.job.gone.message"))
                    .accessibilityElement(children: .contain).accessibilityIdentifier("job-gone")
            } else {
                FetchedContent(source: source, retry: { await work.loadJob(id) }, content: facts)
            }
        }
        .refreshable { await work.loadJob(id) }
        .task(id: l10n.language) {
            work.action.forgetRefusal()
            await work.followJob(id)
        }
        .accessibilityElement(children: .contain).accessibilityIdentifier("page-job")
    }

    @ViewBuilder private func facts(_ job: AdminJob) -> some View {
        VStack(alignment: .leading, spacing: FanousScale.spacingSm) {
            Label(l10n("admin.job.\(job.state.rawValue)"), systemImage: job.state.icon).fanousFont(.label)
                .foregroundStyle(job.state.hasFailed ? AnyShapeStyle(Fanous.errorText) : AnyShapeStyle(Fanous.accent))
            Text(job.name(l10n)).fanousFont(.headline).foregroundStyle(Fanous.textPrimary).accessibilityAddTraits(.isHeader)
            Text(
                DisplayFormat.meta(
                    [l10n.reason("admin.pipeline", job.pipeline), job.title == nil ? nil : job.kindName(l10n), job.channel],
                    l10n.language)
            )
            .fanousFont(.body).foregroundStyle(Fanous.textSecondary)
        }
        if let why = job.why(l10n) {
            BoardCard(title: l10n("admin.cause.why"), icon: "questionmark.circle") {
                Text(why).fanousFont(.body).foregroundStyle(Fanous.textPrimary)
            }
        }
        actions(job)
        if let progress = job.progress {
            BoardCard(title: l10n("admin.job.progress"), icon: "hourglass", note: DisplayFormat.percent(progress, l10n.language))
            {
                MeterBar(share: progress)
            }
        }
        if !job.lines.isEmpty {
            BoardCard(title: l10n("admin.job.log"), icon: "list.bullet.rectangle") {
                VStack(alignment: .leading, spacing: FanousScale.spacingSm) {
                    ForEach(job.lines) { line in
                        HStack(alignment: .firstTextBaseline, spacing: FanousScale.spacingMd) {
                            Text(Figures.time(line.at, l10n.language)).monospacedDigit().foregroundStyle(Fanous.textMuted)
                            Text(line.text(l10n)).foregroundStyle(Fanous.textPrimary)
                        }
                        .fanousFont(.label)
                        .accessibilityElement(children: .combine)
                    }
                }
            }
        }
        BoardCard(title: l10n("admin.facts"), icon: "info.circle") {
            if job.attempt > 0 {
                let attempt = DisplayFormat.number(job.attempt, l10n.language)
                FactLine(
                    name: l10n("admin.job.attempt"),
                    value: job.attempts.map { l10n("admin.job.attemptOf", attempt, DisplayFormat.number($0, l10n.language)) }
                        ?? attempt)
            }
            if let next = job.nextTry { FactLine(name: l10n("admin.job.nextTry"), value: Figures.time(next, l10n.language)) }
            FactLine(name: l10n("admin.job.updated"), value: Figures.ago(job.updatedAt, .now, l10n.language))
        }
    }

    /// Retry or Stop where the server offers it, else why not; and what came of the last one asked for.
    @ViewBuilder private func actions(_ job: AdminJob) -> some View {
        VStack(alignment: .leading, spacing: FanousScale.spacingSm) {
            RefusalLine(id: job.id, action: work.action)
            if let command = job.command, let text = outcome(command) {
                Label(text, systemImage: command.isUnderWay ? "paperplane" : "exclamationmark.triangle").fanousFont(.label)
                    .foregroundStyle(command.isUnderWay ? AnyShapeStyle(Fanous.textSecondary) : AnyShapeStyle(Fanous.errorText))
                    .fixedSize(horizontal: false, vertical: true).accessibilityIdentifier("job-command")
            } else if let blocked = job.blocked {
                Label(l10n.reason("admin.job.why", blocked), systemImage: "lock").fanousFont(.label)
                    .foregroundStyle(Fanous.textSecondary).fixedSize(horizontal: false, vertical: true)
                    .accessibilityIdentifier("job-blocked")
            }
            if job.actions.contains(.retry) {
                Button {
                    Task { await work.ask(.retry, of: job) }
                } label: {
                    SendingLabel(isSending: work.action.sending == job.id) {
                        Label(l10n("admin.job.retry"), systemImage: "arrow.clockwise")
                    }
                }
                .buttonStyle(FanousButtonStyle(.primary)).accessibilityIdentifier("job-retry")
            }
            if job.actions.contains(.cancel) {
                Button {
                    asksToStop = true
                } label: {
                    SendingLabel(isSending: work.action.sending == job.id) {
                        Label(l10n("admin.job.cancel"), systemImage: "stop.circle")
                    }
                }
                .buttonStyle(FanousButtonStyle(.secondary)).accessibilityIdentifier("job-cancel")
                .confirmationDialog(l10n("admin.job.cancel.ask"), isPresented: $asksToStop, titleVisibility: .visible) {
                    Button(l10n("admin.job.cancel"), role: .destructive) { Task { await work.ask(.cancel, of: job) } }
                    Button(l10n("admin.job.keep"), role: .cancel) {}
                } message: {
                    Text(l10n("admin.job.cancel.about"))
                }
            }
        }
        .disabled(work.action.sending != nil)
    }

    private func outcome(_ command: AdminJob.Command) -> String? {
        let name = command.action.rawValue
        switch command.state {
        case .queued, .running: return l10n("admin.job.asked.\(name)")
        case .rejected: return l10n("admin.job.rejected.\(name)", AdminJob.reason(command.reason ?? "unknown", l10n))
        case .failed: return l10n("admin.job.lost.\(name)")
        case .done: return nil
        }
    }
}
