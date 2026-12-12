import SwiftUI
import AppKit

/// Native drag handle view so dragging the slim left strip smoothly moves the borderless window.
private struct WindowDragHandle: NSViewRepresentable {
    func makeNSView(context: Context) -> DragHandleNSView {
        DragHandleNSView()
    }
    func updateNSView(_ nsView: DragHandleNSView, context: Context) {}

    final class DragHandleNSView: NSView {
        override func mouseDown(with event: NSEvent) {
            window?.performDrag(with: event)
        }
    }
}

struct StickyNoteView: View {
    @ObservedObject var note: StickyNote
    @ObservedObject var store: NotesStore

    var onCreateNewNote: () -> Void
    var onTogglePin: () -> Void
    var onColorChanged: (NoteColor) -> Void
    var onArchiveNote: () -> Void

    @State private var showColorPicker: Bool = false
    @State private var isHoveringSideBar: Bool = false
    @State private var isHoveringCloseBox: Bool = false

    var body: some View {
        HStack(spacing: 0) {
            slimLeftBar

            StickyTextEditor(text: $note.text) { _ in
                store.scheduleSaveContent(for: note)
            }
        }
        .background(note.color.backgroundColor)
        .clipShape(RoundedRectangle(cornerRadius: 2))
        .overlay(
            RoundedRectangle(cornerRadius: 2)
                .stroke(Color.black.opacity(0.14), lineWidth: 0.75)
        )
        .contextMenu {
            Button("新規付箋 (⌘N)") {
                onCreateNewNote()
            }
            Divider()
            Menu("付箋の色") {
                ForEach(NoteColor.allCases, id: \.self) { color in
                    Button {
                        note.color = color
                        onColorChanged(color)
                        store.scheduleSaveState()
                    } label: {
                        Text(note.color == color ? "✓ \(color.displayName)" : color.displayName)
                    }
                }
            }
            Button(note.isPinned ? "最前面表示を解除" : "常に最前面に表示") {
                note.isPinned.toggle()
                onTogglePin()
                store.scheduleSaveState()
            }
            Divider()
            Button("Finder でファイルを表示") {
                let url = store.fileURL(for: note.filename)
                NSWorkspace.shared.activateFileViewerSelecting([url])
            }
            Button(note.isEffectivelyEmpty ? "この付箋を削除" : "完了して消す (archive/ へ移動)") {
                onArchiveNote()
            }
        }
    }

    // MARK: - Vertical Slim Left Bar (width: 18pt)

    private var slimLeftBar: some View {
        GeometryReader { geo in
            let height = geo.size.height
            ZStack {
                note.color.headerColor
                WindowDragHandle()

                VStack(spacing: 1) {
                    // Small square close/archive button at top-left
                    Button {
                        onArchiveNote()
                    } label: {
                        Rectangle()
                            .fill(isHoveringCloseBox ? Color.black.opacity(0.32) : Color.clear)
                            .frame(width: 7, height: 7)
                            .overlay(
                                Rectangle()
                                    .stroke(Color.black.opacity(isHoveringCloseBox ? 0.65 : 0.42), lineWidth: 1)
                            )
                            .frame(width: 12, height: 11)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .onHover { isHoveringCloseBox = $0 }
                    .help(note.isEffectivelyEmpty ? "閉じる（削除）" : "完了して消す（archive/ へ移動）")

                    // Stable note number badge (passes drag through to WindowDragHandle)
                    Text("\(note.number)")
                        .font(.system(size: 8.5, weight: .bold, design: .monospaced))
                        .foregroundColor(note.isPinned ? note.color.accentColor : Color.black.opacity(0.52))
                        .lineLimit(1)
                        .minimumScaleFactor(0.7)
                        .allowsHitTesting(false)

                    Spacer(minLength: 0)

                    // Show extra controls when there is enough vertical room
                    if height >= 84 && (isHoveringSideBar || showColorPicker) {
                        Button {
                            onCreateNewNote()
                        } label: {
                            Image(systemName: "plus")
                                .font(.system(size: 8, weight: .bold))
                                .foregroundColor(Color.black.opacity(0.55))
                                .frame(width: 14, height: 13)
                                .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .help("新規付箋 (⌘N)")
                    }

                    if height >= 66 && (isHoveringSideBar || showColorPicker) {
                        Button {
                            showColorPicker.toggle()
                        } label: {
                            Circle()
                                .fill(note.color.swatchColor)
                                .frame(width: 8, height: 8)
                                .overlay(Circle().stroke(Color.black.opacity(0.35), lineWidth: 0.75))
                                .frame(width: 14, height: 13)
                                .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .help("色を変更")
                        .popover(isPresented: $showColorPicker, arrowEdge: .trailing) {
                            HStack(spacing: 7) {
                                ForEach(NoteColor.allCases, id: \.self) { color in
                                    Button {
                                        note.color = color
                                        onColorChanged(color)
                                        store.scheduleSaveState()
                                        showColorPicker = false
                                    } label: {
                                        Circle()
                                            .fill(color.swatchColor)
                                            .frame(width: 18, height: 18)
                                            .overlay(
                                                Circle().stroke(
                                                    note.color == color ? Color.black.opacity(0.75) : Color.black.opacity(0.2),
                                                    lineWidth: note.color == color ? 2 : 1
                                                )
                                            )
                                    }
                                    .buttonStyle(.plain)
                                    .help(color.displayName)
                                }
                            }
                            .padding(8)
                        }
                    }

                    if height >= 48 && (isHoveringSideBar || note.isPinned) {
                        Button {
                            note.isPinned.toggle()
                            onTogglePin()
                            store.scheduleSaveState()
                        } label: {
                            Image(systemName: note.isPinned ? "pin.fill" : "pin")
                                .font(.system(size: 7.5, weight: .semibold))
                                .foregroundColor(note.isPinned ? note.color.accentColor : Color.black.opacity(0.5))
                                .frame(width: 14, height: 12)
                                .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .help(note.isPinned ? "最前面表示を解除" : "常に最前面に表示")
                    }
                }
                .padding(.vertical, 2)
            }
        }
        .frame(width: 18)
        .onHover { hovering in
            isHoveringSideBar = hovering
        }
    }
}
