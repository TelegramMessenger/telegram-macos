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

    typealias Draft = StoryDraft<Adjustments, StoryDualCameraVideo>

    private let store: StoryDraftStore<Adjustments, StoryDualCameraVideo>

    init(accountPath: String) { store = .init(accountPath: accountPath) }

    func list() -> [Draft] { store.list() }
    func file(_ draft: Draft) -> StoryDraftFile { StoryDraftFile(store.media(draft)) }
    func note(_ draft: Draft) -> StoryCreationVideoNote? { store.note(draft).map { StoryCreationVideoNote(file: StoryDraftFile($0.file), timing: $0.timing) } }
    func canvas(_ draft: Draft) throws -> Data? { try store.canvas(draft) }
    func remove(_ draft: Draft) { store.remove(draft) }

    func soundtrack(_ draft: Draft) throws -> StoryCreationAudioTrack? {
        guard let stored = try store.soundtrack(draft) else { return nil }
        guard var audio = StoryCreationAudioTrack(file: StoryDraftFile(stored.file), maximumDuration: 60, title: stored.title) else {
            throw CocoaError(.fileReadCorruptFile)
        }
        audio.restore(stored.timing)
        return audio
    }

    func collage(_ draft: Draft) throws -> StoryVideoCollage? {
        guard let stored = try store.collage(draft) else { return nil }
        return StoryVideoCollage(grid: stored.grid, tiles: try stored.tiles.map { saved in
            guard var tile = StoryCollageTile(file: StoryDraftFile(saved.file)) else { throw CocoaError(.fileReadCorruptFile) }
            (tile.trim, tile.framing, tile.volume) = (saved.trim, saved.framing, saved.volume)
            return tile
        })
    }

    func save(_ clips: [(StoryDraftFile, Adjustments, StoryCreationVideoNote?, (any StoryCanvasEdits)?, StoryVideoCollage?, StoryCreationAudioTrack?)]) throws {
        try withExtendedLifetime(clips) {
            try store.save(clips.map { file, adjustments, note, canvas, collage, soundtrack in
                var clip = StoryDraftClip<Adjustments, StoryDualCameraVideo>(media: file.url, adjustments: adjustments)
                clip.note = note.map { ($0.file.url, $0.timing) }
                clip.canvas = canvas.map { canvas in { try canvas.archive() } }
                clip.collage = collage.map { collage in
                    (collage.grid, collage.tiles.map { .init(file: $0.file.url, trim: $0.trim, framing: $0.framing, volume: $0.playbackVolume) })
                }
                clip.soundtrack = soundtrack.map { ($0.file.url, $0.title, $0.timing) }
                return clip
            })
        }
    }
}
