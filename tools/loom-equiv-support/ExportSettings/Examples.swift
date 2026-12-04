import ExportSettingsFixture
import LoomCore

private let mediaIDs = [
    "_id_export_photos", "_id_export_video_files", "_id_export_voice", "_id_export_video_messages",
    "_id_export_stickers", "_id_export_gifs", "_id_export_files",
]

private let sectionIDs = [
    "personal", "contacts", "stories", "personal_chats", "bot_chats", "private_groups",
    "private_channels", "public_groups", "public_channels", "sessions", "other",
]

private let unknownSizes = Value.list([1025, Int(Int32.max) + 1, -2].map(Value.int))

private func day(_ start: Int, _ next: Int, _ title: String) -> Value {
    .record(["start": .int(start), "next": .int(next), "title": .string(title)])
}

private func settingsExample(_ name: String, account: Bool, path: String?, pickedPath: String? = nil,
                             state: [String: Value] = [:], events: [String: [Value]] = [:], appDefaults: Bool = true) -> ScreenExample {
    let defaults = appDefaults ? exportSettingsState(account: account, path: path) : [:]
    let initial = defaults.merging(state) { _, override in override }
    var events = events
    events["primary"] = []
    events["menu"] = [.string("size")]
    let slots: Set<String> = account ? ["size", "excluded", "format", "encrypted", "submitting", "chatsExpanded", "mediaExpanded"]
        : ["size", "excluded", "encrypted", "submitting", "expanded", "from", "until"]
    return ScreenExample(name: name, state: initial, events: events, identifiesUnnamedTapsByPath: true,
                         presentationFunctions: ["chatExport.size"], observedSlots: slots, makeLibrary: { log in
        exportSettingsLibrary(account: account, context: ExportFixtureContext(pickedPath: pickedPath, effect: log.effect))
    })
}

func chatExportSettingsExamples() -> [ScreenExample] {
    let earlier = day(1_709_955_600, 1_710_042_000, "Mar 9, 2024")
    let later = day(1_710_042_000, 1_710_124_800, "Mar 10, 2024")
    let dateEvents: [String: [Value]] = [
        "fromPicked": [later], "untilPicked": [earlier], "fromMenu": [.string("choose")], "untilMenu": [.string("clear")],
    ]
    return [
        settingsExample("defaults", account: false, path: "/Users/Fixture/Downloads", pickedPath: "/"),
        settingsExample("bare-document", account: false, path: nil, appDefaults: false),
        settingsExample("non-preset", account: false, path: "/Fixture//Exports///",
                        state: ["size": .double(1025.75), "sizes": unknownSizes]),
        settingsExample("empty", account: false, path: nil, pickedPath: "/Fixture/Exports",
                        state: ["expanded": true, "excluded": .list(mediaIDs.map(Value.string))]),
        settingsExample("one-long", account: false, path: "/Fixture/" + FixtureDomain.strings[2],
                        pickedPath: "/Fixture/" + FixtureDomain.strings[3],
                        state: ["expanded": true, "excluded": .list(mediaIDs.dropFirst().map(Value.string)), "size": 1024]),
        settingsExample("many-rtl-dates", account: false, path: "/Fixture/" + FixtureDomain.strings[3],
                        state: ["expanded": true, "excluded": [.string(mediaIDs[2])], "size": -1, "encrypted": false,
                                "from": earlier, "until": later], events: dateEvents),
        settingsExample("unknown", account: false, path: "/", state: [
            "size": .int(Int(Int32.max) + 1), "sizes": unknownSizes,
            "excluded": [.string("unknown")], "submitting": true,
        ]),
    ]
}

func accountExportSettingsExamples() -> [ScreenExample] {
    [
        settingsExample("defaults", account: true, path: "/Users/Fixture/Downloads", pickedPath: "/",
                        events: ["toggleExpanded": [.string("chats")], "started": []]),
        settingsExample("bare-document", account: true, path: nil, appDefaults: false),
        settingsExample("non-preset", account: true, path: "/Fixture//Exports///",
                        state: ["size": .string("+001025"), "sizes": unknownSizes]),
        settingsExample("empty", account: true, path: nil, pickedPath: "/Fixture/Exports", state: [
            "sections": .list([]), "chatsExpanded": true, "mediaExpanded": true, "excluded": .list(mediaIDs.map(Value.string)),
        ]),
        settingsExample("one-long", account: true, path: "/Fixture/" + FixtureDomain.strings[2],
                        pickedPath: "/Fixture/" + FixtureDomain.strings[3], state: [
                            "sections": [.string(sectionIDs[4])], "format": 1, "chatsExpanded": true, "size": 2048,
                        ]),
        settingsExample("many-rtl", account: true, path: "/Fixture/" + FixtureDomain.strings[3], state: [
            "sections": .list(sectionIDs.reversed().map(Value.string)), "format": 2, "chatsExpanded": true,
            "mediaExpanded": true, "excluded": [.string(mediaIDs[2])], "encrypted": false, "size": -1,
        ], events: ["formatPicked": [0], "sizePicked": [1025]]),
        settingsExample("unknown", account: true, path: "/", state: [
            "sections": [.string("unknown")], "excluded": [.string("unknown")], "format": 99,
            "size": .int(Int(Int32.max) + 1), "sizes": unknownSizes,
        ]),
    ]
}
