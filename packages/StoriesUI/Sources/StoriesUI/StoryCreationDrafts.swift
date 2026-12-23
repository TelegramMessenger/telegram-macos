import Foundation
import InputView
import LoomCore

struct StoryCreationDrafts {
    struct Adjustments: Codable {
        private enum CodingKeys: String, CodingKey {
            case zoom, offset, enhance, coverTime, trimStart, trimEnd, muted, colors, link, caption, captionAttributes, sourceLocation
            case framing = "rotation"
        }

        var zoom: CGFloat = 1
        var offset: CGPoint = .zero
        var framing: StoryCreationFraming?
        var enhance: CGFloat = 0
        var coverTime: Double?
        var trimStart: Double?
        var trimEnd: Double?
        var muted: Bool?
        var colors: StoryCreationColorSettings?
        var link: StoryCreationLink?
        var caption: String?
        var captionAttributes: [ChatTextInputAttribute]?
        var sourceLocation: StoryCreationSourceLocation?

        var captionState: Updated_ChatTextInputState {
            get { Updated_ChatTextInputState(string: caption ?? "", attributes: captionAttributes ?? []) }
            set {
                caption = newValue.string
                captionAttributes = newValue.attributes.map { attribute -> ChatTextInputAttribute in
                    guard case let .animated(range, id, fileId, _, info) = attribute else { return attribute }
                    return .animated(range, id, fileId, nil, info)
                }
            }
        }

        func presentationFacts(hasNote: Bool, hasCanvas: Bool, hasSoundtrack: Bool) -> Value {
            let tints = [colors?.shadowsTint, colors?.highlightsTint].map { tint -> Value in
                guard let tint else { return .null }
                return .record(["color": tint.color.map { .int(Int($0)) } ?? .null, "intensity": .double(tint.intensity)])
            }
            let color: Value = .record([
                "values": .record(colors?.values.mapValues(Value.double) ?? [:]),
                "curves": .record(colors?.curves.mapValues { .list($0.map(Value.double)) } ?? [:]),
                "tints": .list(tints),
                "blur": colors?.blur.map { .record(["mode": .int($0.mode.rawValue), "intensity": .double($0.intensity)]) } ?? .null
            ])
            let fields: [String: Value] = [
                "zoom": .double(zoom), "x": .double(offset.x), "y": .double(offset.y), "angle": .double(Double(framing?.angle ?? 0)),
                "enhance": .double(enhance), "trimStart": trimStart.map(Value.double) ?? .null,
                "trimEnd": trimEnd.map(Value.double) ?? .null, "coverTime": coverTime.map(Value.double) ?? .null,
                "muted": .bool(muted == true), "link": .bool(link != nil), "caption": .string(caption ?? ""),
                "hasNote": .bool(hasNote), "hasCanvas": .bool(hasCanvas), "hasSoundtrack": .bool(hasSoundtrack),
                "colors": color
            ]
            return .record(fields)
        }
    }

    struct CollageManifest: Codable {
        struct Tile: Codable {
            let filename: String
            let trim: ClosedRange<Double>?
            let framing: StoryCollageFraming?
            let volume: Float?
        }

        let rows: [Int]
        let tiles: [Tile]
    }

    struct SoundtrackManifest: Codable {
        let filename: String
        let title: String
        let timing: StoryCreationAudioTrack.Timing
    }

    struct Draft: Codable {
        let id: UUID
        let filename: String
        let createdAt: Date
        let adjustments: Adjustments
        let note: StoryCreationVideoNote.Timing?
        let collage: CollageManifest?
        let soundtrack: SoundtrackManifest?
    }

    let directory: URL

    init(accountPath: String) {
        directory = URL(fileURLWithPath: accountPath, isDirectory: true).appendingPathComponent("macos-story-drafts", isDirectory: true)
    }

