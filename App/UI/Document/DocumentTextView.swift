import AppKit
import BobnevisCore
import SwiftUI

/// A small tag shown inside the text (a speaker name before their paragraph). Tags live in
/// the same text view as the words, so turning them on or off just inserts or removes them:
/// the text itself is never rebuilt. They can't be edited and aren't part of the saved text.
struct InlineLabel: Equatable {
    /// Where the tag goes, as a character offset in the plain text.
    var location: Int
    var image: NSImage
    /// Clickable parts of the image (x ranges in image points).
    var zones: [Zone]
    /// Identifies the tag's content (images aren't compared).
    var id: String

    struct Zone: Equatable {
        var minX: CGFloat
        var maxX: CGFloat
        var action: Action
    }

    enum Action: Equatable {
        case pick(Int), accept(Int), reject(Int)
    }

    static func == (a: InlineLabel, b: InlineLabel) -> Bool { a.location == b.location && a.id == b.id }
}

/// An editable, auto-growing text body for document sections, backed by NSTextView:
/// proper right-to-left paragraphs for Persian, comfortable line spacing, the user's
/// transcript font, and no scroll view of its own (the page scrolls).
///
/// Long transcripts: the text is laid out once per real change. Styling is only re-applied
/// when the style changes, and the playback highlight is a temporary attribute (no relayout).
struct DocumentTextView: NSViewRepresentable {
    @Binding var text: String
    var font: NSFont
    var textColor: NSColor
    var lineSpacing: CGFloat
    var isEditable = true
    /// Range to highlight (the part being spoken during playback), in plain-text offsets.
    var highlight: NSRange? = nil
    var highlightColor: NSColor = .systemOrange.withAlphaComponent(0.22)
    /// The already-spoken part of the highlight, drawn stronger (a linear progress fill).
    var spoken: NSRange? = nil
    var spokenColor: NSColor = .systemOrange.withAlphaComponent(0.4)
    /// Title mode: Return ends editing instead of adding a line.
    var singleLine = false
    /// Tags inside the text (speaker names). Re-placed only when `labelsKey` changes or the
    /// text changes from outside, so typing never moves them.
    var labels: [InlineLabel] = []
    var labelsKey: AnyHashable = 0
    /// Called when a tag's ✓/✕ is clicked.
    var onLabelAction: ((InlineLabel.Action) -> Void)? = nil
    /// Popover content for clicking a tag's name (given a "close" callback).
    var labelPopover: ((Int, @escaping () -> Void) -> AnyView)? = nil
    /// Called with the character index (plain-text offset) when the user clicks in the text.
    var onClick: ((Int) -> Void)? = nil
    var onCommit: (String) -> Void = { _ in }

    func makeCoordinator() -> Coordinator { Coordinator(self) }

    func makeNSView(context: Context) -> GrowingTextView {
        let view = GrowingTextView()
        view.delegate = context.coordinator
        view.isRichText = false
        view.drawsBackground = false
        view.isAutomaticQuoteSubstitutionEnabled = false
        view.isAutomaticDashSubstitutionEnabled = false
        view.isAutomaticTextReplacementEnabled = false
        view.allowsUndo = true
        view.textContainerInset = NSSize(width: 0, height: 2)
        view.textContainer?.lineFragmentPadding = 0
        view.textContainer?.widthTracksTextView = true
        view.isVerticallyResizable = true
        view.isHorizontallyResizable = false
        view.setContentHuggingPriority(.defaultHigh, for: .vertical)
        context.coordinator.update(view, force: true)
        return view
    }

    func updateNSView(_ view: GrowingTextView, context: Context) {
        context.coordinator.parent = self
        context.coordinator.update(view, force: false)
    }

    final class Coordinator: NSObject, NSTextViewDelegate {
        var parent: DocumentTextView
        private var commitWork: DispatchWorkItem?
        /// The plain text currently shown (without tags).
        private var plain = ""
        private var styleKey = ""
        private var appliedLabelsKey: AnyHashable?
        private var attributes: [NSAttributedString.Key: Any] = [:]
        private var shownHighlight: (NSRange?, NSRange?) = (nil, nil)
        /// Tag runs in the storage: (display location, length). Rebuilt lazily.
        private var runsCache: [NSRange]?
        private var popover: NSPopover?

        init(_ parent: DocumentTextView) { self.parent = parent }

        // MARK: Updating

