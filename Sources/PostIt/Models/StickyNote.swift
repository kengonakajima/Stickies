import Foundation
import CoreGraphics

struct ScreenBounds: Codable, Equatable, Sendable {
    var x: Double
    var y: Double
    var width: Double
    var height: Double
}

struct NoteWindowState: Codable, Equatable, Sendable {
    var number: Int?
    var color: NoteColor
    var x: Double
    var y: Double
    var width: Double
    var height: Double
    var isPinned: Bool

    init(
        number: Int? = nil,
        color: NoteColor = .yellow,
        x: Double = 140,
        y: Double = 520,
        width: Double = 200,
        height: Double = 150,
        isPinned: Bool = false
    ) {
        self.number = number
        self.color = color
        self.x = x
        self.y = y
        self.width = width
        self.height = height
        self.isPinned = isPinned
    }

    /// Tolerant decoding so agents can omit fields (e.g. specify only color, x, y).
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        self.number = try? c.decodeIfPresent(Int.self, forKey: .number)
        self.color = (try? c.decodeIfPresent(NoteColor.self, forKey: .color)) ?? .yellow
        self.x = (try? c.decodeIfPresent(Double.self, forKey: .x)) ?? 140
        self.y = (try? c.decodeIfPresent(Double.self, forKey: .y)) ?? 520
        self.width = max(90, (try? c.decodeIfPresent(Double.self, forKey: .width)) ?? 200)
        self.height = max(28, (try? c.decodeIfPresent(Double.self, forKey: .height)) ?? 120)
        self.isPinned = (try? c.decodeIfPresent(Bool.self, forKey: .isPinned)) ?? false
    }

    var frame: CGRect {
        CGRect(x: x, y: y, width: width, height: height)
    }

    mutating func updateFrame(_ rect: CGRect) {
        self.x = Double(rect.origin.x.rounded())
        self.y = Double(rect.origin.y.rounded())
        self.width = Double(max(90, rect.size.width.rounded()))
        self.height = Double(max(28, rect.size.height.rounded()))
    }
}

struct PostItStateFile: Codable, Equatable, Sendable {
    var version: Int
    var screen: ScreenBounds?
    var notes: [String: NoteWindowState]

    init(version: Int = 1, screen: ScreenBounds? = nil, notes: [String: NoteWindowState] = [:]) {
        self.version = version
        self.screen = screen
        self.notes = notes
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        self.version = (try? c.decodeIfPresent(Int.self, forKey: .version)) ?? 1
        self.screen = try? c.decodeIfPresent(ScreenBounds.self, forKey: .screen)
        self.notes = (try? c.decodeIfPresent([String: NoteWindowState].self, forKey: .notes)) ?? [:]
    }
}

@MainActor
final class StickyNote: ObservableObject, Identifiable {
    /// Filename (e.g. "task-1.txt") serves as stable identity.
    let id: String
    var filename: String { id }

    @Published var number: Int
    @Published var text: String
    @Published var color: NoteColor
    @Published var isPinned: Bool
    @Published var frame: CGRect

    init(filename: String, number: Int, text: String, state: NoteWindowState) {
        self.id = filename
        self.number = number
        self.text = text
        self.color = state.color
        self.isPinned = state.isPinned
        self.frame = state.frame
    }

    var windowState: NoteWindowState {
        NoteWindowState(
            number: number,
            color: color,
            x: Double(frame.origin.x.rounded()),
            y: Double(frame.origin.y.rounded()),
            width: Double(frame.size.width.rounded()),
            height: Double(frame.size.height.rounded()),
            isPinned: isPinned
        )
    }

    var displayTitle: String {
        for raw in text.components(separatedBy: .newlines) {
            let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
            if !trimmed.isEmpty {
                return trimmed
            }
        }
        return (filename as NSString).deletingPathExtension
    }

    var isEffectivelyEmpty: Bool {
        text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    /// Computes a tight default size based on text content so notes never waste screen space.
    static func recommendedSize(for text: String) -> CGSize {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.isEmpty {
            return CGSize(width: 215, height: 28)
        }
        let rawLines = trimmed.components(separatedBy: .newlines)
        let lineCount = max(1, rawLines.count)

        // Approximate visual width (CJK chars ~13.5pt, ASCII ~8pt) + left bar (18pt) + padding (20pt)
        let maxLineWidth: CGFloat = rawLines.map { line -> CGFloat in
            var w: CGFloat = 0
            for scalar in line.unicodeScalars {
                w += scalar.isASCII ? 8.2 : 13.8
            }
            return w
        }.max() ?? 120

        let width = min(300, max(150, ceil(maxLineWidth + 42)))
        let height: CGFloat = lineCount == 1
            ? 28
            : min(360, max(46, CGFloat(lineCount) * 19.5 + 12))
        return CGSize(width: width, height: height)
    }
}
