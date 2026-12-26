import AUNCoreBridge
import AUNDesign
import Foundation

/// What a reviewer says about the check: right or wrong for each finding, what it missed, or that it missed nothing. It
/// never changes the video, so none of it needs a claim or a decision.
extension ReviewModel {
    private var mine: AnsweredBy { AnsweredBy(at: now(), isMine: true) }

    /// Right or wrong, or nil to take the answer back.
    func answer(_ flag: String, _ verdict: FlagVerdict?, reason: String = "") async {
        guard !saving.contains(flag) else { return }
        let reason = reason.trimmingCharacters(in: .whitespacesAndNewlines)
        saving.insert(flag)
        unsaved.remove(flag)
        defer { saving.remove(flag) }
        do {
            _ = try await service.answer(id, [flag], verdict, reason: reason)
            record([flag], verdict, reason: reason)
        } catch {
            AUNLog.admin.error("An answer was not saved: \(type(of: error))")
            unsaved.insert(flag)
        }
    }

    /// Says that every finding without an answer is wrong; a toast takes that back.
    func answerRestWrong() async {
        await saveWhole {
            let answered = try await self.service.answer(self.id, nil, .wrong, reason: nil)
            self.record(answered, .wrong)
            self.unsaved.subtract(answered)
            guard !answered.isEmpty else { return }
            self.toasts.show(
                DisplayFormat.counted(answered.count, "admin.answers.allWrong.done", self.l10n),
                actionTitle: self.l10n("admin.undo")
            ) { [weak self] in await self?.takeBack(answered) }
        }
    }

    private func takeBack(_ answered: [String]) async {
        do {
            record(try await service.answer(id, answered, nil, reason: nil), nil)
            toasts.show(l10n("admin.answers.allWrong.undone"))
        } catch {
            toasts.show(l10n("admin.undo.failed"), isError: true)
        }
    }

    private func record(_ flags: [String], _ verdict: FlagVerdict?, reason: String = "") {
        guard var shown = detail else { return }
        let answer = verdict.map { FlagAnswer($0, reason: reason.isEmpty ? nil : reason, by: mine) }
        for index in shown.findings.indices where flags.contains(shown.findings[index].id) {
            shown.findings[index].answer = answer
        }
        detail = shown
    }

    /// Adds what was missed, or changes it. False when it was not saved.
    func saveMissed(_ draft: MissedFlag.Draft, replacing missed: String?) async -> Bool {
        await saveWhole {
            let saved = try await self.service.saveMissed(self.id, draft, replacing: missed)
            if let index = self.detail?.answers?.missed.firstIndex(where: { $0.id == saved.id }) {
                self.detail?.answers?.missed[index] = saved
            } else {
                self.detail?.answers?.missed.insert(saved, at: 0)
            }
            self.detail?.answers?.clean = nil
        }
    }

    func removeMissed(_ missed: String) async {
        await saveWhole {
            try await self.service.removeMissed(self.id, missed)
            self.detail?.answers?.missed.removeAll { $0.id == missed }
        }
    }

    /// "Nothing was missed", said or taken back.
    func setClean(_ clean: Bool) async {
        await saveWhole {
            try await self.service.setClean(self.id, clean)
            self.detail?.answers?.clean = clean ? self.mine : nil
        }
    }

    @discardableResult
    private func saveWhole(_ work: () async throws -> Void) async -> Bool {
        guard !isSavingWhole else { return false }
        isSavingWhole = true
        wholeFailure = nil
        defer { isSavingWhole = false }
        do {
            try await work()
            return true
        } catch ReviewError.tooMany {
            wholeFailure = l10n("admin.missed.tooMany")
        } catch {
            AUNLog.admin.error("What was said about the check was not saved: \(type(of: error))")
            wholeFailure = l10n("admin.missed.failed")
        }
        return false
    }
}
