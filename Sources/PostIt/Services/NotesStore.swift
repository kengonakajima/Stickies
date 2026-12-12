import Foundation
import AppKit

@MainActor
final class NotesStore: ObservableObject {
    static let defaultDirectoryKey = "PostIt.NotesDirectoryPath"
    static let stateFileName = ".postit-state.json"

    @Published private(set) var notesDirectory: URL
    @Published private(set) var notes: [StickyNote] = []

    /// Callback invoked when notes are added, removed, or their external window metadata changes.
    var onNotesStructureChanged: (() -> Void)?
    var onExternalWindowStateChanged: ((StickyNote) -> Void)?
    var onExternalContentChanged: ((StickyNote) -> Void)?

    private var watcher: DirectoryWatcher?
    private let logger: ChangeLogger
    private var pendingContentSaves: [String: Task<Void, Never>] = [:]
    private var pendingStateSave: Task<Void, Never>?

    private var lastWrittenMarkdown: [String: String] = [:]
    private var lastDiskModDate: [String: Date] = [:]
    private var lastWrittenStateData: Data?
    private var lastStateModDate: Date?
    private var lastLoggedColor: [String: NoteColor] = [:]
    private var lastLoggedSize: [String: CGSize] = [:]
    /// Keeps state entries written to .postit-state.json for files that are about to be created by an agent.
    private var stagedExternalStates: [String: NoteWindowState] = [:]

    private let encoder: JSONEncoder = {
        let e = JSONEncoder()
        e.outputFormatting = [.prettyPrinted, .sortedKeys]
        return e
    }()
    private let decoder = JSONDecoder()

    init() {
        let initialURL = Self.resolveInitialDirectory()
        self.notesDirectory = initialURL
        self.logger = ChangeLogger(directory: initialURL)
        ensureDirectoryExists(initialURL)
        seedWelcomeNoteIfEmpty()
        loadAllFromDisk()
        startWatching()
    }

    private static func resolveInitialDirectory() -> URL {
        if let saved = UserDefaults.standard.string(forKey: defaultDirectoryKey), !saved.isEmpty {
            return URL(fileURLWithPath: saved, isDirectory: true)
        }
        let home = FileManager.default.homeDirectoryForCurrentUser
        return home.appendingPathComponent(".postit", isDirectory: true)
    }

    var stateFileURL: URL {
        notesDirectory.appendingPathComponent(Self.stateFileName)
    }

    func fileURL(for filename: String) -> URL {
        notesDirectory.appendingPathComponent(filename)
    }

    func changeDirectory(to newURL: URL) {
        flushAllPendingSaves()
        watcher?.stop()

        UserDefaults.standard.set(newURL.path, forKey: Self.defaultDirectoryKey)
        self.notesDirectory = newURL
        logger.updateDirectory(newURL)
        ensureDirectoryExists(newURL)

        notes.removeAll()
        lastWrittenMarkdown.removeAll()
        lastDiskModDate.removeAll()
        lastWrittenStateData = nil
        lastStateModDate = nil
        lastLoggedColor.removeAll()
        lastLoggedSize.removeAll()

        seedWelcomeNoteIfEmpty()
        loadAllFromDisk()
        startWatching()
        onNotesStructureChanged?()
    }

    private func ensureDirectoryExists(_ url: URL) {
        try? FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
    }

    private func startWatching() {
        let watcher = DirectoryWatcher { [weak self] in
            self?.syncFromDisk()
        }
        watcher.start(watching: notesDirectory)
        self.watcher = watcher
    }

    // MARK: - Creating, Updating, Archiving

    @discardableResult
    func createNewNote(color: NoteColor? = nil, initialText: String = "") -> StickyNote {
        let filename = generateUniqueFilename()
        let chosenColor = color ?? nextPaletteColor()
        let size = StickyNote.recommendedSize(for: initialText)
        let state = NoteWindowState(
            color: chosenColor,
            x: 0,
            y: 0,
            width: Double(size.width),
            height: Double(size.height),
            isPinned: true
        )

        let number = nextAvailableNumber(used: Set(notes.map(\.number)))
        let note = StickyNote(filename: filename, number: number, text: initialText, state: state)
        notes.append(note)

        writeMarkdownImmediately(for: note, logEdit: false)
        lastLoggedColor[filename] = note.color
        lastLoggedSize[filename] = note.frame.size
        logger.log(
            event: "create",
            source: "app",
            filename: filename,
            number: number,
            color: note.color,
            text: initialText,
            width: Double(note.frame.size.width.rounded()),
            height: Double(note.frame.size.height.rounded())
        )
        writeStateImmediately()
        onNotesStructureChanged?()
        return note
    }