        func update(_ view: GrowingTextView, force: Bool) {
            view.coordinator = self
            view.isEditable = parent.isEditable
            view.isSelectable = true
            guard let storage = view.textStorage else { return }
            let text = parent.text
            let rtl = PersianNormalizer.containsPersian(text)
            let key = "\(parent.font.fontName)|\(parent.font.pointSize)|\(parent.textColor)|\(parent.lineSpacing)|\(rtl)"
            var changed = false

            if key != styleKey || force {
                styleKey = key
                let paragraph = NSMutableParagraphStyle()
                paragraph.lineSpacing = parent.lineSpacing
                paragraph.baseWritingDirection = rtl ? .rightToLeft : .leftToRight
                paragraph.alignment = rtl ? .right : .left
                attributes = [.font: parent.font, .foregroundColor: parent.textColor, .paragraphStyle: paragraph]
                view.typingAttributes = attributes
                // Style changed: re-set everything once.
                let selection = view.selectedRanges
                storage.setAttributedString(NSAttributedString(string: text, attributes: attributes))
                plain = text
                appliedLabelsKey = nil
                if !force { view.selectedRanges = selection }
                changed = true
            } else if text != plain {
                // Text changed from outside (restore original, transcribed again…).
                let selection = view.selectedRanges
                storage.setAttributedString(NSAttributedString(string: text, attributes: attributes))
                plain = text
                appliedLabelsKey = nil
                view.selectedRanges = selection.filter { NSMaxRange($0.rangeValue) <= storage.length }
                if view.selectedRanges.isEmpty { view.setSelectedRange(NSRange(location: 0, length: 0)) }
                changed = true
            }

            if appliedLabelsKey != parent.labelsKey {
                appliedLabelsKey = parent.labelsKey
                syncLabels(view, rtl: rtl)
                changed = true
            }

            if changed {
                shownHighlight = (nil, nil)
                view.invalidateIntrinsicContentSize()
            }
            applyHighlight(view)
        }

        /// Removes all tags and inserts the current ones, in one batch (no text is rebuilt).
        private func syncLabels(_ view: GrowingTextView, rtl: Bool) {
            guard let storage = view.textStorage else { return }
            let runs = labelRuns(storage)
            if runs.isEmpty, parent.labels.isEmpty { return }
            let selection = view.selectedRange()
            let selectionPlain = toPlain(selection.location, runs: runs)
            storage.beginEditing()
            for run in runs.reversed() { storage.deleteCharacters(in: run) }
            let ns = storage.string as NSString
            let labels = parent.labels.filter { $0.location <= ns.length }.sorted { $0.location < $1.location }
            for (i, label) in labels.enumerated().reversed() {
                let breakBefore = label.location > 0 && ns.character(at: label.location - 1) != 0x0A
                storage.insert(labelRun(label, breakBefore: breakBefore, first: i == 0 && label.location == 0, rtl: rtl),
                               at: label.location)
            }
            storage.endEditing()
            runsCache = nil
            // Programmatic edits can't be undone safely across: start undo fresh.
            view.undoManager?.removeAllActions(withTarget: storage)
            let newRuns = labelRuns(storage)
            let caret = min(toDisplay(selectionPlain, runs: newRuns), storage.length)
            view.setSelectedRange(NSRange(location: caret, length: 0))
        }

        private func labelRun(_ label: InlineLabel, breakBefore: Bool, first: Bool, rtl: Bool) -> NSAttributedString {
            let out = NSMutableAttributedString()
            var plainAttributes = attributes
            plainAttributes[.inlineLabel] = true
            if breakBefore { out.append(NSAttributedString(string: "\n", attributes: plainAttributes)) }

            let style = (attributes[.paragraphStyle] as? NSParagraphStyle)?.mutableCopy() as? NSMutableParagraphStyle
                ?? NSMutableParagraphStyle()
            style.lineSpacing = 0
            style.paragraphSpacingBefore = first ? 0 : parent.font.pointSize * 0.9
            style.paragraphSpacing = 6
            var tagAttributes = attributes
            tagAttributes[.paragraphStyle] = style
            tagAttributes[.inlineLabel] = true

            let attachment = LabelAttachment()
            attachment.image = label.image
            attachment.zones = label.zones
            let size = label.image.size
            attachment.bounds = CGRect(x: 0, y: (parent.font.capHeight - size.height) / 2, width: size.width, height: size.height)
            let tag = NSMutableAttributedString(attachment: attachment)
            tag.addAttributes(tagAttributes, range: NSRange(location: 0, length: tag.length))
            out.append(tag)
            out.append(NSAttributedString(string: "\n", attributes: tagAttributes))
            return out
        }

