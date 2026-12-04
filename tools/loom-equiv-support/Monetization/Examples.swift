import LoomCore
import MonetizationFixture

func monetizationExamples() -> [ScreenExample] {
    func example(_ name: String, search: Bool = false, menu: Bool = false, text: String? = nil) -> ScreenExample {
        ScreenExample(name: name, state: ["searchAd": .bool(search), "hasAdMenu": .bool(menu)], events: ["primary": []],
                      presentationFunctions: ["monetization.adInfoSpans", "monetization.adInfoRuns"],
                      makeLibrary: { _ in adInfoFixtureLibrary(text: text) })
    }

    return [
        example("sponsored-with-menu", menu: true),
        example("sponsored-without-menu"),
        example("search-with-menu-context", search: true, menu: true),
        example("search-without-menu-context", search: true),
        example("empty", text: ""),
        example("without-links", text: "Ad details **plain bold markup** trailing **"),
        example("one-link", text: "[Learn more](https://ads.telegram.org)"),
        example("several-links", text: "[One](one)[Two](two) [Three](three) text [Four](four)"),
        example("adjacent-same-destination", text: "[One](same)[Two](same) **[Three](same)**"),
        example("empty-link-label-and-target", text: "a[](url)b[Label]()c"),
        example("malformed-and-escaped", text: #"[invalid] **[a\]b](url\))** [unfinished]("#),
        example("long-and-rtl", text: FixtureDomain.strings[2] + " [" + FixtureDomain.strings[3] + "](route) עברית"),
    ]
}
