import SwiftUI
import AppKit

/// Native plain-text NSTextView inside a transparent NSScrollView.
/// Gives full macOS editing ergonomics (multi-line selection, Undo/Redo, Japanese IME).
struct StickyTextEditor: NSViewRepresentable {
    @Binding var text: String
    var onTextChanged: (String) -> Void

    func makeCoordinator() -> Coordinator {
        Coordinator(self)
    }

    func makeNSView(context: Context) -> NSScrollView {
        let scrollView = NSScrollView()
        scrollView.drawsBackground = false
        scrollView.hasVerticalScroller = true
        scrollView.hasHorizontalScroller = false
        scrollView.autohidesScrollers = true
        scrollView.borderType = .noBorder

        let textView = NSTextView()
        textView.delegate = context.coordinator
        textView.drawsBackground = false
        textView.isRichText = false
        textView.importsGraphics = false
        textView.allowsUndo = true
        textView.isAutomaticQuoteSubstitutionEnabled = false
        textView.isAutomaticDashSubstitutionEnabled = false
        textView.isAutomaticTextReplacementEnabled = false
        textView.isAutomaticSpellingCorrectionEnabled = false

        textView.isHorizontallyResizable = false
        textView.isVerticallyResizable = true
        textView.autoresizingMask = [.width]
        textView.textContainerInset = NSSize(width: 6, height: 4)
        textView.textContainer?.widthTracksTextView = true
        textView.textContainer?.lineFragmentPadding = 2

        let paragraph = NSMutableParagraphStyle()
        paragraph.lineSpacing = 2.5
        let attrs: [NSAttributedString.Key: Any] = [
            .font: NSFont.systemFont(ofSize: 13, weight: .regular),
            .foregroundColor: NSColor(calibratedWhite: 0.14, alpha: 1.0),
            .paragraphStyle: paragraph
        ]
        textView.typingAttributes = attrs
        textView.insertionPointColor = NSColor(calibratedWhite: 0.15, alpha: 1.0)
        textView.string = text
        applyAttributes(attrs, to: textView)

        scrollView.documentView = textView
        return scrollView
    }

    func updateNSView(_ scrollView: NSScrollView, context: Context) {
        context.coordinator.parent = self
        guard let textView = scrollView.documentView as? NSTextView else { return }

        if !textView.hasMarkedText() && textView.string != text {
            let selected = textView.selectedRange()
            context.coordinator.isProgrammaticUpdate = true
            textView.string = text
            applyAttributes(textView.typingAttributes, to: textView)
            let clamped = min(selected.location, (text as NSString).length)
            textView.setSelectedRange(NSRange(location: clamped, length: 0))
            context.coordinator.isProgrammaticUpdate = false
        }
    }

    private func applyAttributes(_ attrs: [NSAttributedString.Key: Any], to textView: NSTextView) {
        guard let storage = textView.textStorage, storage.length > 0, !textView.hasMarkedText() else { return }
        storage.beginEditing()
        storage.setAttributes(attrs, range: NSRange(location: 0, length: storage.length))
        storage.endEditing()
    }

    @MainActor
    final class Coordinator: NSObject, NSTextViewDelegate {
        var parent: StickyTextEditor
        var isProgrammaticUpdate = false

        init(_ parent: StickyTextEditor) {
            self.parent = parent
        }

        func textDidChange(_ notification: Notification) {
            guard !isProgrammaticUpdate, let textView = notification.object as? NSTextView else { return }
            if textView.hasMarkedText() { return }
            let newValue = textView.string
            if parent.text != newValue {
                parent.text = newValue
                parent.onTextChanged(newValue)
            }
        }
    }
}