    func scheduleSaveContent(for note: StickyNote) {
        let filename = note.filename
        pendingContentSaves[filename]?.cancel()
        pendingContentSaves[filename] = Task { [weak self] in
            try? await Task.sleep(nanoseconds: 300_000_000) // 0.3s debounce
            guard !Task.isCancelled else { return }
            self?.writeMarkdownImmediately(for: note)
        }
    }

    func scheduleSaveState() {
        pendingStateSave?.cancel()
        pendingStateSave = Task { [weak self] in
            try? await Task.sleep(nanoseconds: 250_000_000) // 0.25s debounce
            guard !Task.isCancelled else { return }
            self?.writeStateImmediately()
        }
    }

    func flushAllPendingSaves() {
        for (_, task) in pendingContentSaves {
            task.cancel()
        }
        pendingContentSaves.removeAll()
        pendingStateSave?.cancel()
        pendingStateSave = nil

        for note in notes {
            writeMarkdownImmediately(for: note)
        }
        writeStateImmediately()
    }

    func archiveOrDelete(_ note: StickyNote) {
        let filename = note.filename
        pendingContentSaves[filename]?.cancel()
        pendingContentSaves.removeValue(forKey: filename)

        let sourceURL = fileURL(for: filename)
        let fm = FileManager.default

        if note.isEffectivelyEmpty {
            try? fm.removeItem(at: sourceURL)
            logger.log(
                event: "delete",
                source: "app",
                filename: filename,
                number: note.number,
                color: note.color,
                text: note.text
            )
        } else {
            let archiveDir = notesDirectory.appendingPathComponent("archive", isDirectory: true)
            try? fm.createDirectory(at: archiveDir, withIntermediateDirectories: true)
            var destURL = archiveDir.appendingPathComponent(filename)
            if fm.fileExists(atPath: destURL.path) {
                let stem = (filename as NSString).deletingPathExtension
                let ext = (filename as NSString).pathExtension
                let stamp = Int(Date().timeIntervalSince1970)
                destURL = archiveDir.appendingPathComponent("\(stem)-\(stamp).\(ext.isEmpty ? "txt" : ext)")
            }
            try? fm.moveItem(at: sourceURL, to: destURL)
            logger.log(
                event: "archive",
                source: "app",
                filename: filename,
                number: note.number,
                color: note.color,
                text: note.text,
                archivePath: destURL.lastPathComponent
            )
        }

        notes.removeAll { $0.filename == filename }
        lastWrittenMarkdown.removeValue(forKey: filename)
        lastDiskModDate.removeValue(forKey: filename)
        lastLoggedColor.removeValue(forKey: filename)
        lastLoggedSize.removeValue(forKey: filename)
        writeStateImmediately()
        onNotesStructureChanged?()
    }

    // MARK: - Disk I/O & Bidirectional Sync

    private func loadAllFromDisk() {
        let stateFile = readStateFileFromDisk()
        let noteFiles = listNoteFilenames()

        var loaded: [StickyNote] = []
        var usedNumbers = Set<Int>()
        // First reserve numbers explicitly saved in .postit-state.json
        for filename in noteFiles {
            if let num = stateFile.notes[filename]?.number, num > 0 {
                usedNumbers.insert(num)
            }
        }
        for filename in noteFiles {
            let url = fileURL(for: filename)
            guard let content = try? String(contentsOf: url, encoding: .utf8) else { continue }
            let size = StickyNote.recommendedSize(for: content)
            let state = stateFile.notes[filename] ?? NoteWindowState(
                color: .yellow,
                width: Double(size.width),
                height: Double(size.height),
                isPinned: true
            )
            let number: Int
            if let savedNum = state.number, savedNum > 0 {
                number = savedNum
            } else {
                number = nextAvailableNumber(used: usedNumbers)
                usedNumbers.insert(number)
            }
            let note = StickyNote(filename: filename, number: number, text: content, state: state)
            loaded.append(note)
            lastWrittenMarkdown[filename] = content
            lastDiskModDate[filename] = modificationDate(of: url)
            lastLoggedColor[filename] = note.color
            lastLoggedSize[filename] = note.frame.size
        }

        self.notes = loaded
        if !loaded.isEmpty {
            writeStateImmediately()
        }
    }

