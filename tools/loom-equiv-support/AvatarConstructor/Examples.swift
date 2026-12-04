import LoomCore
import LoomTelegram
@testable import AvatarConstructorFixture

func avatarConstructorExamples() -> [ScreenExample] {
    func wallpaper(_ id: Int64, _ slug: String, colors: [UInt32] = [1, 2], isPattern: Bool = true) -> TelegramWallpaper {
        .file(.init(slug: slug, file: TelegramMediaFile(id), settings: .init(colors: colors), isPattern: isPattern))
    }
    let first = TelegramMediaFile(10)
    let robot = TelegramMediaFile(11, "🤖")
    let largeID = TelegramMediaFile(9_007_199_254_740_993, "🌙")
    let pack = LoadedStickerPack.result(0, [first, robot, TelegramMediaFile(12, "🤖")].map(StickerPackItem.init), 0)
    let saved = SavedStickerItem(file: TelegramMediaFile(20))
    let recent = RecentMediaItem(media: TelegramMediaFile(21))
    let installed = StickerPackItem(file: TelegramMediaFile(22))
    let long = FixtureDomain.strings[2]
    let rtl = FixtureDomain.strings[3]
    let patterns = [
        TelegramWallpaper.builtin, wallpaper(1, "plain", isPattern: false),
        wallpaper(2, "repeat", colors: []), wallpaper(2, "repeat", colors: [3]),
        wallpaper(2, "repeat", colors: [4]), wallpaper(3, rtl), wallpaper(4, long),
        wallpaper(5, "", colors: []), wallpaper(6, "ends-in-n"),
    ]
    let many = FixtureInput(pack: pack, saved: [nil, saved], recent: [nil, recent], installed: [installed], displayLetters: ["A", "B"], wallpapers: patterns)
    let picked: Value = .record(["event": "pick", "file": "0:40"])
    let card: Value = .record(["sticker": "premiumSticker:9", "effect": "premiumEffect:9", "stickerWidth": 150, "stickerHeight": 150,
                               "effectWidth": 225, "effectHeight": 225, "dark": true])
    func example(_ name: String, _ input: FixtureInput, _ state: [String: Value] = [:], events: [String: [Value]] = [:]) -> ScreenExample {
        let common: [String: [Value]] = ["primary": [], "key": ["return"], "picker": [picked], "select": ["options", 1]]
        return ScreenExample(name: name, state: state, events: common.merging(events) { _, value in value },
                             accessibilityTapRoles: ["radioButton"],
                             observedSlots: ["item", "color", "monogram", "seeded", "emojiFile", "stickerFile", "zoom", "ox", "oy", "premium", "resolved"]) { log in
            let model = AvatarConstructorLoomLibrary(input)
            let libraries = model.libraries
            libraries.implementAction("avatarConstructor.set") { args, _ in
                let file = model.file(args[0].text)
                let background = model.background(args[1].text) ?? model.background("g1")
                switch background {
                case let .pattern(wallpaper, palette):
                    log.effect("pattern", [.bool(palette.isDark), .list(wallpaper.settings.colors.map { .int(Int($0)) })])
                case let .gradient(colors):
                    log.effect("gradient", colors.map { .string(AvatarConstructorLoomLibrary.hex($0)) })
                case nil: break
                }
                log.effect("foreground", [file.map { .string(String($0.fileId.id)) } ?? .null, file?.stickerText.map(Value.string) ?? .null, args[2]])
            }
            return libraries
        }
    }
    return [
        example("loading", FixtureInput(pack: .loading)),
        example("empty", FixtureInput()),
        example("one emoji fallback", FixtureInput(pack: .result(0, [StickerPackItem(file: largeID)], 0)), ["item": "e"]),
        example("first robot", many, ["item": "e"]),
        example("saved before recent and installed", many),
        example("recent before installed", FixtureInput(saved: [nil], recent: [nil, recent], installed: [installed])),
        example("installed fallback", FixtureInput(installed: [installed])),
        example("same file key in both defaults", FixtureInput(pack: pack, saved: [.init(file: TelegramMediaFile(11, "updated"))]), ["item": "e"]),
        example("native file refreshed under the same key", FixtureInput(saved: [saved], savedUpdates: [[.init(file: TelegramMediaFile(20, "refreshed"))]])),
        example("unselected candidate key", many, ["emojiFile": "0:10", "item": "e"]),
        example("unknown first installed item", FixtureInput(installed: [nil, installed])),
        example("one pattern", FixtureInput(wallpapers: [wallpaper(1, "single")]), ["optionS": "b"]),
        example("pattern order and duplicate selection", many, ["optionS": "b", "color": "p2-repeat-n"]),
        example("empty monogram", FixtureInput(), ["item": "m"]),
        example("multi-grapheme initials", FixtureInput(displayLetters: ["SS", "👩🏽‍💻"]), ["item": "m"]),
        example("long and RTL initials", FixtureInput(displayLetters: [rtl, long]), ["item": "m"]),
        example("unknown background and edited monogram", many, ["item": "m", "monogram": "X", "seeded": true, "color": "unknown"]),
        example("picked foreground survives publication", many, ["emojiFile": "0:40", "item": "e", "zoom": .double(0.55), "ox": 1, "oy": -1]),
        example("premium overlay", many, ["premium": "0:9", "premiumCard": card], events: ["key": ["escape"]]),
    ]
}

func monogramExamples() -> [ScreenExample] {
    var examples = [ScreenExample(name: "before host registration")]
    for (index, text) in (FixtureDomain.strings + ["SS", "👩🏽‍💻"]).enumerated() {
        for scale in [1.0, 1.5, 2.0] {
            let state = monogramState(text: text, generation: index + 1, scale: scale)
            examples.append(ScreenExample(name: "text-\(index)-scale-\(scale)", state: state))
        }
    }
    let state = monogramState(text: "AB", generation: 42, scale: 2)
    examples.append(ScreenExample(name: "move to 1x window", state: state.merging(viewDidMoveToWindow(scale: 1)) { _, new in new }))
    examples.append(ScreenExample(name: "backing changes to 1x", state: state.merging(viewDidChangeBackingProperties(scale: 1)) { _, new in new }))
    return examples
}
