import BusinessIntroFixture
import LoomCore

func businessIntroExamples() -> [ScreenExample] {
    let picked: [Value] = [.string("sticker:3")]
    let events: [String: [Value]] = ["done": [], "picked": picked, "reset": []]
    let draft: Set<String> = ["ready", "title", "message", "sticker", "canSave"]
    return [
        ScreenExample(name: "loading", events: events, observedSlots: draft, makeLibrary: { _ in
            introFixture(intro: nil, random: nil, titleLimit: 32, messageLimit: 70, ready: false, loadedThumbnail: false)
        }),
        ScreenExample(name: "missing", events: events, observedSlots: draft, makeLibrary: { _ in
            introFixture(intro: nil, random: nil, titleLimit: 32, messageLimit: 70, ready: true, loadedThumbnail: false)
        }),
        ScreenExample(name: "empty-with-random", events: events, observedSlots: draft, makeLibrary: { _ in
            introFixture(intro: ("", "", nil), random: "sticker:1", titleLimit: 30, messageLimit: 31, ready: true, loadedThumbnail: false)
        }),
        ScreenExample(name: "title-only", state: ["canSave": .bool(true)], events: events, observedSlots: draft, makeLibrary: { _ in
            introFixture(intro: ("Welcome", "", nil), random: nil, titleLimit: 32, messageLimit: 70, ready: true, loadedThumbnail: false)
        }),
        ScreenExample(name: "exact-utf16-limit", state: ["canSave": .bool(true)], events: events, observedSlots: draft, makeLibrary: { _ in
            introFixture(intro: (String(repeating: "\u{1F680}", count: 16), "Welcome", nil), random: nil, titleLimit: 32,
                         messageLimit: 7, ready: true, loadedThumbnail: false)
        }),
        ScreenExample(name: "long-title-and-rtl-message", state: ["canSave": .bool(true)], events: events, observedSlots: draft, makeLibrary: { _ in
            introFixture(intro: (FixtureDomain.strings[2], FixtureDomain.strings[3], "sticker:2"), random: "sticker:1", titleLimit: 32,
                         messageLimit: 70, ready: true, loadedThumbnail: true)
        }),
        ScreenExample(name: "long-message-and-unavailable-thumbnail", state: ["canSave": .bool(true)], events: events, observedSlots: draft, makeLibrary: { _ in
            introFixture(intro: (FixtureDomain.strings[3], FixtureDomain.strings[2], "sticker:2"), random: nil, titleLimit: 32,
                         messageLimit: 70, ready: true, loadedThumbnail: false)
        }),
    ]
}
