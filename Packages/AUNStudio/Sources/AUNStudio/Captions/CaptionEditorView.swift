import AUNCoreBridge
import AUNDesign
import SwiftUI

#if os(macOS)
    import AppKit
#elseif os(iOS)
    import UIKit
#endif

/// The cue editor of one version: the cue list, the selected cue's text and times, undo/redo, save and publish. On a
/// narrow screen the list and the caption are two steps instead of two columns.
struct CaptionEditorView: View {
    @Environment(\.l10n) private var l10n
    @Environment(\.dismiss) private var dismiss
    @State var model: CaptionEditorModel
    let onClose: () -> Void
    /// Where the caret is in each speech segment of the selected cue, for "Split at cursor".
    @State private var caret: [Int: Int] = [:]
    @State private var focusedSegment = 0
    @State private var asksToDiscard = false
    #if os(iOS)
        @Environment(\.horizontalSizeClass) private var width
        private var narrow: Bool { width == .compact }
    #else
        private let narrow = false
    #endif

    /// Arabic and Urdu captions are edited right to left whatever the app language.
    private var direction: LayoutDirection { ["ar", "ur", "fa", "he"].contains(model.language) ? .rightToLeft : .leftToRight }

    var body: some View {
        VStack(spacing: 0) {
            header
            Divider()
            if model.loadFailed {
                ErrorStateView { Task { await model.load() } }
            } else if model.version == nil {
                ThemeLoader().frame(maxWidth: .infinity, maxHeight: .infinity)
            } else if model.cues.isEmpty {
                EmptyStateView(title: l10n("studio.captions.editor.empty"), message: "")
            } else if narrow {
                if model.selectedIndex == nil { cueList } else { detail }
            } else {
                HStack(spacing: 0) {
                    cueList.frame(width: 320)
                    Divider()
                    detail.frame(maxWidth: .infinity, maxHeight: .infinity)
                }
            }
        }
        #if os(macOS)
            .frame(minWidth: 860, minHeight: 560)
        #endif
        .fanousPage()
        .environment(\.layoutDirection, l10n.language.isRTL ? .rightToLeft : .leftToRight)
        .task { await model.load(selectsFirst: !narrow) }
        // Saves two seconds after the last edit, as the web editor does.
        .task(id: model.editCount) {
            if model.editCount > 0 { await model.saveAfterEdit() }
        }
        .overlay(alignment: .bottom) { MessageBanner(message: $model.message) }
        // Return belongs to the caption's text: it never publishes.
        .sheetActions(cancel: close, returnActs: false) { publish }
        .interactiveDismissDisabled(model.save != .saved)
        .discardQuestion(isAsked: $asksToDiscard) { leave() }
    }

    // MARK: Header

    private var title: some View {
        Text(CaptionWords.titleWithLanguage(model.opened, l10n))
            .fanousFont(.title).foregroundStyle(Fanous.textPrimary).accessibilityAddTraits(.isHeader)
            .accessibilityIdentifier("editor-title")
    }

    private var saveState: some View {
        Text(l10n(saveKey)).fanousFont(.caption)
            .foregroundStyle([.failed, .conflict].contains(model.save) ? Fanous.errorText : Fanous.textSecondary)
            .accessibilityIdentifier("editor-save-state")
    }

    @ViewBuilder private var history: some View {
        Button {
            model.undo()
        } label: {
            if narrow { Image(systemName: "arrow.uturn.backward") } else { Text(l10n("studio.captions.editor.undo")) }
        }
        .keyboardShortcut("z", modifiers: .command)
        .disabled(!model.canUndo)
        .accessibilityLabel(l10n("studio.captions.editor.undo"))
        .accessibilityIdentifier("editor-undo")
        Button {
            model.redo()
        } label: {
            if narrow { Image(systemName: "arrow.uturn.forward") } else { Text(l10n("studio.captions.editor.redo")) }
        }
        .keyboardShortcut("z", modifiers: [.command, .shift])
        .disabled(!model.canRedo)
        .accessibilityLabel(l10n("studio.captions.editor.redo"))
        .accessibilityIdentifier("editor-redo")
    }

