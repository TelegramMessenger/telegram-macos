import Foundation
import InputView
import LoomCore

package struct StoryCreationDrafts {
    package struct Adjustments: Codable {
        private enum CodingKeys: String, CodingKey {
            case zoom, offset, enhance, coverTime, trimStart, trimEnd, muted, colors, link, caption, captionAttributes, sourceLocation
            case framing = "rotation"
        }

        package var zoom: CGFloat = 1
        package var offset: CGPoint = .zero
        package var framing: StoryCreationFraming?
        package var enhance: CGFloat = 0
        package var coverTime: Double?
        package var trimStart: Double?
        package var trimEnd: Double?
        package var muted: Bool?
        package var colors: StoryCreationColorSettings?
        package var link: StoryCreationLink?
        package var caption: String?
        package var captionAttributes: [ChatTextInputAttribute]?
        package var sourceLocation: StoryCreationSourceLocation?

        package init(zoom: CGFloat = 1, trimEnd: Double? = nil) { (self.zoom, self.trimEnd) = (zoom, trimEnd) }

        package var captionState: Updated_ChatTextInputState {
            get { Updated_ChatTextInputState(string: caption ?? "", attributes: captionAttributes ?? []) }
            set {
                caption = newValue.string
                captionAttributes = newValue.attributes.map { attribute -> ChatTextInputAttribute in
                    guard case let .animated(range, id, fileId, _, info) = attribute else { return attribute }
                    return .animated(range, id, fileId, nil, info)
                }
            }
        }

        package func presentationFacts(hasNote: Bool, hasCanvas: Bool, hasSoundtrack: Bool) -> Value {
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

    package typealias Draft = StoryDraft<Adjustments, StoryDualCameraVideo>

    private let store: StoryDraftStore<Adjustments, StoryDualCameraVideo>

    package init(accountPath: String) { store = .init(accountPath: accountPath) }

    package func list() -> [Draft] { store.list() }
    package func file(_ draft: Draft) -> StoryDraftFile { StoryDraftFile(store.media(draft)) }
    package func note(_ draft: Draft) -> StoryCreationVideoNote? { store.note(draft).map { StoryCreationVideoNote(file: StoryDraftFile($0.file), timing: $0.timing) } }
    package func canvas(_ draft: Draft) throws -> Data? { try store.canvas(draft) }
    package func remove(_ draft: Draft) { store.remove(draft) }

    package func soundtrack(_ draft: Draft) throws -> StoryCreationAudioTrack? {
        guard let stored = try store.soundtrack(draft) else { return nil }
        guard var audio = StoryCreationAudioTrack(file: StoryDraftFile(stored.file), maximumDuration: 60, title: stored.title) else {
            throw CocoaError(.fileReadCorruptFile)
        }
        audio.restore(stored.timing)
        return audio
    }

    package func collage(_ draft: Draft) throws -> StoryVideoCollage? {
        guard let stored = try store.collage(draft) else { return nil }
        return StoryVideoCollage(grid: stored.grid, tiles: try stored.tiles.map { saved in
            guard var tile = StoryCollageTile(file: StoryDraftFile(saved.file)) else { throw CocoaError(.fileReadCorruptFile) }
            (tile.trim, tile.framing, tile.volume) = (saved.trim, saved.framing, saved.volume)
            return tile
        })
    }

    package func save(_ clips: [(StoryDraftFile, Adjustments, StoryCreationVideoNote?, (any StoryCanvasEdits)?, StoryVideoCollage?, StoryCreationAudioTrack?)]) throws {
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