        private func applyHighlight(_ view: GrowingTextView) {
            guard let manager = view.layoutManager, let storage = view.textStorage else { return }
            let wanted = (parent.highlight, parent.spoken)
            guard wanted.0 != shownHighlight.0 || wanted.1 != shownHighlight.1 else { return }
            shownHighlight = wanted
            let full = NSRange(location: 0, length: storage.length)
            manager.removeTemporaryAttribute(.backgroundColor, forCharacterRange: full)
            let runs = labelRuns(storage)
            if let range = parent.highlight.map({ toDisplay($0, runs: runs) }), NSMaxRange(range) <= full.length {
                manager.addTemporaryAttribute(.backgroundColor, value: parent.highlightColor, forCharacterRange: range)
            }
            if let spoken = parent.spoken, spoken.length > 0 {
                let range = toDisplay(spoken, runs: runs)
                if NSMaxRange(range) <= full.length {
                    manager.addTemporaryAttribute(.backgroundColor, value: parent.spokenColor, forCharacterRange: range)
                }
            }
        }

        // MARK: Plain ⇄ display offsets

        func labelRuns(_ storage: NSTextStorage) -> [NSRange] {
            if let runsCache { return runsCache }
            var runs: [NSRange] = []
            if storage.length > 0 {
                storage.enumerateAttribute(.inlineLabel, in: NSRange(location: 0, length: storage.length)) { value, range, _ in
                    if value != nil { runs.append(range) }
                }
            }
            runsCache = runs
            return runs
        }

        private func toDisplay(_ location: Int, runs: [NSRange]) -> Int {
            var shift = 0
            for run in runs {
                if run.location - shift <= location { shift += run.length } else { break }
            }
            return location + shift
        }

        private func toDisplay(_ range: NSRange, runs: [NSRange]) -> NSRange {
            NSRange(location: toDisplay(range.location, runs: runs), length: range.length)
        }

        func toPlain(_ location: Int, runs: [NSRange]) -> Int {
            var shift = 0
            for run in runs {
                if NSMaxRange(run) <= location { shift += run.length }
                else if run.location < location { return run.location - shift }
                else { break }
            }
            return location - shift
        }

        /// The storage's text without tags.
        func plainText(_ storage: NSTextStorage, in range: NSRange? = nil) -> String {
            let range = range ?? NSRange(location: 0, length: storage.length)
            let runs = labelRuns(storage)
            if runs.isEmpty { return (storage.string as NSString).substring(with: range) }
            let ns = storage.string as NSString
            var out = ""
            var cursor = range.location
            for run in runs where NSMaxRange(run) > range.location && run.location < NSMaxRange(range) {
                if run.location > cursor { out += ns.substring(with: NSRange(location: cursor, length: run.location - cursor)) }
                cursor = max(cursor, NSMaxRange(run))
            }
            if cursor < NSMaxRange(range) { out += ns.substring(with: NSRange(location: cursor, length: NSMaxRange(range) - cursor)) }
            return out
        }

        // MARK: Tag clicks

        func labelClicked(_ action: InlineLabel.Action, rect: NSRect, in view: NSView) {
            if case let .pick(speaker) = action {
                guard let content = parent.labelPopover else { return }
                popover?.close()
                let pop = NSPopover()
                pop.behavior = .transient
                pop.contentViewController = NSHostingController(rootView: content(speaker) { [weak pop] in pop?.close() })
                pop.show(relativeTo: rect, of: view, preferredEdge: .maxY)
                popover = pop
            } else {
                parent.onLabelAction?(action)
            }
        }

        func clicked(at location: Int, in view: GrowingTextView) {
            guard let onClick = parent.onClick, let storage = view.textStorage else { return }
            onClick(toPlain(location, runs: labelRuns(storage)))
        }

        // MARK: NSTextViewDelegate

        func textView(_ textView: NSTextView, shouldChangeTextIn range: NSRange, replacementString: String?) -> Bool {
            guard let storage = textView.textStorage else { return true }
            let runs = labelRuns(storage)
            if !runs.isEmpty {
                // Tags can't be edited or typed into.
                let touches = runs.contains { run in
                    range.length > 0 ? NSIntersectionRange(run, range).length > 0
                        : (range.location > run.location && range.location < NSMaxRange(run))
                }
                if touches { NSSound.beep(); return false }
            }
            textView.typingAttributes = attributes
            return true
        }

        func textDidChange(_ notification: Notification) {
            guard let view = notification.object as? GrowingTextView, let storage = view.textStorage else { return }
            runsCache = nil
            plain = plainText(storage)
            parent.text = plain
            view.invalidateIntrinsicContentSize()
            // Debounced save.
            commitWork?.cancel()
            let text = plain
            let work = DispatchWorkItem { [weak self] in self?.parent.onCommit(text) }
            commitWork = work
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.6, execute: work)
        }