    func syncFromDisk() {
        let diskFiles = Set(listNoteFilenames())
        let currentFiles = Set(notes.map(\.filename))
        var structureChanged = false

        // 1. Check if .postit-state.json was modified externally (compare raw bytes so sub-second edits are never missed)
        var externalStateMap: [String: NoteWindowState]? = nil
        if let rawData = try? Data(contentsOf: stateFileURL), rawData != lastWrittenStateData {
            if let decoded = try? decoder.decode(PostItStateFile.self, from: rawData) {
                externalStateMap = decoded.notes
                lastWrittenStateData = rawData
                lastStateModDate = modificationDate(of: stateFileURL)
                // Preserve entries for files not yet created on disk so batch agent writes never race
                for (fname, st) in decoded.notes where !diskFiles.contains(fname) {
                    stagedExternalStates[fname] = st
                }
            }
        }

        // 2. Remove notes whose files disappeared or were archived externally
        let removed = currentFiles.subtracting(diskFiles)
        if !removed.isEmpty {
            for note in notes where removed.contains(note.filename) {
                let archivedURL = notesDirectory.appendingPathComponent("archive", isDirectory: true).appendingPathComponent(note.filename)
                let wasArchived = FileManager.default.fileExists(atPath: archivedURL.path)
                logger.log(
                    event: wasArchived ? "archive" : "delete",
                    source: "external",
                    filename: note.filename,
                    number: note.number,
                    color: note.color,
                    text: note.text,
                    archivePath: wasArchived ? note.filename : nil
                )
            }
            for filename in removed {
                pendingContentSaves[filename]?.cancel()
                pendingContentSaves.removeValue(forKey: filename)
                lastWrittenMarkdown.removeValue(forKey: filename)
                lastDiskModDate.removeValue(forKey: filename)
                lastLoggedColor.removeValue(forKey: filename)
                lastLoggedSize.removeValue(forKey: filename)
            }
            notes.removeAll { removed.contains($0.filename) }
            structureChanged = true
        }

        // 3. Add newly created note files (e.g. created by an agent or external editor)
        let added = diskFiles.subtracting(currentFiles).sorted()
        if !added.isEmpty {
            let stateMap = externalStateMap ?? readStateFileFromDisk().notes
            var usedNumbers = Set(notes.map(\.number))
            for filename in added {
                let url = fileURL(for: filename)
                guard let content = try? String(contentsOf: url, encoding: .utf8) else { continue }
                let staged = stagedExternalStates.removeValue(forKey: filename)
                let size = StickyNote.recommendedSize(for: content)
                let state = stateMap[filename] ?? staged ?? NoteWindowState(
                    color: nextPaletteColor(),
                    width: Double(size.width),
                    height: Double(size.height),
                    isPinned: true
                )
                let number: Int
                if let specified = state.number, specified > 0, !usedNumbers.contains(specified) {
                    number = specified
                } else {
                    number = nextAvailableNumber(used: usedNumbers)
                }
                usedNumbers.insert(number)
                let note = StickyNote(filename: filename, number: number, text: content, state: state)
                notes.append(note)
                lastWrittenMarkdown[filename] = content
                lastDiskModDate[filename] = modificationDate(of: url)
                lastLoggedColor[filename] = note.color
                lastLoggedSize[filename] = note.frame.size
                logger.log(
                    event: "create",
                    source: "external",
                    filename: filename,
                    number: number,
                    color: note.color,
                    text: content,
                    width: Double(note.frame.size.width.rounded()),
                    height: Double(note.frame.size.height.rounded())
                )
                structureChanged = true
            }
        }

        // 4. Reload modified note files if they differ from what we last wrote / currently hold
        for note in notes {
            let filename = note.filename
            // Skip if user has an unsaved debounced edit in flight for this note
            if pendingContentSaves[filename] != nil { continue }

            let url = fileURL(for: filename)
            if let diskContent = try? String(contentsOf: url, encoding: .utf8) {
                if diskContent != lastWrittenMarkdown[filename] && diskContent != note.text {
                    let prevText = note.text
                    note.text = diskContent
                    lastWrittenMarkdown[filename] = diskContent
                    lastDiskModDate[filename] = modificationDate(of: url)
                    logger.log(
                        event: "edit",
                        source: "external",
                        filename: filename,
                        number: note.number,
                        text: diskContent,
                        previousText: prevText
                    )
                    onExternalContentChanged?(note)
                }
            }

            // Apply external state changes (e.g. agent changed color, number, or pin status)
            if let extState = externalStateMap?[filename] {
                var windowChanged = false
                if let extNum = extState.number, extNum > 0, note.number != extNum {
                    let prevNum = note.number
                    note.number = extNum
                    logger.log(
                        event: "number",
                        source: "external",
                        filename: filename,
                        number: extNum,
                        previousNumber: prevNum
                    )
                    windowChanged = true
                }
                if note.color != extState.color {
                    let prevColor = note.color
                    note.color = extState.color
                    lastLoggedColor[filename] = extState.color
                    logger.log(
                        event: "color",
                        source: "external",
                        filename: filename,
                        number: note.number,
                        color: extState.color,
                        previousColor: prevColor
                    )
                    windowChanged = true
                }
                if note.isPinned != extState.isPinned {
                    note.isPinned = extState.isPinned
                    windowChanged = true
                }
                let extFrame = extState.frame
                if abs(note.frame.origin.x - extFrame.origin.x) > 2 ||
                   abs(note.frame.origin.y - extFrame.origin.y) > 2 ||
                   abs(note.frame.size.width - extFrame.size.width) > 2 ||
                   abs(note.frame.size.height - extFrame.size.height) > 2 {
                    let sizeChanged = abs(note.frame.size.width - extFrame.size.width) > 2 ||
                                      abs(note.frame.size.height - extFrame.size.height) > 2
                    note.frame = extFrame
                    if sizeChanged {
                        lastLoggedSize[filename] = extFrame.size
                        logger.log(
                            event: "resize",
                            source: "external",
                            filename: filename,
                            number: note.number,
                            width: Double(extFrame.size.width.rounded()),
                            height: Double(extFrame.size.height.rounded())
                        )
                    }
                    windowChanged = true
                }
                if windowChanged {
                    onExternalWindowStateChanged?(note)
                }
            }
        }

        if structureChanged {
            writeStateImmediately()
            onNotesStructureChanged?()
        }
    }