    private var publish: some View {
        Button(l10n("studio.captions.editor.publishSaved")) { Task { await model.publish() } }
            .disabled(model.version == nil || model.save == .saving || model.save == .conflict)
            .accessibilityIdentifier("editor-publish")
    }

    private var close: some View {
        Button(l10n("studio.captions.editor.close")) {
            Task {
                // A save that fails keeps the editor open to say so; closing again asks before it leaves without it.
                if [.unsaved, .saving].contains(model.save), !(await model.saveAll()) { return }
                if model.losesEdits { asksToDiscard = true } else { leave() }
            }
        }
        .accessibilityIdentifier("editor-close")
    }

    private func leave() {
        onClose()
        dismiss()
    }

    private var header: some View {
        VStack(alignment: .leading, spacing: FanousScale.spacingSm) {
            if narrow {
                HStack(spacing: FanousScale.spacingMd) {
                    title
                    Spacer()
                    history.buttonStyle(FanousIconButtonStyle())
                }
                saveState
            } else {
                HStack(spacing: FanousScale.spacingMd) {
                    title
                    Spacer()
                    saveState
                    history
                }
            }
            Text(l10n(bannerKey)).fanousFont(.caption).foregroundStyle(Fanous.textSecondary)
                .fixedSize(horizontal: false, vertical: true)
            if model.save == .conflict {
                HStack {
                    Text(l10n("studio.captions.conflict")).fanousFont(.body).foregroundStyle(Fanous.errorText)
                    Button(l10n("studio.captions.reload")) { Task { await model.load() } }
                        .accessibilityIdentifier("editor-reload")
                }
            } else if model.save == .failed {
                HStack {
                    Text(l10n("studio.captions.editor.saveFailed")).fanousFont(.body).foregroundStyle(Fanous.errorText)
                    Button(l10n("studio.captions.editor.retry")) { Task { await model.saveNow() } }
                }
            }
        }
        .padding(FanousScale.spacingLg)
        // Save with ⌘S at any time.
        .background {
            Button("") { Task { await model.saveNow() } }
                .keyboardShortcut("s", modifiers: .command)
                .hidden()
                .accessibilityHidden(true)
        }
    }

    /// Editing the published version changes nothing for viewers until it is published again.
    private var bannerKey: String {
        (model.version ?? model.opened).published ? "studio.captions.editor.bannerPublished" : "studio.captions.editor.banner"
    }

    private var saveKey: String {
        switch model.save {
        case .saved: "studio.captions.editor.saved"
        case .saving: "studio.captions.editor.saving"
        case .unsaved: "studio.captions.editor.unsaved"
        case .failed: "studio.captions.editor.saveFailed"
        case .conflict: "studio.captions.editor.unsaved"
        }
    }

    // MARK: Cue list

    private var cueList: some View {
        cues
            .accessibilityLabel(l10n("studio.captions.editor.cueList"))
            .scrollContentBackground(.hidden)
    }