    func list() -> [Draft] {
        let contents = (try? FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil)) ?? []
        return contents.compactMap { folder -> Draft? in
            guard let data = try? Data(contentsOf: folder.appendingPathComponent("draft.json")),
                  let draft = try? JSONDecoder().decode(Draft.self, from: data),
                  folder.lastPathComponent == draft.id.uuidString,
                  URL(fileURLWithPath: draft.filename).lastPathComponent == draft.filename,
                  FileManager.default.isReadableFile(atPath: file(draft).url.path)
            else { return nil }
            return draft
        }
    }

    func file(_ draft: Draft) -> StoryDraftFile {
        return StoryDraftFile(directory.appendingPathComponent(draft.id.uuidString).appendingPathComponent(draft.filename))
    }

    func note(_ draft: Draft) -> StoryCreationVideoNote? {
        guard let timing = draft.note, timing.isValid else { return nil }
        let url = file(draft).url.deletingLastPathComponent().appendingPathComponent("video-note.mov")
        guard FileManager.default.isReadableFile(atPath: url.path) else { return nil }
        return StoryCreationVideoNote(file: StoryDraftFile(url), timing: timing)
    }

    func soundtrack(_ draft: Draft) throws -> StoryCreationAudioTrack? {
        guard let stored = draft.soundtrack else { return nil }
        let folder = file(draft).url.deletingLastPathComponent()
        guard URL(fileURLWithPath: stored.filename).lastPathComponent == stored.filename,
              var audio = StoryCreationAudioTrack(file: StoryDraftFile(folder.appendingPathComponent(stored.filename)),
                maximumDuration: 60, title: stored.title) else { throw CocoaError(.fileReadCorruptFile) }
        audio.restore(stored.timing)
        return audio
    }

    func canvas(_ draft: Draft) throws -> Data? {
        let url = file(draft).url.deletingLastPathComponent().appendingPathComponent("canvas.plist")
        guard FileManager.default.fileExists(atPath: url.path) else { return nil }
        return try Data(contentsOf: url)
    }

    func collage(_ draft: Draft) throws -> StoryVideoCollage? {
        guard let manifest = draft.collage else { return nil }
        let grid = StoryPhotoCollage(rows: manifest.rows)
        guard !manifest.rows.isEmpty, manifest.rows.count <= 3,
              manifest.rows.allSatisfy({ (1...3).contains($0) }), grid.count == manifest.tiles.count, grid.count <= 6 else {
            throw CocoaError(.fileReadCorruptFile)
        }
        let folder = file(draft).url.deletingLastPathComponent()
        let tiles = try manifest.tiles.map { stored -> StoryCollageTile in
            guard URL(fileURLWithPath: stored.filename).lastPathComponent == stored.filename,
                  var tile = StoryCollageTile(file: StoryDraftFile(folder.appendingPathComponent(stored.filename))) else {
                throw CocoaError(.fileReadCorruptFile)
            }
            tile.trim = stored.trim
            tile.framing = stored.framing ?? .init()
            tile.volume = stored.volume ?? 1
            return tile
        }
        return StoryVideoCollage(grid: grid, tiles: tiles)
    }

    func save(_ clips: [(StoryDraftFile, Adjustments, StoryCreationVideoNote?, (any StoryCanvasEdits)?, StoryVideoCollage?, StoryCreationAudioTrack?)]) throws {
        var saved: [Draft] = []
        do {
            for (file, adjustments, note, canvas, collage, soundtrack) in clips {
                saved.append(try save(file, adjustments: adjustments, note: note, canvas: canvas, collage: collage, soundtrack: soundtrack))
            }
        } catch {
            saved.forEach(remove)
            throw error
        }
    }

    @discardableResult
    func save(_ source: StoryDraftFile, adjustments: Adjustments, note: StoryCreationVideoNote? = nil, canvas: (any StoryCanvasEdits)? = nil, collage: StoryVideoCollage? = nil, soundtrack: StoryCreationAudioTrack? = nil) throws -> Draft {
        let manager = FileManager.default
        let manifest = collage.map { collage in
            CollageManifest(rows: collage.grid.rows, tiles: collage.tiles.enumerated().map { index, tile in
                let filename = URL(fileURLWithPath: "tile-\(index)").appendingPathExtension(tile.file.url.pathExtension).lastPathComponent
                return CollageManifest.Tile(filename: filename, trim: tile.trim, framing: tile.framing == .init() ? nil : tile.framing,
                                            volume: tile.playbackVolume == 1 ? nil : tile.playbackVolume)
            })
        }
        let filename = manifest?.tiles.first?.filename ?? URL(fileURLWithPath: "media").appendingPathExtension(source.url.pathExtension).lastPathComponent
        let audio = soundtrack.map { track in
            SoundtrackManifest(filename: URL(fileURLWithPath: "soundtrack").appendingPathExtension(track.file.url.pathExtension).lastPathComponent,
                title: track.title, timing: track.timing)
        }
        let draft = Draft(id: UUID(), filename: filename, createdAt: Date(), adjustments: adjustments, note: note?.timing,
            collage: manifest, soundtrack: audio)
        let folder = directory.appendingPathComponent(draft.id.uuidString, isDirectory: true)
        try manager.createDirectory(at: folder, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        do {
            if let collage, let manifest {
                for (tile, stored) in zip(collage.tiles, manifest.tiles) {
                    try manager.copyItem(at: tile.file.url, to: folder.appendingPathComponent(stored.filename))
                }
            } else {
                try manager.copyItem(at: source.url, to: file(draft).url)
            }
            if let soundtrack, let audio {
                try manager.copyItem(at: soundtrack.file.url, to: folder.appendingPathComponent(audio.filename))
            }
            if let note {
                try manager.copyItem(at: note.file.url, to: folder.appendingPathComponent("video-note.mov"))
            }
            if let canvas {
                try canvas.archive().write(to: folder.appendingPathComponent("canvas.plist"), options: .atomic)
            }
            try JSONEncoder().encode(draft).write(to: folder.appendingPathComponent("draft.json"), options: .atomic)
        } catch {
            try? manager.removeItem(at: folder)
            throw error
        }
        return draft
    }

    func remove(_ draft: Draft) {
        try? FileManager.default.removeItem(at: directory.appendingPathComponent(draft.id.uuidString))
    }
}
