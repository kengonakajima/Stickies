import Foundation

struct NoteChangeEvent: Codable, Sendable {
    let ts: String
    let event: String
    let source: String
    let filename: String
    var number: Int?
    var previousNumber: Int?
    var color: String?
    var previousColor: String?
    var text: String?
    var previousText: String?
    var width: Double?
    var height: Double?
    var archivePath: String?
}

/// Appends every sticky-note change as a single JSON line to `<notesDirectory>/history.jsonl`.
@MainActor
final class ChangeLogger {
    static let logFileName = "history.jsonl"

    private var logFileURL: URL
    private let encoder: JSONEncoder = {
        let e = JSONEncoder()
        e.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
        return e
    }()
    private let dateFormatter: ISO8601DateFormatter = {
        let f = ISO8601DateFormatter()
        f.timeZone = .current
        f.formatOptions = [.withInternetDateTime]
        return f
    }()

    init(directory: URL) {
        self.logFileURL = directory.appendingPathComponent(Self.logFileName)
    }

    func updateDirectory(_ directory: URL) {
        self.logFileURL = directory.appendingPathComponent(Self.logFileName)
    }

    func log(
        event: String,
        source: String,
        filename: String,
        number: Int? = nil,
        previousNumber: Int? = nil,
        color: NoteColor? = nil,
        previousColor: NoteColor? = nil,
        text: String? = nil,
        previousText: String? = nil,
        width: Double? = nil,
        height: Double? = nil,
        archivePath: String? = nil
    ) {
        let record = NoteChangeEvent(
            ts: dateFormatter.string(from: Date()),
            event: event,
            source: source,
            filename: filename,
            number: number,
            previousNumber: previousNumber,
            color: color?.rawValue,
            previousColor: previousColor?.rawValue,
            text: text,
            previousText: previousText,
            width: width,
            height: height,
            archivePath: archivePath
        )

        guard var data = try? encoder.encode(record) else { return }
        data.append(0x0A) // '\n'

        let fm = FileManager.default
        if !fm.fileExists(atPath: logFileURL.path) {
            try? data.write(to: logFileURL, options: .atomic)
            return
        }

        if let handle = try? FileHandle(forWritingTo: logFileURL) {
            defer { try? handle.close() }
            _ = try? handle.seekToEnd()
            try? handle.write(contentsOf: data)
        }
    }
}