        func textView(_ textView: NSTextView, doCommandBy selector: Selector) -> Bool {
            guard parent.singleLine, selector == #selector(NSResponder.insertNewline(_:)) else { return false }
            textView.window?.makeFirstResponder(nil)
            return true
        }

        func textDidEndEditing(_ notification: Notification) {
            commitWork?.perform()
            commitWork = nil
        }
    }
}

extension NSAttributedString.Key {
    /// Marks characters that belong to an inline tag (not part of the text).
    static let inlineLabel = NSAttributedString.Key("bobnevisInlineLabel")
}

final class LabelAttachment: NSTextAttachment {
    var zones: [InlineLabel.Zone] = []
}

/// NSTextView that reports its full text height as intrinsic size, so SwiftUI grows it.
final class GrowingTextView: NSTextView {
    weak var coordinator: DocumentTextView.Coordinator?

    override func mouseDown(with event: NSEvent) {
        let point = convert(event.locationInWindow, from: nil)
        if let (action, rect) = labelHit(at: point) {
            coordinator?.labelClicked(action, rect: rect, in: self)
            return
        }
        super.mouseDown(with: event)
        guard selectedRange().length == 0 else { return }
        coordinator?.clicked(at: selectedRange().location, in: self)
    }

    /// Which tag part (if any) is under a point.
    private func labelHit(at point: NSPoint) -> (InlineLabel.Action, NSRect)? {
        guard let manager = layoutManager, let container = textContainer, let storage = textStorage, storage.length > 0
        else { return nil }
        let origin = textContainerOrigin
        let local = NSPoint(x: point.x - origin.x, y: point.y - origin.y)
        let glyph = manager.glyphIndex(for: local, in: container)
        let index = manager.characterIndexForGlyph(at: glyph)
        guard index < storage.length,
              let attachment = storage.attribute(.attachment, at: index, effectiveRange: nil) as? LabelAttachment
        else { return nil }
        var rect = manager.boundingRect(forGlyphRange: NSRange(location: glyph, length: 1), in: container)
        rect.origin.x += origin.x
        rect.origin.y += origin.y
        guard rect.insetBy(dx: 0, dy: -2).contains(point) else { return nil }
        let x = point.x - rect.minX
        guard let zone = attachment.zones.first(where: { x >= $0.minX && x <= $0.maxX }) else { return nil }
        return (zone.action, rect)
    }

    override func resetCursorRects() {
        super.resetCursorRects()
        guard let manager = layoutManager, let container = textContainer, let storage = textStorage, storage.length > 0
        else { return }
        let origin = textContainerOrigin
        storage.enumerateAttribute(.attachment, in: NSRange(location: 0, length: storage.length)) { value, range, _ in
            guard let attachment = value as? LabelAttachment else { return }
            let glyphs = manager.glyphRange(forCharacterRange: range, actualCharacterRange: nil)
            var rect = manager.boundingRect(forGlyphRange: glyphs, in: container)
            rect.origin.x += origin.x
            rect.origin.y += origin.y
            for zone in attachment.zones {
                addCursorRect(NSRect(x: rect.minX + zone.minX, y: rect.minY, width: zone.maxX - zone.minX, height: rect.height),
                              cursor: .pointingHand)
            }
        }
    }

    /// Copy without the tags' placeholder characters.
    override func copy(_ sender: Any?) {
        guard let coordinator, let storage = textStorage, !coordinator.labelRuns(storage).isEmpty else {
            super.copy(sender)
            return
        }
        let text = selectedRanges.map { coordinator.plainText(storage, in: $0.rangeValue) }.joined(separator: "\n")
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(text, forType: .string)
    }

    override var intrinsicContentSize: NSSize {
        guard let container = textContainer, let manager = layoutManager else { return super.intrinsicContentSize }
        manager.ensureLayout(for: container)
        let height = manager.usedRect(for: container).height + textContainerInset.height * 2
        return NSSize(width: NSView.noIntrinsicMetric, height: ceil(max(height, 22)))
    }

    override func setFrameSize(_ newSize: NSSize) {
        let widthChanged = newSize.width != frame.width
        super.setFrameSize(newSize)
        if widthChanged { invalidateIntrinsicContentSize() }
    }

    override func didChangeText() {
        super.didChangeText()
        invalidateIntrinsicContentSize()
    }
}
