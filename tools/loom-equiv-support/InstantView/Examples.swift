import Foundation
@testable import InstantViewFixture
import LoomCore
import LoomTelegram

func instantViewExamples() -> [ScreenExample] {
    func example(_ name: String, depth: Int = 1, site: String? = "A website", url: String? = "https://example.com/article",
                 pages: [(String, Int)] = [("p1", 0)], scrolled: Bool = false, progress: CGFloat = 0,
                 windowed: Bool = true, fullScreen: Bool = false, spaceScroll: Bool = true,
                 serif: Bool = false, closing: Bool = false, events: [String: [Value]] = [:]) -> ScreenExample {
        let mounts = Value.list(pages.map { .record(["key": .string($0.0), "side": .int($0.1)]) })
        return ScreenExample(
            name: name, state: ["windowed": .bool(windowed), "closing": .bool(closing)],
            events: events, observedSlots: ["closing", "serif"],
            makeLibrary: { log in
                let stack = InstantPageStack(depth: depth, site: site, url: url, mounts: mounts,
                                             scrolled: scrolled, loadProgress: progress, windowed: windowed,
                                             fullScreen: fullScreen, spaceScroll: spaceScroll)
                let account = Account(postbox: Postbox(serif: serif), stack: stack)
                let context = FixtureContext(account: account, share: { log.effect("shareLink", [.string($0)]) })
                return InstantViewLoomLibrary.libraries(context: context, stack: stack)
            }
        )
    }

    return [
        example("empty", depth: 0, pages: [], events: ["closeWindow": []]),
        example("pending", site: nil, url: nil, events: ["openPage": ["0:2"]]),
        example("loaded without website name", site: nil),
        example("empty website name and URL", site: "", url: "", events: ["fontPicked": ["unknown"]]),
        example("single article", events: ["openPage": ["0:1"], "browserOpened": ["0:1"], "fontPicked": ["georgia"]]),
        example("long website name and history", depth: 2, site: FixtureDomain.strings[2],
                pages: [("p1", 0), ("p2", 2)], progress: 0.5, serif: true,
                events: ["browserOpened": ["0:2"], "fontPicked": ["sanFrancisco"]]),
        example("right-to-left website name", depth: 3, site: FixtureDomain.strings[3],
                pages: [("p2", 1), ("p3", 0)], scrolled: true, progress: 1,
                events: ["browserOpened": ["0:2"], "key": ["up"]]),
        example("deep history with one mounted page", depth: 120, pages: [("p120", 0)]),
        example("unknown page side", pages: [("p1", -1)]),
        example("browser root", windowed: false, events: ["key": ["escape"]]),
        example("browser history", depth: 2, pages: [("p2", 0)], windowed: false, events: ["key": ["escape"]]),
        example("full-screen close", fullScreen: true, events: ["closeWindow": []]),
        example("already closing", fullScreen: true, closing: true,
                events: ["closeWindow": [], "openPage": ["0:2"], "browserOpened": ["0:1"]]),
        example("space scrolls", events: ["key": ["space"]]),
        example("shift-space closes", spaceScroll: false, events: ["key": ["shiftSpace"]]),
        example("unknown key", events: ["key": ["left"]]),
    ]
}
