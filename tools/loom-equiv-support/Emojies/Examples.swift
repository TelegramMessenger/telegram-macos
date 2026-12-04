import LoomCore
import LoomTelegram
@testable import EmojiesFixture

func emojiesExamples() -> [ScreenExample] {
    func example(_ name: String, mode: EmojiRows.Mode = .emoji, segments: Bool = false, prepare: (EmojiRows) -> Void) -> ScreenExample {
        let model = EmojiRows(mode)
        prepare(model)
        let data: Value = ["ready": true, "mode": .string(mode.rawValue), "sections": .list(model.rows),
                           "hasSegmentsTab": .bool(segments), "segments": .list(segments ? model.segments() : []),
                           "bottomInset": 0, "installedTabs": [], "featuredTabs": [], "categories": []]
        return ScreenExample(name: name, functions: ["motion.reduced": true, "emojies.state": data,
                                                      "emojies.visibleSection": ["tabId": "", "segmentId": 0]],
                             presentationQueries: ["emojies.duration"]) { _ in
            let libraries = LoomLibraries([LoomTelegramLibraries.emojies])
            installDuration(libraries)
            return libraries
        }
    }
    let now: Int32 = 1_750_000_000
    let expiryOffsets: [Int32?] = [nil, -1, 0, 1, 120, 3600, 86400, 604800, 2_592_000, 31_536_000]
    return [
        example("Unicode and animated search headers") { $0.appendSearchHeaders() },
        example("Segments and recent emoji", segments: true) { model in
            for key in [EmojiSegment.RecentAnimated, .Recent] + EmojiSegment.all { model.appendSegment(key, recentAnimated: [1]) }
        },
        example("Collectibles") { $0.appendCollectibles() },
        example("Named, unnamed and group packs") {
            $0.appendPack(id: "4", index: 0, title: "Cats", group: true, big: false)
            $0.appendPack(id: "5", index: 1, title: "", group: false, big: false)
            $0.appendPack(id: "6", index: 2, title: "Dogs", group: false, big: false)
        },
        example("Only sticker effects", mode: .messageEffects) { $0.appendEffects(index: 0) },
        example("Emoji and sticker effects", mode: .messageEffects) {
            $0.appendPack(id: "0", index: 0, title: "", group: false, big: false)
            $0.appendEffects(index: 1)
        },
    ] + FixtureDomain.booleans.map { custom in
        example("Custom reactions \(custom)", mode: .reactions) { $0.appendReactions(containsCustom: custom) }
    } + expiryOffsets.map { offset in
        example("Status \(offset.map(String.init) ?? "unset")", mode: .status) {
            $0.appendStatus(expirationDate: offset.map { now + $0 }, now: now)
        }
    }
}
