#if DEBUG || LOOM_BENCH
import Cocoa
import HostedRows
import TGUIKit

enum ChatCompactFrameGolden {
    typealias Fields = [(name: String, value: String)]

    static var isCheckEnabled: Bool {
        ProcessInfo.processInfo.environment["SCREENLAB_COMPACT_GOLDEN"] == "check"
    }

    static var isRecordEnabled: Bool {
        ProcessInfo.processInfo.environment["SCREENLAB_COMPACT_GOLDEN"] == "record"
    }

    private static let ignoredEnvironment = ["CHECK", "LEGACY", "NO_COMPACT", "RENDER", "HOLD", "GOLDEN", "REPO", "DRAWN_COUNTS", "LEAKS", "DRAWN_VERIFY", "FRAMES", "DUMP", "DARK"]

    static func key(scene: String) -> String {
        let environment = ProcessInfo.processInfo.environment
            .filter { $0.key.hasPrefix("SCREENLAB_") && !ignoredEnvironment.contains(where: $0.key.contains) }
            .sorted { $0.key < $1.key }
            .map { "\($0.key)=\($0.value)" }
        return ([scene] + environment).joined(separator: " ")
    }

    static var directory: URL {
        if let repo = ProcessInfo.processInfo.environment["SCREENLAB_REPO"] {
            return URL(fileURLWithPath: repo).appendingPathComponent("packages/ChatUI/Fixtures/CompactFrames")
        }
        return URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("Fixtures/CompactFrames")
    }

    static func url(key: String) -> URL {
        var hash: UInt64 = 0xcbf29ce484222325
        for byte in key.utf8 {
            hash ^= UInt64(byte)
            hash = hash &* 0x100000001b3
        }
        return directory.appendingPathComponent(String(format: "%016llx.txt", hash))
    }

    static func rowKey(_ row: ChatHistoryMessageRow) -> String {
        let ids = row.messages.map { "\($0.id.id)" }.joined(separator: ",")
        return "\(type(of: row))#\(ids.isEmpty ? "\(row.stableId)" : ids)"
    }

    static func describe(_ rect: CGRect?) -> String {
        rect.map { "\($0)" } ?? "nil"
    }

    static func describe(_ text: ChatLoomTextBubble.Text?) -> String {
        text.map { "\($0.origin) \($0.drawingSize)" } ?? "nil"
    }

    static func describe(_ parts: [ChatLoomTextBubble.Part]) -> String {
        parts.map { "\($0.suffix)\($0.text.origin)\($0.text.drawingSize)" }.sorted().joined(separator: ";")
    }

    static func describe(_ frames: [CGRect]) -> String {
        frames.map { "\($0)" }.sorted().joined(separator: ";")
    }

    static func describe(_ regions: [(region: ChatLoomTextBubble.Region, frame: CGRect)]) -> String {
        regions.map { "\($0.region.rawValue)\($0.frame)" }.sorted().joined(separator: ";")
    }

    static func snapshot(_ row: ChatHistoryMessageRow, width: CGFloat) -> Fields {
        var fields: Fields = [("height", "\(row.height)"), ("bubble", describe(row.drawnBubbleFrame(rowWidth: width)))]
        func add(_ name: String, _ value: String) { fields.append((name, value)) }
        if let layout = row.textRowLayout(width: width, textOffset: 0) {
            add("text.backdrop", describe(layout.backdrop.frame))
            add("text.slice", layout.backdrop.slice)
            add("text.body", describe(layout.body))
            add("text.time", describe(layout.time))
            add("text.edit", describe(layout.edit))
            add("text.state", describe(layout.state?.frame))
            add("text.read", describe(layout.read?.frame))
            add("text.stamp", describe(layout.stamp))
            add("text.isList", "\(layout.isList)")
            add("text.parts", describe(layout.extras.parts))
            add("text.marks", describe(layout.extras.marks.map(\.frame)))
            add("text.boxes", describe(layout.extras.boxes.map(\.frame)))
            add("text.reactions", describe(layout.extras.reactions))
            add("text.regions", describe(layout.extras.regions))
            add("text.runs", describe(layout.extras.textRuns.map(\.frame)))
            add("chrome.parts", describe(layout.chrome.parts))
            add("chrome.marks", describe(layout.chrome.marks.map(\.frame)))
            add("chrome.boxes", describe(layout.chrome.boxes.map(\.frame)))
            add("chrome.avatars", layout.chrome.avatars.map { "\($0.name)\($0.frame)" }.joined(separator: ";"))
            add("chrome.dots", describe(layout.chrome.dots.map(\.frame)))
            add("chrome.spinners", describe(layout.chrome.spinners.map(\.frame)))
            add("chrome.share", describe(layout.chrome.share?.frame))
            add("chrome.factCheck", describe(layout.chrome.factCheck?.frame))
            add("chrome.clock", describe(layout.chrome.clock?.frame))
            add("chrome.regions", describe(layout.chrome.regions))
            add("chrome.stamp", describe(layout.chrome.stamp))
            add("all.parts", describe((layout.extras.parts + layout.chrome.parts).map { CGRect(origin: $0.text.origin, size: $0.text.drawingSize) }))
            add("all.marks", describe((layout.extras.marks + layout.chrome.marks).map(\.frame)))
            add("all.boxes", describe((layout.extras.boxes + layout.chrome.boxes).map(\.frame)))
        }
        if let visual = row.visualLayout {
            add("visual.geometry", "\(visual.geometry)")
            add("visual.cells", describe(visual.cells.map(\.frame)))
            add("visual.backdrop", describe(visual.backdrop?.frame))
            add("visual.marks", describe(visual.marks.map(\.frame)))
            add("visual.date", "\(visual.date.layoutSize)")
            add("visual.caption", visual.caption.map { "\($0.layoutSize)" } ?? "nil")
        }
        if let audio = row.audioRow(width: width, live: nil) {
            add("audio.kind", audio.kind.rawValue)
            add("audio.content", describe(audio.content))
            add("audio.stamp", describe(audio.stampFrame))
            add("audio.entries", audio.entries.map { "\($0.suffix)\($0.text.origin)\($0.text.drawingSize)" }.joined(separator: ";"))
            add("audio.marks", describe(audio.marks.map(\.frame)))
            add("audio.boxes", describe(audio.boxes.map(\.frame)))
            add("audio.reactions", describe(audio.reactions))
            add("audio.regions", describe(audio.regions))
        }
        if let reply = row.compactReply {
            add("reply", describe(reply.frame))
        }
        if let card = row as? ChatCompactCardItem, let geometry = card.geometry {
            add("card.geometry", "\(geometry)")
        }
        if let sticker = row as? ChatCompactStickerLocationRow {
            add("sticker.geometry", "\(sticker.geometry.height) \(sticker.geometry.bubble) \(sticker.geometry.content) \(sticker.geometry.stamp)")
        }
        return fields
    }

