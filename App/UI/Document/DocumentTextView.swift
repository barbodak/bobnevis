import AppKit
import BobnevisCore
import SwiftUI

/// An editable, auto-growing text body for document sections, backed by NSTextView:
/// proper right-to-left paragraphs for Persian, comfortable line spacing, the user's
/// transcript font, and no scroll view of its own (the page scrolls).
struct DocumentTextView: NSViewRepresentable {
    @Binding var text: String
    var font: NSFont
    var textColor: NSColor
    var lineSpacing: CGFloat
    var isEditable = true
    /// Range to highlight (the part being spoken during playback).
    var highlight: NSRange? = nil
    var highlightColor: NSColor = .systemOrange.withAlphaComponent(0.22)
    /// The already-spoken part of the highlight, drawn stronger (a linear progress fill).
    var spoken: NSRange? = nil
    var spokenColor: NSColor = .systemOrange.withAlphaComponent(0.4)
    /// Title mode: Return ends editing instead of adding a line.
    var singleLine = false
    /// Called with the character index when the user clicks in the text.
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
        apply(to: view, force: true)
        return view
    }

    func updateNSView(_ view: GrowingTextView, context: Context) {
        context.coordinator.parent = self
        apply(to: view, force: false)
        view.onClick = onClick
        // Playback highlight as a temporary attribute (doesn't touch the text or undo).
        if let manager = view.layoutManager {
            let full = NSRange(location: 0, length: (view.string as NSString).length)
            manager.removeTemporaryAttribute(.backgroundColor, forCharacterRange: full)
            if let highlight, NSMaxRange(highlight) <= full.length {
                manager.addTemporaryAttribute(.backgroundColor, value: highlightColor, forCharacterRange: highlight)
            }
            if let spoken, spoken.length > 0, NSMaxRange(spoken) <= full.length {
                manager.addTemporaryAttribute(.backgroundColor, value: spokenColor, forCharacterRange: spoken)
            }
        }
    }

    private func apply(to view: GrowingTextView, force: Bool) {
        view.isEditable = isEditable
        view.isSelectable = true
        let rtl = PersianNormalizer.containsPersian(text)
        let paragraph = NSMutableParagraphStyle()
        paragraph.lineSpacing = lineSpacing
        paragraph.baseWritingDirection = rtl ? .rightToLeft : .leftToRight
        paragraph.alignment = rtl ? .right : .left
        let attributes: [NSAttributedString.Key: Any] = [
            .font: font, .foregroundColor: textColor, .paragraphStyle: paragraph,
        ]
        view.typingAttributes = attributes
        // Only replace the storage when the text really changed from outside (avoid
        // resetting the caret while typing).
        if force || view.string != text {
            let selection = view.selectedRanges
            view.textStorage?.setAttributedString(NSAttributedString(string: text, attributes: attributes))
            if !force { view.selectedRanges = selection }
        } else if let storage = view.textStorage, storage.length > 0 {
            storage.setAttributes(attributes, range: NSRange(location: 0, length: storage.length))
        }
        view.invalidateIntrinsicContentSize()
    }

    final class Coordinator: NSObject, NSTextViewDelegate {
        var parent: DocumentTextView
        private var commitWork: DispatchWorkItem?

        init(_ parent: DocumentTextView) { self.parent = parent }

        func textDidChange(_ notification: Notification) {
            guard let view = notification.object as? GrowingTextView else { return }
            parent.text = view.string
            view.invalidateIntrinsicContentSize()
            // Debounced save.
            commitWork?.cancel()
            let text = view.string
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

/// NSTextView that reports its full text height as intrinsic size, so SwiftUI grows it.
final class GrowingTextView: NSTextView {
    var onClick: ((Int) -> Void)?

    override func mouseDown(with event: NSEvent) {
        super.mouseDown(with: event)
        guard let onClick, selectedRange().length == 0 else { return }
        onClick(selectedRange().location)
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
