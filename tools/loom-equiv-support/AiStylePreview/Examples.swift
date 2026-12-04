import AiStylePreviewFixture
import LoomCore

func aiStylePreviewExamples() -> [ScreenExample] {
    let longTitle = String(repeating: "A descriptive style title ", count: 8)
    let rtl = "\u{0645}\u{0631}\u{062D}\u{0628}\u{0627}"
    let longAuthor = "@" + String(repeating: rtl, count: 12)
    let first = ("Original text", "Rewritten text")
    let cases: [(String, AiStylePreviewFixture)] = [
        ("empty", .init(limit: 0)),
        ("pending", .init(styleSlugs: nil)),
        ("unknownExample", .init(emojiFileIds: [nil, 42], examples: [nil])),
        ("oneInstalled", .init(title: "", description: "", author: "@", emojiFileIds: [Int64.max], limit: 1,
                               styleSlugs: [nil, "concise"], examples: [("", "")])),
        ("manyInstalledLongRTL", .init(title: longTitle, description: rtl, author: longAuthor,
                                       emojiFileIds: [-42, 42], limit: 3,
                                       styleSlugs: ["other", nil, "concise", "concise"],
                                       examples: [first, (rtl + rtl, rtl), ("Last before", "Last after")])),
        ("refreshPending", .init(author: "telegram", styleSlugs: ["Concise"], examples: [first])),
        ("refreshUnavailable", .init(author: "@telegram", examples: [first, nil])),
        ("lastExample", .init(limit: 1.9, examples: [first])),
        ("negativeLimit", .init(slug: "", limit: -1, styleSlugs: [nil])),
        ("equivalentUnicodeSlug", .init(slug: "caf\u{00E9}", styleSlugs: ["cafe\u{0301}"], examples: [first])),
    ]
    return cases.map { name, fixture in
        ScreenExample(name: name, events: ["primary": [], "link": [.string("author")]],
                      observedSlots: ["button", "exampleIndex", "refreshing", "example"],
                      makeInitialState: { fixture.initialState() }) { _ in fixture.library() }
    }
}
