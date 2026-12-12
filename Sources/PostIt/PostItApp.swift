import AppKit
import SwiftUI

@main
struct PostItEntry {
    static func main() {
        let app = NSApplication.shared
        let delegate = AppDelegate()
        app.delegate = delegate
        app.setActivationPolicy(.regular)
        app.run()
    }
}

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate, NSMenuDelegate {
    private var store: NotesStore!
    private var controllers: [String: StickyWindowController] = [:]
    private var statusItem: NSStatusItem?

    func applicationDidFinishLaunching(_ notification: Notification) {
        setupMainMenu()
        setupStatusBarItem()

        store = NotesStore()
        store.onNotesStructureChanged = { [weak self] in
            self?.reconcileWindows()
        }
        store.onExternalWindowStateChanged = { [weak self] note in
            self?.controllers[note.filename]?.applyExternalState()
        }

        reconcileWindows()
        NSApp.activate(ignoringOtherApps: true)
    }

    func applicationWillTerminate(_ notification: Notification) {
        store?.flushAllPendingSaves()
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        if controllers.isEmpty {
            createNewNote()
        } else {
            bringAllNotesToFront()
        }
        return true
    }

    // MARK: - Window Management

    private func reconcileWindows() {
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
                }
            )
            controllers[note.filename] = controller
            controller.showWindow(nil)
        }
    }

    @objc func createNewNote() {
        let note = store.createNewNote()
        if let controller = controllers[note.filename] {
            NSApp.activate(ignoringOtherApps: true)
            controller.window?.makeKeyAndOrderFront(nil)
        }
    }

    @objc func bringAllNotesToFront() {
        NSApp.activate(ignoringOtherApps: true)
        for note in store.notes {
            controllers[note.filename]?.window?.orderFrontRegardless()
        }
        if let first = store.notes.first {
            controllers[first.filename]?.window?.makeKeyAndOrderFront(nil)
        }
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
    }

    @objc private func focusNoteFromMenu(_ sender: NSMenuItem) {
        guard let filename = sender.representedObject as? String,
              let controller = controllers[filename] else { return }
        NSApp.activate(ignoringOtherApps: true)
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

        let frontItem = NSMenuItem(title: "すべての付箋を前面に表示", action: #selector(bringAllNotesToFront), keyEquivalent: "")
        frontItem.target = self
        menu.addItem(frontItem)

        menu.addItem(.separator())

        if store.notes.isEmpty {
            let emptyItem = NSMenuItem(title: "付箋はありません", action: nil, keyEquivalent: "")
            emptyItem.isEnabled = false
            menu.addItem(emptyItem)
        } else {
            for note in store.notes.sorted(by: { $0.number < $1.number }) {
                let prefix = note.isPinned ? "📌 " : ""
                let title = "#\(note.number) \(prefix)\(note.displayTitle.prefix(30))"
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
