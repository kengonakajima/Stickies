import AppKit
import SwiftUI

/// Borderless, resizable window that can still receive keyboard focus like macOS Stickies.
final class StickyWindow: NSWindow {
    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { true }
}

@MainActor
final class StickyWindowController: NSWindowController, NSWindowDelegate {
    let note: StickyNote
    private unowned let store: NotesStore
    private var isApplyingExternalFrame = false

    init(
        note: StickyNote,
        store: NotesStore,
        onCreateNewNote: @escaping () -> Void,
        onArchiveNote: @escaping (StickyNote) -> Void
    ) {
        self.note = note
        self.store = store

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
        window.level = note.isPinned ? .floating : .normal

        super.init(window: window)
        window.delegate = self

        let rootView = StickyNoteView(
            note: note,
            store: store,
            onCreateNewNote: onCreateNewNote,
            onTogglePin: { [weak self] in
                self?.applyWindowAttributes()
            },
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
        window.level = note.isPinned ? .floating : .normal
        window.title = note.displayTitle
        window.invalidateShadow()
    }

    func applyExternalState() {
        guard let window else { return }
        applyWindowAttributes()
        let target = note.frame
        if abs(window.frame.origin.x - target.origin.x) > 2 ||
           abs(window.frame.origin.y - target.origin.y) > 2 ||
           abs(window.frame.size.width - target.size.width) > 2 ||
           abs(window.frame.size.height - target.size.height) > 2 {
            isApplyingExternalFrame = true
            window.setFrame(target, display: true, animate: true)
            isApplyingExternalFrame = false
        }
    }

    func windowDidMove(_ notification: Notification) {
        guard !isApplyingExternalFrame, let window else { return }
        note.frame = window.frame
        store.scheduleSaveState()
    }

    func windowDidResize(_ notification: Notification) {
        guard !isApplyingExternalFrame, let window else { return }
        note.frame = window.frame
        store.scheduleSaveState()
    }
}
