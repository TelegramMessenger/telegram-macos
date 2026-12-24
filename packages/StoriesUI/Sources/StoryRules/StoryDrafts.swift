import Foundation

package struct StoryDraft<Adjustments: Codable, DualVideo: Codable & Equatable>: Codable {
    package struct Collage: Codable {
        package struct Tile: Codable {
            package let filename: String
            package let trim: ClosedRange<Double>?
            package let framing: StoryCollageFraming?
            package let volume: Float?
        }

        package let rows: [Int]
        package let tiles: [Tile]
    }

    package struct Soundtrack: Codable {
        package let filename: String
        package let title: String
        package let timing: StoryAudioTiming
    }

    package let id: UUID
    package let filename: String
    package let createdAt: Date
    package let adjustments: Adjustments
    package let note: StoryNoteTiming<DualVideo>?
    package let collage: Collage?
    package let soundtrack: Soundtrack?
}

package struct StoryDraftTile {
    package let file: URL
    package let trim: ClosedRange<Double>?
    package let framing: StoryCollageFraming
    package let volume: Float

    package init(file: URL, trim: ClosedRange<Double>?, framing: StoryCollageFraming, volume: Float) {
        (self.file, self.trim, self.framing, self.volume) = (file, trim, framing, volume)
    }
}

package struct StoryDraftClip<Adjustments: Codable, DualVideo: Codable & Equatable> {
    package let media: URL
    package let adjustments: Adjustments
    package var note: (file: URL, timing: StoryNoteTiming<DualVideo>)?
    package var canvas: (() throws -> Data)?
    package var collage: (grid: StoryPhotoCollage, tiles: [StoryDraftTile])?
    package var soundtrack: (file: URL, title: String, timing: StoryAudioTiming)?

    package init(media: URL, adjustments: Adjustments) { (self.media, self.adjustments) = (media, adjustments) }
}

package struct StoryDraftStore<Adjustments: Codable, DualVideo: Codable & Equatable> {
    package typealias Draft = StoryDraft<Adjustments, DualVideo>
    package typealias Clip = StoryDraftClip<Adjustments, DualVideo>

    package let directory: URL

    package init(accountPath: String) {
        directory = URL(fileURLWithPath: accountPath, isDirectory: true).appendingPathComponent("macos-story-drafts", isDirectory: true)
    }

    package func list() -> [Draft] {
        let contents = (try? FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil)) ?? []
        return contents.compactMap { folder -> Draft? in
            guard let data = try? Data(contentsOf: folder.appendingPathComponent("draft.json")),
                  let draft = try? JSONDecoder().decode(Draft.self, from: data),
                  folder.lastPathComponent == draft.id.uuidString,
                  let media = try? file(draft.filename, of: draft),
                  FileManager.default.isReadableFile(atPath: media.path)
            else { return nil }
            return draft
        }
    }

    package func media(_ draft: Draft) -> URL { folder(draft).appendingPathComponent(draft.filename) }

    package func note(_ draft: Draft) -> (file: URL, timing: StoryNoteTiming<DualVideo>)? {
        guard let timing = draft.note, timing.isValid else { return nil }
        let url = folder(draft).appendingPathComponent("video-note.mov")
        return FileManager.default.isReadableFile(atPath: url.path) ? (url, timing) : nil
    }

    package func soundtrack(_ draft: Draft) throws -> (file: URL, title: String, timing: StoryAudioTiming)? {
        try draft.soundtrack.map { (try file($0.filename, of: draft), $0.title, $0.timing) }
    }

    package func canvas(_ draft: Draft) throws -> Data? {
        let url = folder(draft).appendingPathComponent("canvas.plist")
        return FileManager.default.fileExists(atPath: url.path) ? try Data(contentsOf: url) : nil
    }

    package func collage(_ draft: Draft) throws -> (grid: StoryPhotoCollage, tiles: [StoryDraftTile])? {
        guard let stored = draft.collage else { return nil }
        let grid = StoryPhotoCollage(rows: stored.rows)
        guard grid.holds(stored.tiles.count) else { throw CocoaError(.fileReadCorruptFile) }
        return (grid, try stored.tiles.map { tile in
            StoryDraftTile(file: try file(tile.filename, of: draft), trim: tile.trim, framing: tile.framing ?? .init(), volume: tile.volume ?? 1)
        })
    }

    package func save(_ clips: [Clip]) throws {
        var saved: [Draft] = []
        do {
            for clip in clips { saved.append(try save(clip)) }
        } catch {
            saved.forEach(remove)
            throw error
        }
    }

    @discardableResult
    package func save(_ clip: Clip) throws -> Draft {
        func name(_ base: String, like url: URL) -> String {
            URL(fileURLWithPath: base).appendingPathExtension(url.pathExtension).lastPathComponent
        }
        let collage = clip.collage.map { grid, tiles in
            Draft.Collage(rows: grid.rows, tiles: tiles.enumerated().map { index, tile in
                .init(filename: name("tile-\(index)", like: tile.file), trim: tile.trim, framing: tile.framing == .init() ? nil : tile.framing,
                      volume: tile.volume == 1 ? nil : tile.volume)
            })
        }
        let soundtrack = clip.soundtrack.map { Draft.Soundtrack(filename: name("soundtrack", like: $0.file), title: $0.title, timing: $0.timing) }
        let draft = Draft(id: UUID(), filename: collage?.tiles.first?.filename ?? name("media", like: clip.media), createdAt: Date(),
                          adjustments: clip.adjustments, note: clip.note?.timing, collage: collage, soundtrack: soundtrack)
        var copies: [(from: URL, to: String)] = []
        if let tiles = clip.collage?.tiles, let collage {
            copies += zip(tiles, collage.tiles).map { ($0.file, $1.filename) }
        } else {
            copies.append((clip.media, draft.filename))
        }
        if let source = clip.soundtrack, let soundtrack { copies.append((source.file, soundtrack.filename)) }
        if let note = clip.note { copies.append((note.file, "video-note.mov")) }

        let manager = FileManager.default
        let folder = folder(draft)
        try manager.createDirectory(at: folder, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        do {
            for copy in copies { try manager.copyItem(at: copy.from, to: folder.appendingPathComponent(copy.to)) }
            try clip.canvas?().write(to: folder.appendingPathComponent("canvas.plist"), options: .atomic)
            try JSONEncoder().encode(draft).write(to: folder.appendingPathComponent("draft.json"), options: .atomic)
        } catch {
            try? manager.removeItem(at: folder)
            throw error
        }
        return draft
    }

    package func remove(_ draft: Draft) { try? FileManager.default.removeItem(at: folder(draft)) }

    private func folder(_ draft: Draft) -> URL { directory.appendingPathComponent(draft.id.uuidString, isDirectory: true) }

    private func file(_ name: String, of draft: Draft) throws -> URL {
        guard URL(fileURLWithPath: name).lastPathComponent == name else { throw CocoaError(.fileReadCorruptFile) }
        return folder(draft).appendingPathComponent(name)
    }
}
