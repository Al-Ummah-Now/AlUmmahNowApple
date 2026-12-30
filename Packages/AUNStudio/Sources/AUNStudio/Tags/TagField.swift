import AUNCoreBridge
import AUNDesign
import SwiftUI

/// The one field for tags: chips, a box to type or paste in, and suggestions that are added with one tap. The form it is
/// in asks for the suggestions with `tagSuggestions`.
struct TagField: View {
    enum Look {
        /// A row of a form, as the fields around it.
        case row
        /// The boxed fields of the Live pages.
        case boxed
    }

    /// The heading over what was found in the item itself.
    enum Subject: String { case video, stream }

    @Environment(\.l10n) private var l10n
    @Environment(\.dynamicTypeSize) private var typeSize
    @Bindable var model: TagFieldModel
    let label: String
    let identifier: String
    var look = Look.row
    var subject = Subject.video
    @FocusState private var isFocused: Bool

    private var fieldTitle: String {
        #if os(macOS)
            // AppKit combines a TextField's title with its explicit accessibility label.
            ""
        #else
            label
        #endif
    }

    var body: some View {
        VStack(alignment: .leading, spacing: FanousScale.spacingSm) {
            Text(label).fanousFont(.caption).foregroundStyle(Fanous.textSecondary).accessibilityHidden(true)
            switch look {
            case .row: box
            case .boxed: box.fanousFieldBox()
            }
            ForEach(TagFieldText.messages(model.problems, l10n), id: \.self) { message in
                Text(message).fanousFont(.caption).foregroundStyle(Fanous.errorText)
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityIdentifier("\(identifier)-problem")
            }
            // First, so that what a tap on one brings does not push the others away.
            found
            counterparts
            more
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        // A form's row offers the height it had before. With less than they need, views with a least height take only
        // that, and large text in them lies over what follows.
        .fixedSize(horizontal: false, vertical: true)
        #if os(iOS)
            .background { RowHeight() }
        #endif
        .onChange(of: model.text) { _, text in model.write(text) }
        .onChange(of: isFocused) { _, focused in
            if !focused { model.commit() }
        }
        .onChange(of: model.focusRequests, initial: true) { _, _ in
            guard model.takeFocusRequest() else { return }
            isFocused = true
            announce(TagFieldText.messages(model.problems, l10n).joined(separator: " "))
        }
        .onChange(of: model.lastAdded.count) { _, _ in
            announce(l10n("studio.tags.added", TagFieldText.list(model.lastAdded.tags, l10n)))
        }
        .id(ObjectIdentifier(model))
    }

    private func announce(_ words: String) {
        if !words.isEmpty { AccessibilityNotification.Announcement(words).post() }
    }

    // MARK: The box

    private var prompt: String { l10n(model.tags.isEmpty ? "studio.upload.tagsHint" : "studio.tags.prompt") }

    private var box: some View {
        TagBoxLayout {
            ForEach(model.tags, id: \.self) { tag in
                TagChip(tag: tag, identifier: identifier) { model.remove(tag) }
            }
            field.frame(minHeight: model.tags.isEmpty ? nil : TagChipSize.height)
            measured.lineLimit(1).fixedSize().hidden().accessibilityHidden(true)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        // A tap between the chips goes to the text, as in any text field.
        .background {
            Color.clear.contentShape(Rectangle()).onTapGesture { isFocused = true }.accessibilityHidden(true)
        }
    }

    /// The text in the box, or its prompt, for the layout to see where it fits.
    @ViewBuilder private var measured: some View {
        let text = Text(verbatim: model.text.isEmpty ? prompt : model.text)
        switch look {
        case .row: text
        case .boxed: text.fanousFont(.body)
        }
    }

    /// It grows with its text, so a tag that is too long can be read and shortened. One line would also lose the line
    /// breaks of a pasted list.
    private var field: some View {
        let field = TextField(fieldTitle, text: $model.text, prompt: fanousPrompt(prompt), axis: .vertical)
            .lineLimit(1...5)
            .autocorrectionDisabled()
            .focused($isFocused)
            .submitLabel(.done)
            .onSubmit { model.commit() }
            // Return is a tag's end before it is the form's Save.
            .onKeyPress(.return) {
                guard !model.text.isEmpty else { return .ignored }
                model.commit()
                return .handled
            }
            .onKeyPress(keys: [.delete, KeyEquivalent("\u{7F}")], phases: .down) { _ in
                guard model.text.isEmpty, !model.tags.isEmpty else { return .ignored }
                model.removeLast()
                return .handled
            }
        return Group {
            switch look {
            case .row:
                #if os(iOS)
                    field.modifier(UploadFieldAlignment())
                #else
                    field.fanousFieldAlignment()
                #endif
            case .boxed:
                field.textFieldStyle(.plain)
                    .fanousFieldFont(.body, severalLines: true).foregroundStyle(Fanous.part(\.formInputText))
                    .fanousFieldAlignment()
            }
        }
        #if os(macOS)
            .labelsHidden()
            .accessibilityLabel(Text(label))
        #endif
        .accessibilityIdentifier(identifier)
        #if os(iOS)
            // After the identifier, which is the text field's alone.
            .background {
                TypedText(focusRequests: model.focusRequests, write: model.write)
                .allowsHitTesting(false).accessibilityHidden(true)
            }
        #endif
    }

    // MARK: Suggestions

    @ViewBuilder private var counterparts: some View {
        let offered = model.counterparts
        group(l10n("studio.tags.otherLanguage"), id: "other", offered, addsAll: offered.count > 1)
    }

    @ViewBuilder private var found: some View {
        let offered = model.videoSuggestions
        let isTyping = !model.text.isEmpty
        group(
            l10n("studio.tags.from.\(subject.rawValue)"), id: "found", offered, addsAll: offered.count > 1 && !isTyping)
        if model.isLooking {
            HStack(spacing: FanousScale.spacingSm) {
                ProgressView().controlSize(.small).accessibilityHidden(true)
                Text(l10n("studio.tags.looking")).fanousFont(.caption).foregroundStyle(Fanous.textSecondary)
            }
            .accessibilityElement(children: .combine)
            .accessibilityIdentifier("\(identifier)-looking")
        }
    }

    /// The channel's most used tags; while typing, those of the channel and the glossary that match.
    @ViewBuilder private var more: some View {
        let offered = model.matchingSuggestions
        let isChannels = offered.allSatisfy { $0.source == .channel }
        group(l10n(isChannels ? "studio.tags.channel" : "studio.tags.more"), id: "more", offered)
    }

    @ViewBuilder private func group(
        _ title: String, id: String, _ suggestions: [TagSuggestion], addsAll: Bool = false
    ) -> some View {
        if !suggestions.isEmpty {
            VStack(alignment: .leading, spacing: FanousScale.spacingXs) {
                let heading = Text(title).fanousFont(.caption).foregroundStyle(Fanous.textSecondary)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .accessibilityAddTraits(.isHeader)
                if addsAll {
                    let count = DisplayFormat.number(suggestions.count, l10n.language)
                    let all = link(l10n("studio.tags.addAll", count), "\(id)-all") { model.pick(suggestions) }
                    // With the large sizes the two do not fit on one line.
                    let line =
                        typeSize.isAccessibilitySize
                        ? AnyLayout(VStackLayout(alignment: .leading, spacing: 0))
                        : AnyLayout(HStackLayout(spacing: FanousScale.spacingSm))
                    line {
                        heading
                        all.layoutPriority(1)
                    }
                    .frame(minHeight: TagChipSize.height)
                } else {
                    heading.frame(minHeight: TagChipSize.height)
                }
                FlowLayout {
                    ForEach(suggestions, id: \.tag) { suggestion in
                        TagSuggestionChip(
                            suggestion: suggestion, showsLanguage: id == "other", identifier: "\(identifier)-\(id)",
                            add: { model.pick(suggestion) }, dismiss: { model.dismiss(suggestion) })
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .accessibilityElement(children: .contain)
        }
    }

    private func link(_ title: String, _ id: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title).fanousFont(.caption).fontWeight(.semibold).foregroundStyle(Fanous.link)
                .frame(minHeight: TagChipSize.height).contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier("\(identifier)-\(id)")
    }
}

enum TagFieldText {
    static func messages(_ problems: Set<TagRules.Problem>, _ l10n: L10n) -> [String] {
        var messages: [String] = []
        if problems.contains(.tooLong) {
            messages.append(l10n("studio.tags.tooLong", DisplayFormat.number(TagRules.maxLength, l10n.language)))
        }
        if problems.contains(.tooMany) {
            messages.append(l10n("studio.tags.tooMany", DisplayFormat.number(TagRules.maxCount, l10n.language)))
        }
        return messages
    }

    static func list(_ tags: [String], _ l10n: L10n) -> String { tags.joined(separator: l10n.language == .ar ? "، " : ", ") }

    /// "From the title"; nil for a source without words here.
    static func origin(_ suggestion: TagSuggestion, _ l10n: L10n) -> String? {
        suggestion.source.map { l10n("studio.tags.source.\($0.rawValue)") }
    }

    static func language(_ suggestion: TagSuggestion, _ l10n: L10n) -> String {
        l10n("videoLanguage.\(suggestion.language?.rawValue ?? (TagRules.isRightToLeft(suggestion.tag) ? "ar" : "en"))")
    }
}

extension View {
    /// Asks for a tag field's suggestions while the form is open, and scrolls to the field when Save cannot take what is
    /// in it. On the whole form, not on the field: a form's row that scrolls away would do neither.
    /// `context`: nil where there is no single video or stream.
    func tagSuggestions(
        _ model: TagFieldModel, from source: TagSource?, for context: @autoclosure @escaping () -> TagContext? = nil
    ) -> some View {
        modifier(TagSuggestionTasks(model: model, source: source, context: context(), latestContext: context))
    }
}

private struct TagSuggestionTasks: ViewModifier {
    private struct Key: Equatable {
        var source: TagSource.Owner?
        var model: ObjectIdentifier
        var context: TagContext?
    }

    let model: TagFieldModel
    let source: TagSource?
    let context: TagContext?
    /// The form's text at the time of the call.
    let latestContext: () -> TagContext?

    func body(content: Content) -> some View {
        ScrollViewReader { form in
            content
                .onChange(of: model.focusRequests) { _, _ in form.scrollTo(ObjectIdentifier(model), anchor: .top) }
        }
        .task(id: Key(source: source?.id, model: ObjectIdentifier(model), context: context)) {
            guard use() else { return }
            // Of two changes in one frame SwiftUI tells only the first.
            var looked: TagContext?
            while !Task.isCancelled, let context = latestContext(), context != looked {
                looked = context
                await model.look(in: context)
            }
        }
        .task(id: Key(source: source?.id, model: ObjectIdentifier(model))) {
            if use() { await model.keepAsking() }
        }
    }

    private func use() -> Bool {
        guard let source else { return false }
        model.use(source)
        return true
    }
}