    private func writeMarkdownImmediately(for note: StickyNote, logEdit: Bool = true) {
        let filename = note.filename
        pendingContentSaves.removeValue(forKey: filename)

        let content = note.text
        let url = fileURL(for: filename)
        let previous = lastWrittenMarkdown[filename]
        if previous == content, FileManager.default.fileExists(atPath: url.path) {
            return
        }

        do {
            try content.write(to: url, atomically: true, encoding: .utf8)
            lastWrittenMarkdown[filename] = content
            lastDiskModDate[filename] = modificationDate(of: url)
            if logEdit, let previous, previous != content {
                logger.log(
                    event: "edit",
                    source: "app",
                    filename: filename,
                    number: note.number,
                    text: content,
                    previousText: previous
                )
            }
        } catch {
            NSLog("PostIt: failed to write \(filename): \(error.localizedDescription)")
        }
    }

    private func currentScreenBounds() -> ScreenBounds? {
        guard let visible = NSScreen.main?.visibleFrame else { return nil }
        return ScreenBounds(
            x: Double(visible.origin.x.rounded()),
            y: Double(visible.origin.y.rounded()),
            width: Double(visible.size.width.rounded()),
            height: Double(visible.size.height.rounded())
        )
    }

    private func writeStateImmediately() {
        pendingStateSave = nil
        var stateFile = PostItStateFile(version: 1, screen: currentScreenBounds(), notes: stagedExternalStates)
        for note in notes {
            let filename = note.filename
            if let prevColor = lastLoggedColor[filename], prevColor != note.color {
                lastLoggedColor[filename] = note.color
                logger.log(
                    event: "color",
                    source: "app",
                    filename: filename,
                    number: note.number,
                    color: note.color,
                    previousColor: prevColor
                )
            }
            if let prevSize = lastLoggedSize[filename],
               abs(prevSize.width - note.frame.size.width) > 2 || abs(prevSize.height - note.frame.size.height) > 2 {
                lastLoggedSize[filename] = note.frame.size
                logger.log(
                    event: "resize",
                    source: "app",
                    filename: filename,
                    number: note.number,
                    width: Double(note.frame.size.width.rounded()),
                    height: Double(note.frame.size.height.rounded())
                )
            }
            stateFile.notes[filename] = note.windowState
        }

        do {
            let data = try encoder.encode(stateFile)
            if data == lastWrittenStateData, FileManager.default.fileExists(atPath: stateFileURL.path) {
                return
            }
            try data.write(to: stateFileURL, options: .atomic)
            lastWrittenStateData = data
            lastStateModDate = modificationDate(of: stateFileURL)
        } catch {
            NSLog("PostIt: failed to write state file: \(error.localizedDescription)")
        }
    }