    static func load(key: String) -> [String: [String: String]]? {
        guard let text = try? String(contentsOf: url(key: key), encoding: .utf8) else { return nil }
        var rows: [String: [String: String]] = [:]
        for line in text.split(separator: "\n").dropFirst() {
            let parts = line.split(separator: "\t", omittingEmptySubsequences: false)
            guard let row = parts.first else { continue }
            var fields: [String: String] = [:]
            for part in parts.dropFirst() {
                guard let separator = part.firstIndex(of: "=") else { continue }
                fields[String(part[..<separator])] = String(part[part.index(after: separator)...])
            }
            rows[String(row)] = fields
        }
        return rows
    }

    static func compactRows(_ items: [HostedRowItem]) -> [ChatHistoryMessageRow] {
        items.compactMap { item in
            guard ChatLoomHistoryList.isCompactMessageRow(item) else { return nil }
            return item as? ChatHistoryMessageRow
        }
    }

    static func recordMissing(_ items: [HostedRowItem], width: CGFloat, scene: String) {
        let key = key(scene: scene)
        let target = url(key: key)
        guard load(key: key) == nil else {
            print("compact-golden kept existing fixture \(target.lastPathComponent) for \(key)")
            return
        }
        let rows = compactRows(items).map { row in
            ([rowKey(row)] + snapshot(row, width: width).map { "\($0.name)=\($0.value)" }).joined(separator: "\t")
        }
        do {
            try (["key \(key)"] + rows).joined(separator: "\n").appending("\n").write(to: target, atomically: true, encoding: .utf8)
            print("compact-golden recorded \(rows.count) rows fixture \(target.lastPathComponent) for \(key)")
        } catch {
            print("compact-golden could not write \(target.path): \(error)")
        }
    }

    @discardableResult
    static func check(_ items: [HostedRowItem], width: CGFloat, scene: String) -> Int {
        let key = key(scene: scene)
        guard let golden = load(key: key) else {
            print("compact-golden missing fixture \(url(key: key).lastPathComponent) for \(key)")
            return 1
        }
        var rows = 0
        var fields = 0
        var mismatched = 0
        var seen = Set<String>()
        for row in compactRows(items) {
            let name = rowKey(row)
            seen.insert(name)
            guard let expected = golden[name] else {
                mismatched += 1
                print("compact-golden \(name): row not in fixture")
                continue
            }
            rows += 1
            var diffs: [String] = []
            for (field, value) in snapshot(row, width: width) {
                guard let recorded = expected[field] else { continue }
                fields += 1
                if recorded != value { diffs.append("\(field) compact=\(value) golden=\(recorded)") }
            }
            if !diffs.isEmpty {
                mismatched += 1
                print("compact-golden \(name): " + diffs.joined(separator: "; "))
            }
        }
        let absent = Set(golden.keys).subtracting(seen)
        for name in absent.sorted() { print("compact-golden \(name): fixture row not built") }
        mismatched += absent.count
        print("compact-golden checked \(rows) fields \(fields) mismatched \(mismatched) fixture \(url(key: key).lastPathComponent)")
        return mismatched
    }
}
#endif
