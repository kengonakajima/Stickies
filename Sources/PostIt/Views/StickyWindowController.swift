import AppKit
import SwiftUI

/// Borderless, resizable window that can receive keyboard focus while floating in the top-right stack.
final class StickyWindow: NSWindow {
    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { true }
}

@MainActor
final class StickyWindowController: NSWindowController, NSWindowDelegate {
    let note: StickyNote
    private unowned let store: NotesStore
    private var isApplyingLayout = false
    private let onRequestRelayout: () -> Void

    init(
        note: StickyNote,
        store: NotesStore,
        onCreateNewNote: @escaping () -> Void,
        onArchiveNote: @escaping (StickyNote) -> Void,
        onRequestRelayout: @escaping () -> Void
    ) {
        self.note = note
        self.store = store
        self.onRequestRelayout = onRequestRelayout

        let window = StickyWindow(
            contentRect: note.frame,
            styleMask: [.borderless, .resizable],
            backing: .buffered,
            defer: false
        )

        window.title = note.displayTitle
        window.isOpaque = false
        window.backgroundColor = .clear
        window.hasShadow = true
        window.isMovableByWindowBackground = false
        window.isReleasedWhenClosed = false
        window.minSize = NSSize(width: 90, height: 28)
        window.level = .floating
        window.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]

        super.init(window: window)
        window.delegate = self

        let rootView = StickyNoteView(
            note: note,
            store: store,
            onCreateNewNote: onCreateNewNote,
            onColorChanged: { [weak self] _ in
                self?.applyWindowAttributes()
            },
            onArchiveNote: {
                onArchiveNote(note)
            }
        )

        let hosting = NSHostingView(rootView: rootView)
        hosting.translatesAutoresizingMaskIntoConstraints = false
        window.contentView = hosting
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    func applyWindowAttributes() {
        guard let window else { return }
        window.level = .floating
        window.title = note.displayTitle
        window.invalidateShadow()
    }

    func applyLayoutFrame(_ target: CGRect, animated: Bool) {
        guard let window else { return }
        note.frame = target
        applyWindowAttributes()

        if abs(window.frame.origin.x - target.origin.x) > 1 ||
           abs(window.frame.origin.y - target.origin.y) > 1 ||
           abs(window.frame.size.width - target.size.width) > 1 ||
           abs(window.frame.size.height - target.size.height) > 1 {
            isApplyingLayout = true
            window.setFrame(target, display: true, animate: animated)
            isApplyingLayout = false
        }
    }

    func setVisible(_ visible: Bool, animated: Bool) {
        guard let window else { return }
        let targetAlpha: CGFloat = visible ? 1.0 : 0.0
        window.ignoresMouseEvents = !visible
        if visible && !window.isVisible {
            window.alphaValue = 0.0
            window.orderFrontRegardless()
        }
        if animated {
            NSAnimationContext.runAnimationGroup { ctx in
                ctx.duration = visible ? 0.16 : 0.25
                ctx.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
                window.animator().alphaValue = targetAlpha
            }
        } else {
            window.alphaValue = targetAlpha
        }
    }

    func focusEditor() {
        guard let window else { return }
        window.makeKeyAndOrderFront(nil)
        if let textView = findTextView(in: window.contentView) {
            window.makeFirstResponder(textView)
        } else {
            DispatchQueue.main.async { [weak self] in
                guard let self, let win = self.window else { return }
                win.makeKeyAndOrderFront(nil)
                if let tv = self.findTextView(in: win.contentView) {
                    win.makeFirstResponder(tv)
                }
            }
        }
    }

    private func findTextView(in view: NSView?) -> NSTextView? {
        guard let view else { return nil }
        if let tv = view as? NSTextView {
            return tv
        }
        for subview in view.subviews {
            if let found = findTextView(in: subview) {
                return found
            }
        }
        return nil
    }

    func windowDidResize(_ notification: Notification) {
        guard !isApplyingLayout, let window else { return }
        note.frame = window.frame
        store.scheduleSaveState()
        onRequestRelayout()
    }
}
