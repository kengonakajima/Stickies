import AppKit
import SwiftUI

@main
struct PostItEntry {
    static func main() {
        let app = NSApplication.shared
        let delegate = AppDelegate()
        app.delegate = delegate
        app.setActivationPolicy(.accessory)
        app.run()
    }
}

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate, NSMenuDelegate {
    private var store: NotesStore!
    private var controllers: [String: StickyWindowController] = [:]
    private var statusItem: NSStatusItem?
    private var visibilityController: VisibilityController!

    func applicationDidFinishLaunching(_ notification: Notification) {
        setupMainMenu()
        setupStatusBarItem()

        store = NotesStore()

        visibilityController = VisibilityController(
            triggerZoneProvider: { [weak self] in
                self?.currentTriggerZone() ?? .zero
            },
            keepVisibleZoneProvider: { [weak self] in
                self?.currentKeepVisibleZone() ?? .zero
            },
            onVisibilityChanged: { [weak self] visible in
                self?.applyVisibility(visible, animated: true)
            }
        )

        store.onNotesStructureChanged = { [weak self] in
            self?.reconcileWindows(animatedLayout: true)
            self?.visibilityController.triggerPeek(duration: 3.0)
        }
        store.onExternalWindowStateChanged = { [weak self] _ in
            self?.layoutAllWindowsTopRight(animated: true)
            self?.visibilityController.triggerPeek(duration: 3.0)
        }
        store.onExternalContentChanged = { [weak self] _ in
            self?.visibilityController.triggerPeek(duration: 3.0)
        }

        NotificationCenter.default.addObserver(
            self,
            selector: #selector(screenParametersDidChange),
            name: NSApplication.didChangeScreenParametersNotification,
            object: nil
        )

        reconcileWindows(animatedLayout: false)
        visibilityController.start()
        applyVisibility(visibilityController.isVisible, animated: false)
    }

    func applicationWillTerminate(_ notification: Notification) {
        visibilityController?.stop()
        store?.flushAllPendingSaves()
    }

    func applicationDidBecomeActive(_ notification: Notification) {
        visibilityController?.evaluate()
    }

    func applicationDidResignActive(_ notification: Notification) {
        visibilityController?.evaluate()
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        if controllers.isEmpty {
            createNewNote()
        } else {
            bringAllNotesToFront()
        }
        return true
    }

    @objc private func screenParametersDidChange() {
        layoutAllWindowsTopRight(animated: false)
    }

    // MARK: - Window Management & Automatic Top-Right Layout

    private func reconcileWindows(animatedLayout: Bool) {
        let desiredFilenames = Set(store.notes.map(\.filename))

        // Close windows for removed notes
        for (filename, controller) in controllers where !desiredFilenames.contains(filename) {
            controller.window?.orderOut(nil)
            controller.close()
            controllers.removeValue(forKey: filename)
        }

        // Open windows for newly added notes
        for note in store.notes where controllers[note.filename] == nil {
            let controller = StickyWindowController(
                note: note,
                store: store,
                onCreateNewNote: { [weak self] in
                    self?.createNewNote()
                },
                onArchiveNote: { [weak self] target in
                    self?.store.archiveOrDelete(target)
                },
                onRequestRelayout: { [weak self] in
                    self?.layoutAllWindowsTopRight(animated: false)
                }
            )
            controllers[note.filename] = controller
            controller.showWindow(nil)
            controller.setVisible(visibilityController.isVisible, animated: false)
        }

        layoutAllWindowsTopRight(animated: animatedLayout)
    }

    private func layoutAllWindowsTopRight(animated: Bool) {
        let screenFrame = NSScreen.main?.visibleFrame ?? CGRect(x: 0, y: 0, width: 1440, height: 900)
        let rightMargin: CGFloat = 12
        let topMargin: CGFloat = 12
        let bottomMargin: CGFloat = 16
        let verticalGap: CGFloat = 6
        let columnGap: CGFloat = 8

        let sortedNotes = store.notes.sorted { $0.number < $1.number }

        var columnRightEdge = screenFrame.maxX - rightMargin
        var cursorY = screenFrame.maxY - topMargin
        var currentColumnMaxWidth: CGFloat = 0

        for note in sortedNotes {
            let width = max(90, note.frame.size.width)
            let height = max(28, note.frame.size.height)

            // Wrap to a column to the left if this note would overflow the bottom
            if cursorY - height < screenFrame.minY + bottomMargin && currentColumnMaxWidth > 0 {
                columnRightEdge -= (currentColumnMaxWidth + columnGap)
                cursorY = screenFrame.maxY - topMargin
                currentColumnMaxWidth = 0
            }

            let originX = max(screenFrame.minX + 12, columnRightEdge - width)
            let originY = cursorY - height
            let targetFrame = CGRect(x: originX, y: originY, width: width, height: height)

            controllers[note.filename]?.applyLayoutFrame(targetFrame, animated: animated)

            cursorY = originY - verticalGap
            currentColumnMaxWidth = max(currentColumnMaxWidth, width)
        }

        store.scheduleSaveState()
    }

    /// Narrow 20px strip along the right edge of the screen to trigger reveal without blocking other apps' UI.
    private func currentTriggerZone() -> CGRect {
        let screenFrame = NSScreen.main?.visibleFrame ?? CGRect(x: 0, y: 0, width: 1440, height: 900)
        let triggerWidth: CGFloat = 20
        let lowestNoteY = store.notes.map(\.frame.minY).min() ?? screenFrame.midY
        let minY = max(screenFrame.minY, min(screenFrame.midY, lowestNoteY - 12))
        return CGRect(
            x: screenFrame.maxX - triggerWidth,
            y: minY,
            width: triggerWidth,
            height: screenFrame.maxY - minY
        )
    }

    /// Once visible, keep stickies open while the cursor moves onto any sticky note (+12px buffer).
    private func currentKeepVisibleZone() -> CGRect {
        var unionRect = currentTriggerZone()
        for note in store.notes {
            let expanded = note.frame.insetBy(dx: -12, dy: -12)
            unionRect = unionRect.union(expanded)
        }
        return unionRect
    }

    private func applyVisibility(_ visible: Bool, animated: Bool) {
        for controller in controllers.values {
            controller.setVisible(visible, animated: animated)
        }
    }

    // MARK: - Actions

    @objc func createNewNote() {
        let note = store.createNewNote()
        visibilityController.triggerPeek(duration: 4.0)
        if let controller = controllers[note.filename] {
            NSApp.activate(ignoringOtherApps: true)
            controller.setVisible(true, animated: false)
            controller.window?.makeKeyAndOrderFront(nil)
        }
    }

    @objc func bringAllNotesToFront() {
        visibilityController.triggerPeek(duration: 4.0)
        NSApp.activate(ignoringOtherApps: true)
        for note in store.notes.sorted(by: { $0.number < $1.number }) {
            controllers[note.filename]?.setVisible(true, animated: true)
            controllers[note.filename]?.window?.orderFrontRegardless()
        }
        if let first = store.notes.sorted(by: { $0.number < $1.number }).first {
            controllers[first.filename]?.window?.makeKeyAndOrderFront(nil)
        }
    }

    @objc func toggleAutoHide() {
        visibilityController.isAutoHideEnabled.toggle()
    }

    @objc func selectIdleThreshold(_ sender: NSMenuItem) {
        guard let seconds = sender.representedObject as? TimeInterval else { return }
        visibilityController.isAutoHideEnabled = true
        visibilityController.idleThreshold = seconds
    }

    @objc func openNotesFolder() {
        NSWorkspace.shared.open(store.notesDirectory)
    }

    @objc func chooseNotesFolder() {
        let panel = NSOpenPanel()
        panel.title = "付箋の保存フォルダを選択"
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.canCreateDirectories = true
        panel.allowsMultipleSelection = false
        panel.directoryURL = store.notesDirectory

        NSApp.activate(ignoringOtherApps: true)
        if panel.runModal() == .OK, let url = panel.url {
            store.changeDirectory(to: url)
        }
    }

    @objc func reloadFromDisk() {
        store.syncFromDisk()
        layoutAllWindowsTopRight(animated: true)
        visibilityController.triggerPeek(duration: 3.0)
    }

    @objc private func focusNoteFromMenu(_ sender: NSMenuItem) {
        guard let filename = sender.representedObject as? String,
              let controller = controllers[filename] else { return }
        visibilityController.triggerPeek(duration: 4.0)
        NSApp.activate(ignoringOtherApps: true)
        controller.setVisible(true, animated: false)
        controller.window?.makeKeyAndOrderFront(nil)
    }

    // MARK: - Menu Bar Status Item

    private func setupStatusBarItem() {
        let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        if let button = item.button {
            let image = NSImage(systemSymbolName: "note.text", accessibilityDescription: "PostIt")
            image?.isTemplate = true
            button.image = image
        }
        let menu = NSMenu()
        menu.delegate = self
        item.menu = menu
        self.statusItem = item
    }

    func menuNeedsUpdate(_ menu: NSMenu) {
        menu.removeAllItems()

        let newItem = NSMenuItem(title: "新規付箋", action: #selector(createNewNote), keyEquivalent: "n")
        newItem.target = self
        menu.addItem(newItem)

        let frontItem = NSMenuItem(title: "付箋を一時表示", action: #selector(bringAllNotesToFront), keyEquivalent: "")
        frontItem.target = self
        menu.addItem(frontItem)

        menu.addItem(.separator())

        // Auto-hide toggle & idle delay submenu
        let autoHideItem = NSMenuItem(
            title: "操作中は自動で隠す",
            action: #selector(toggleAutoHide),
            keyEquivalent: ""
        )
        autoHideItem.target = self
        autoHideItem.state = visibilityController.isAutoHideEnabled ? .on : .off
        menu.addItem(autoHideItem)

        let idleMenuItem = NSMenuItem(title: "無操作で再表示する時間", action: nil, keyEquivalent: "")
        let idleSubmenu = NSMenu()
        let options: [(String, TimeInterval)] = [
            ("30 秒", 30),
            ("1 分", 60),
            ("3 分", 180),
            ("5 分", 300),
            ("10 分", 600)
        ]
        for (label, sec) in options {
            let item = NSMenuItem(
                title: label,
                action: #selector(selectIdleThreshold(_:)),
                keyEquivalent: ""
            )
            item.target = self
            item.representedObject = sec
            item.state = (visibilityController.isAutoHideEnabled && abs(visibilityController.idleThreshold - sec) < 0.5) ? .on : .off
            idleSubmenu.addItem(item)
        }
        idleMenuItem.submenu = idleSubmenu
        menu.addItem(idleMenuItem)

        menu.addItem(.separator())

        if store.notes.isEmpty {
            let emptyItem = NSMenuItem(title: "付箋はありません", action: nil, keyEquivalent: "")
            emptyItem.isEnabled = false
            menu.addItem(emptyItem)
        } else {
            for note in store.notes.sorted(by: { $0.number < $1.number }) {
                let title = "#\(note.number) \(note.displayTitle.prefix(30))"
                let item = NSMenuItem(title: title, action: #selector(focusNoteFromMenu(_:)), keyEquivalent: "")
                item.target = self
                item.representedObject = note.filename
                menu.addItem(item)
            }
        }

        menu.addItem(.separator())

        let dirPath = (store.notesDirectory.path as NSString).abbreviatingWithTildeInPath
        let dirHeader = NSMenuItem(title: "フォルダ: \(dirPath)", action: nil, keyEquivalent: "")
        dirHeader.isEnabled = false
        menu.addItem(dirHeader)

        let openDirItem = NSMenuItem(title: "保存フォルダを Finder で開く", action: #selector(openNotesFolder), keyEquivalent: "")
        openDirItem.target = self
        menu.addItem(openDirItem)

        let changeDirItem = NSMenuItem(title: "保存フォルダを変更...", action: #selector(chooseNotesFolder), keyEquivalent: "")
        changeDirItem.target = self
        menu.addItem(changeDirItem)

        let reloadItem = NSMenuItem(title: "今すぐ再読み込み", action: #selector(reloadFromDisk), keyEquivalent: "r")
        reloadItem.target = self
        menu.addItem(reloadItem)

        menu.addItem(.separator())

        let quitItem = NSMenuItem(title: "PostIt を終了", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
        menu.addItem(quitItem)
    }

    // MARK: - Main App Menu (enables Cmd+N, Cmd+C/V/X/A/Z, Cmd+Q)

    private func setupMainMenu() {
        let mainMenu = NSMenu()

        // App Menu
        let appMenuItem = NSMenuItem()
        mainMenu.addItem(appMenuItem)
        let appMenu = NSMenu()
        appMenu.addItem(withTitle: "PostIt を隠す", action: #selector(NSApplication.hide(_:)), keyEquivalent: "h")
        appMenu.addItem(.separator())
        appMenu.addItem(withTitle: "PostIt を終了", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
        appMenuItem.submenu = appMenu

        // File Menu
        let fileMenuItem = NSMenuItem()
        mainMenu.addItem(fileMenuItem)
        let fileMenu = NSMenu(title: "ファイル")
        let newNote = NSMenuItem(title: "新規付箋", action: #selector(createNewNote), keyEquivalent: "n")
        newNote.target = self
        fileMenu.addItem(newNote)
        let openFolder = NSMenuItem(title: "保存フォルダを開く", action: #selector(openNotesFolder), keyEquivalent: "o")
        openFolder.target = self
        fileMenu.addItem(openFolder)
        let changeFolder = NSMenuItem(title: "保存フォルダを変更...", action: #selector(chooseNotesFolder), keyEquivalent: "")
        changeFolder.target = self
        fileMenu.addItem(changeFolder)
        fileMenuItem.submenu = fileMenu

        // Edit Menu (essential for copy/paste/undo/select all in NSTextView)
        let editMenuItem = NSMenuItem()
        mainMenu.addItem(editMenuItem)
        let editMenu = NSMenu(title: "編集")
        editMenu.addItem(withTitle: "取り消す", action: Selector(("undo:")), keyEquivalent: "z")
        editMenu.addItem(withTitle: "やり直す", action: Selector(("redo:")), keyEquivalent: "Z")
        editMenu.addItem(.separator())
        editMenu.addItem(withTitle: "カット", action: #selector(NSText.cut(_:)), keyEquivalent: "x")
        editMenu.addItem(withTitle: "コピー", action: #selector(NSText.copy(_:)), keyEquivalent: "c")
        editMenu.addItem(withTitle: "ペースト", action: #selector(NSText.paste(_:)), keyEquivalent: "v")
        editMenu.addItem(withTitle: "すべてを選択", action: #selector(NSText.selectAll(_:)), keyEquivalent: "a")
        editMenuItem.submenu = editMenu

        NSApp.mainMenu = mainMenu
    }
}