    @ViewBuilder private var cues: some View {
        #if os(iOS)
            // Rows are buttons: a list selects by tap only in edit mode.
            List(model.cues) { cue in
                Button {
                    model.selection = cue.id
                } label: {
                    cueRow(cue).contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .listRowBackground(
                    cue.id == model.selection
                        ? AnyView(FanousSurfaceKind(kind: .selected, shape: .rounded(FanousScale.spacingSm)))
                        : AnyView(Color.clear)
                )
                .accessibilityAddTraits(cue.id == model.selection ? .isSelected : [])
                .accessibilityIdentifier("cue-\(cue.id)")
            }
            .listStyle(.plain)
        #else
            List(selection: $model.selection) {
                ForEach(model.cues) { cue in
                    cueRow(cue)
                        .tag(cue.id)
                        .accessibilityElement(children: .combine)
                        .accessibilityIdentifier("cue-\(cue.id)")
                }
            }
        #endif
    }

    private func cueRow(_ cue: CaptionCue) -> some View {
        VStack(alignment: .leading, spacing: FanousScale.spacingXs) {
            Text("\(CueTime.text(cue.startMs, l10n.language)) – \(CueTime.text(cue.endMs, l10n.language))")
                .fanousFont(.caption).foregroundStyle(Fanous.textSecondary)
                .environment(\.layoutDirection, .leftToRight)
            Text(cue.speechText.isEmpty ? l10n("studio.captions.quran.label") : cue.speechText)
                .fanousFont(.body).foregroundStyle(Fanous.textPrimary).lineLimit(2)
                .environment(\.layoutDirection, direction)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    // MARK: Detail

    @ViewBuilder private var detail: some View {
        if let index = model.selectedIndex {
            let cue = model.cues[index]
            ScrollView {
                VStack(alignment: .leading, spacing: FanousScale.spacingLg) {
                    if narrow {
                        Button {
                            model.selection = nil
                        } label: {
                            Label(l10n("studio.captions.editor.all"), systemImage: "chevron.backward")
                        }
                        .buttonStyle(FanousButtonStyle(.ghost))
                        .accessibilityIdentifier("editor-all-cues")
                    }
                    times(cue)
                    ForEach(Array(cue.segments.enumerated()), id: \.offset) { offset, segment in
                        switch segment {
                        case .speech(let text):
                            VStack(alignment: .leading, spacing: FanousScale.spacingXs) {
                                Text(l10n("studio.captions.editor.cueText")).fanousFont(.label)
                                    .foregroundStyle(Fanous.textSecondary)
                                CueTextEditor(
                                    text: text, isRightToLeft: direction == .rightToLeft,
                                    accessibilityLabel: l10n("studio.captions.editor.cueText"),
                                    onChange: { model.setText($0, cue: index, segment: offset) },
                                    onCaret: {
                                        caret[offset] = $0
                                        focusedSegment = offset
                                    }
                                )
                                .frame(minHeight: 90)
                                .accessibilityIdentifier("cue-text-\(offset)")
                            }
                        case .quran(let quran):
                            QuranReference(segment: quran)
                        }
                    }
                    actions(cue, index: index)
                }
                .padding(FanousScale.spacingLg)
            }
            .id(cue.id)
        } else {
            EmptyStateView(title: l10n("studio.captions.editor.pick"), message: "")
        }
    }

    private func times(_ cue: CaptionCue) -> some View {
        ViewThatFits(in: .horizontal) {
            HStack(spacing: FanousScale.spacingXl) { nudgers(cue) }
            VStack(alignment: .leading, spacing: FanousScale.spacingMd) { nudgers(cue) }
        }
    }

    @ViewBuilder private func nudgers(_ cue: CaptionCue) -> some View {
        nudger(
            title: l10n("studio.captions.editor.start"), value: cue.startMs, edge: .start,
            earlier: "studio.captions.editor.startEarlier", later: "studio.captions.editor.startLater")
        nudger(
            title: l10n("studio.captions.editor.end"), value: cue.endMs, edge: .end,
            earlier: "studio.captions.editor.endEarlier", later: "studio.captions.editor.endLater")
    }

    private func nudger(title: String, value: Int, edge: CueEditing.Edge, earlier: String, later: String) -> some View {
        VStack(alignment: .leading, spacing: FanousScale.spacingXs) {
            Text(title).fanousFont(.label).foregroundStyle(Fanous.textSecondary)
            // Times read left to right in every language, like the timeline.
            HStack(spacing: FanousScale.spacingSm) {
                Button {
                    model.nudge(edge, by: -CueEditing.nudgeMs)
                } label: {
                    Image(systemName: "minus").frame(minWidth: 28, minHeight: 28)
                }
                .accessibilityLabel(l10n(earlier))
                .accessibilityIdentifier("nudge-\(edge == .start ? "start" : "end")-earlier")
                Text(CueTime.text(value, l10n.language)).fanousFont(.body).monospacedDigit()
                    .foregroundStyle(Fanous.textPrimary)
                    .frame(minWidth: 80)
                Button {
                    model.nudge(edge, by: CueEditing.nudgeMs)
                } label: {
                    Image(systemName: "plus").frame(minWidth: 28, minHeight: 28)
                }
                .accessibilityLabel(l10n(later))
                .accessibilityIdentifier("nudge-\(edge == .start ? "start" : "end")-later")
            }
            .environment(\.layoutDirection, .leftToRight)
        }
        .accessibilityElement(children: .contain)
    }

    private func actions(_ cue: CaptionCue, index: Int) -> some View {
        ViewThatFits(in: .horizontal) {
            HStack(spacing: FanousScale.spacingMd) {
                changes(cue, index: index)
                Spacer()
                delete
            }
            VStack(alignment: .leading, spacing: FanousScale.spacingMd) {
                changes(cue, index: index)
                delete
            }
        }
        .buttonStyle(FanousButtonStyle(.secondary))
    }

    @ViewBuilder private func changes(_ cue: CaptionCue, index: Int) -> some View {
        Button(l10n("studio.captions.editor.split")) {
            let segment = cue.segments.indices.contains(focusedSegment) ? focusedSegment : 0
            let text = cue.segments.indices.contains(segment) ? (cue.segments[segment].speech ?? "") : ""
            model.split(at: caret[segment] ?? text.count / 2, segment: segment)
        }
        .disabled(cue.segments.allSatisfy { $0.speech == nil })
        .accessibilityIdentifier("cue-split")
        Button(l10n("studio.captions.editor.mergeNext")) { model.mergeWithNext() }
            .disabled(index + 1 >= model.cues.count)
            .accessibilityIdentifier("cue-merge")
    }

    private var delete: some View {
        Button(role: .destructive) {
            model.deleteSelected()
        } label: {
            Text(l10n("studio.captions.editor.deleteCue")).foregroundStyle(Fanous.errorText)
        }
        .accessibilityIdentifier("cue-delete")
    }
}

/// A Quran reference in a cue. Studio shows it as a reference; confirming suggestions stays on the web editor.
struct QuranReference: View {
    @Environment(\.l10n) private var l10n
    let segment: CaptionQuranSegment

    var body: some View {
        HStack(spacing: FanousScale.spacingSm) {
            Image(systemName: "book.closed").foregroundStyle(Fanous.accent).accessibilityHidden(true)
            Text(l10n("studio.captions.quran.label")).fanousFont(.label).foregroundStyle(Fanous.textPrimary)
            Text(segment.range).fanousFont(.body).monospacedDigit().foregroundStyle(Fanous.textPrimary)
                .environment(\.layoutDirection, .leftToRight)
            CaptionStatusBadge(text: l10n(statusKey), emphasised: ["confirmed", "accepted"].contains(segment.status))
        }
        .padding(FanousScale.spacingMd)
        .frame(maxWidth: .infinity, alignment: .leading)
        .fanousMaterial(.raised) { .rounded($0.md) }
        .accessibilityElement(children: .combine)
    }

    private var statusKey: String {
        switch segment.status {
        case "confirmed", "accepted": "studio.captions.quran.confirmed"
        case "basmala": "studio.captions.quran.basmala"
        case "context": "studio.captions.quran.possible"
        default: "studio.captions.quran.suggested"
        }
    }
}

/// `m:ss.t` (or `h:mm:ss.t`) in the app's digits.
enum CueTime {
    static func text(_ ms: Int, _ language: AppLanguage) -> String {
        DisplayFormat.timecode(milliseconds: ms, language)
    }
}

#if os(macOS)
    /// A text view that reports the caret, so a cue can be split where the creator clicked. Arabic is written right to
    /// left with the system's bidi handling.
    struct CueTextEditor: NSViewRepresentable {
        let text: String
        let isRightToLeft: Bool
        let accessibilityLabel: String
        let onChange: (String) -> Void
        let onCaret: (Int) -> Void

        final class Coordinator: NSObject, NSTextViewDelegate {
            var parent: CueTextEditor
            init(_ parent: CueTextEditor) { self.parent = parent }

            func textDidChange(_ notification: Notification) {
                guard let view = notification.object as? NSTextView else { return }
                parent.onChange(view.string)
            }

            func textViewDidChangeSelection(_ notification: Notification) {
                guard let view = notification.object as? NSTextView else { return }
                let location = view.selectedRange().location
                // Characters, not UTF-16 units, as the split counts them.
                let prefix = (view.string as NSString).substring(to: min(location, (view.string as NSString).length))
                parent.onCaret(prefix.count)
            }
        }

        func makeCoordinator() -> Coordinator { Coordinator(self) }

        func makeNSView(context: Context) -> NSScrollView {
            let scroll = NSTextView.scrollableTextView()
            guard let view = scroll.documentView as? NSTextView else { return scroll }
            view.delegate = context.coordinator
            view.isRichText = false
            view.allowsUndo = false
            view.font = NSFont.preferredFont(forTextStyle: .body)
            view.textColor = NSColor.textColor
            view.drawsBackground = false
            view.string = text
            view.setAccessibilityLabel(accessibilityLabel)
            apply(direction: view)
            scroll.drawsBackground = false
            scroll.borderType = .bezelBorder
            return scroll
        }

        func updateNSView(_ scroll: NSScrollView, context: Context) {
            context.coordinator.parent = self
            guard let view = scroll.documentView as? NSTextView else { return }
            if view.string != text {
                let selection = view.selectedRange()
                view.string = text
                view.setSelectedRange(NSRange(location: min(selection.location, (text as NSString).length), length: 0))
            }
            apply(direction: view)
        }

        private func apply(direction view: NSTextView) {
            view.baseWritingDirection = isRightToLeft ? .rightToLeft : .leftToRight
            view.alignment = isRightToLeft ? .right : .left
        }
    }
#else
    /// The same as the Mac's: it reports the caret, and shows a text changed from outside (undo).
    struct CueTextEditor: UIViewRepresentable {
        let text: String
        let isRightToLeft: Bool
        let accessibilityLabel: String
        let onChange: (String) -> Void
        let onCaret: (Int) -> Void

        final class Coordinator: NSObject, UITextViewDelegate {
            var parent: CueTextEditor
            init(_ parent: CueTextEditor) { self.parent = parent }

            func textViewDidChange(_ view: UITextView) { parent.onChange(view.text) }

            func textViewDidChangeSelection(_ view: UITextView) {
                guard view.isFirstResponder else { return }
                // Characters, not UTF-16 units, as the split counts them.
                let text = view.text as NSString
                parent.onCaret((text.substring(to: min(view.selectedRange.location, text.length)) as String).count)
            }
        }

        func makeCoordinator() -> Coordinator { Coordinator(self) }

        func makeUIView(context: Context) -> UITextView {
            let view = UITextView()
            view.delegate = context.coordinator
            view.font = .preferredFont(forTextStyle: .body)
            view.adjustsFontForContentSizeCategory = true
            view.backgroundColor = .clear
            view.textColor = .label
            view.layer.borderColor = UIColor.separator.cgColor
            view.layer.borderWidth = 1
            view.layer.cornerRadius = 8
            view.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
            view.accessibilityLabel = accessibilityLabel
            view.text = text
            apply(direction: view)
            return view
        }

        func updateUIView(_ view: UITextView, context: Context) {
            context.coordinator.parent = self
            if view.text != text, view.markedTextRange == nil {
                let selection = view.selectedRange
                view.text = text
                view.selectedRange = NSRange(location: min(selection.location, (text as NSString).length), length: 0)
            }
            apply(direction: view)
        }

        private func apply(direction view: UITextView) {
            view.semanticContentAttribute = isRightToLeft ? .forceRightToLeft : .forceLeftToRight
            view.textAlignment = isRightToLeft ? .right : .left
        }
    }
#endif
