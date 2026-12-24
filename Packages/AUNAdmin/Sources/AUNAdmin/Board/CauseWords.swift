import AUNCoreBridge
import AUNDesign
import Foundation

/// The site keeps its errors in English: a title for each kind and the words of whatever failed. The usual ones read in the
/// reader's language here, as on the web admin; any other is shown as it was written.
extension AdminCause {
    func name(_ l10n: L10n) -> String {
        if l10n.language == .en { return title }
        if let words = l10n.found("admin.causeTitle.\(Self.code(title))") { return words }
        for (pattern, key) in Self.titles {
            guard let match = try? Regex(pattern).firstMatch(in: title) else { continue }
            let about = match.output.count > 1 ? match.output[1].substring.map(String.init) : nil
            return about.map { l10n("admin.causeTitle.\(key)", $0) } ?? l10n("admin.causeTitle.\(key)")
        }
        return title
    }

    func why(_ l10n: L10n) -> String {
        guard let reason else { return l10n.found("admin.causeSource.\(Self.code(source))") ?? l10n("admin.causeSource.other") }
        // English readers get the site's own words: they say more.
        if l10n.language == .en { return reason }
        // Written in the reader's language already.
        if reason.unicodeScalars.contains(where: { (0x0600...0x06FF).contains($0.value) }) { return reason }
        let known = Self.shapes.first { reason.range(of: $0.0, options: [.regularExpression, .caseInsensitive]) != nil }
        if let known { return l10n("admin.causeReason.\(known.1)") }
        return l10n.found("admin.causeSource.\(Self.code(source))") ?? l10n("admin.causeSource.other")
    }

    /// Items with a Retry that are not being tried already.
    var canRetry: Int { max(0, retryable - retrying) }

    /// "5 items stopped · 3 can be tried again": the second part only when it is not all of them.
    func state(_ l10n: L10n) -> String {
        let some = canRetry > 0 && canRetry < count ? DisplayFormat.counted(canRetry, "admin.cause.some", l10n) : nil
        let now = retrying > 0 ? DisplayFormat.counted(retrying, "admin.cause.retrying", l10n) : nil
        return DisplayFormat.meta([DisplayFormat.counted(count, "admin.cause.items", l10n), some, now], l10n.language)
    }

    /// "Retry all 5", or "Retry 3" when only those can be.
    func retryTitle(_ l10n: L10n) -> String {
        DisplayFormat.counted(canRetry, canRetry < count ? "admin.cause.retrySome" : "admin.cause.retry", l10n)
    }

    /// "R2 transcode failed (Bunny unaffected)" → `r2_transcode_failed_bunny_unaffected`.
    static func code(_ title: String) -> String {
        title.lowercased().filter { $0 != "'" && $0 != "’" }
            .split { !($0.isASCII && ($0.isLetter || $0.isNumber)) }.joined(separator: "_")
    }

    /// Titles with a name or a number in them.
    static let titles: [(String, String)] = [
        ("^Queue message dead-lettered", "queue_message_dead_lettered"), ("^Social post to (.+) failed", "social_post_failed"),
        ("^Account event failed", "account_event_failed"), ("^Admin job failed", "admin_job_failed"),
        ("^YouTube import step failed", "youtube_import_step_failed"), ("^R2 transcode was stuck", "r2_transcode_was_stuck"),
        ("^Free allowance projected to run out: (.+)$", "allowance_projected"),
        ("^Free allowance .+ used: (.+)$", "allowance_used"), ("^Capacity: (.+) over threshold$", "capacity"),
        ("^Ops: (.+) over threshold$", "ops"), ("^Status: (.+) is down$", "status_down"),
        ("^Status: (.+) has a partial outage$", "status_partial"), ("^(.+) is failing$", "provider_failing"),
    ]

    static let shapes: [(String, String)] = [
        ("^Audio extraction failed", "audio"), ("no speech", "no_speech"), ("transcri(be|ption)", "transcription"),
        ("translat", "translation"), ("budget", "budget"), ("\\b429\\b|rate.?limit|too many requests", "rate_limited"),
        ("timed? ?out|timeout|deadline exceeded", "timeout"),
        ("\\b404\\b|not found|no longer exists|was deleted", "not_found"), ("dead-letter queue after", "dead_lettered"),
        ("(^|[\\s:(])[45]\\d\\d($|[\\s:).,])", "service"),
    ]
}

extension L10n {
    /// The words of a key put together from the server's codes; nil when this app has none.
    func found(_ key: String) -> String? {
        let words = self(key)
        return words.hasPrefix("⟦") ? nil : words
    }
}