    private func readStateFileFromDisk() -> PostItStateFile {
        guard let data = try? Data(contentsOf: stateFileURL) else {
            return PostItStateFile()
        }
        lastWrittenStateData = data
        lastStateModDate = modificationDate(of: stateFileURL)
        return (try? decoder.decode(PostItStateFile.self, from: data)) ?? PostItStateFile()
    }

    private func listNoteFilenames() -> [String] {
        guard let entries = try? FileManager.default.contentsOfDirectory(
            at: notesDirectory,
            includingPropertiesForKeys: [.isRegularFileKey],
            options: [.skipsHiddenFiles]
        ) else {
            return []
        }

        let allowedExtensions: Set<String> = ["txt", "md"]
        return entries.compactMap { url -> String? in
            guard allowedExtensions.contains(url.pathExtension.lowercased()) else { return nil }
            let values = try? url.resourceValues(forKeys: [.isRegularFileKey])
            guard values?.isRegularFile == true else { return nil }
            return url.lastPathComponent
        }.sorted()
    }

    private func modificationDate(of url: URL) -> Date? {
        (try? FileManager.default.attributesOfItem(atPath: url.path)[.modificationDate]) as? Date
    }

    // MARK: - Helpers

    private func seedWelcomeNoteIfEmpty() {
        guard listNoteFilenames().isEmpty else { return }
        let sample = """
        PostIt へようこそ

        1枚の付箋 = 1つの TODO / メモです。
        終わったら左上の小さな四角をクリックして消せます（archive/ へ退避）。

        ~/.postit/*.txt をエージェントから直接追加・編集・削除できます。
        """
        let url = fileURL(for: "welcome.txt")
        try? (sample + "\n").write(to: url, atomically: true, encoding: .utf8)
    }

    private func generateUniqueFilename() -> String {
        let formatter = DateFormatter()
        formatter.dateFormat = "yyyy-MM-dd-HHmmss"
        let base = "note-\(formatter.string(from: Date()))"
        var candidate = "\(base).txt"
        var counter = 2
        while FileManager.default.fileExists(atPath: fileURL(for: candidate).path) {
            candidate = "\(base)-\(counter).txt"
            counter += 1
        }
        return candidate
    }

    private func nextAvailableNumber(used: Set<Int>) -> Int {
        var n = 1
        while used.contains(n) {
            n += 1
        }
        return n
    }

    private func nextPaletteColor() -> NoteColor {
        let order: [NoteColor] = [.yellow, .blue, .pink, .green, .purple, .red, .white]
        return order[notes.count % order.count]
    }

    private func nextCascadeState(color: NoteColor, existingFrames: [CGRect]? = nil) -> NoteWindowState {
        let frames = existingFrames ?? notes.map(\.frame)
        let screenFrame = NSScreen.main?.visibleFrame ?? CGRect(x: 0, y: 0, width: 1440, height: 900)
        let width: CGFloat = 200
        let height: CGFloat = 150

        let startX = screenFrame.maxX - width - 48
        let startY = screenFrame.maxY - height - 48
        let step: CGFloat = 28

        var candidate = CGRect(x: startX, y: startY, width: width, height: height)
        for i in 0..<12 {
            let offset = CGFloat(i) * step
            let x = max(screenFrame.minX + 40, startX - offset)
            let y = max(screenFrame.minY + 40, startY - offset)
            let rect = CGRect(x: x, y: y, width: width, height: height)
            let overlaps = frames.contains { existing in
                abs(existing.origin.x - rect.origin.x) < 20 && abs(existing.origin.y - rect.origin.y) < 20
            }
            if !overlaps {
                candidate = rect
                break
            }
        }

        return NoteWindowState(
            color: color,
            x: Double(candidate.origin.x),
            y: Double(candidate.origin.y),
            width: Double(candidate.size.width),
            height: Double(candidate.size.height),
            isPinned: false
        )
    }
}
