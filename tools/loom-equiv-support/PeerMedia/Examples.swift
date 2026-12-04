import LoomCore
import PeerMediaFixture

func peerMediaExamples() -> [ScreenExample] {
    func example(_ name: String, ids: [Int] = [], loaded: Bool = true, initial: Int? = nil, fallback: Int? = nil,
                 mode: Int? = nil, searchable: Bool = false, searching: Bool = false, count: Int? = nil,
                 reporting: Bool = false, delete: Bool = false, forward: Bool = false, profile: Bool = false,
                 bot: Bool = false, channel: Bool = false, storiesOnly: Bool = false, clear: Bool = false,
                 selectAfterClear: Bool = false, pageSelecting: Bool? = nil, key: String = "escape", button: String = "search",
                 query: String = "", section: Int = 0) -> ScreenExample {
        ScreenExample(name: name, events: ["barButton": [.string(button)], "key": [.string(key)],
                                           "section": [.int(section)], "profileMode": [.int(mode ?? 99)],
                                           "search": [.string(query)]],
                      presentationFunctions: ["peerMedia.selectedText"],
                      observedSlots: ["bar", "bottom", "loaded", "searching", "tabs"]) { _ in
            peerMediaFixture(ids: ids, loaded: loaded, initial: initial, fallback: fallback, mode: mode,
                             searchable: searchable, searching: searching, selectionCount: count, reporting: reporting,
                             delete: delete, forward: forward, profile: profile, bot: bot, channel: channel,
                             storiesOnly: storiesOnly, clear: clear, selectAfterClear: selectAfterClear, pageSelecting: pageSelecting)
        }
    }

    var examples = [
        example("loading", ids: [1], loaded: false, initial: 1),
        example("empty"),
        example("empty-profile", profile: true),
        example("unknown-tab", ids: [108], initial: 99, key: "tab", section: 1),
        example("all-tabs", ids: [-1, -4, -6, -2, -5, -3] + Array(0...9), initial: 9, mode: 9, section: 15),
        example("profile-fallback", ids: [1, -1, 5], initial: 42, fallback: 5, mode: 5, profile: true),
        example("search-page-unavailable", ids: [1], mode: 1, key: "search"),
        example("long-query", ids: [1, 3], mode: 1, searchable: true, searching: true, query: FixtureDomain.strings[2]),
        example("rtl-query", ids: [2], mode: 2, searchable: true, searching: true, key: "tab", query: FixtureDomain.strings[3]),
        example("members", ids: [-3], mode: -3, count: 2, key: "search"),
        example("bot-stories", ids: [-6], mode: -6, count: 1, bot: true, button: "more"),
        example("channel-stories", ids: [-6], mode: -6, count: 2, profile: true, channel: true),
        example("archived-stories", ids: [-2], mode: -2, count: 1),
        example("my-stories", storiesOnly: true, key: "search", button: "more"),
        example("my-stories-selected", count: 1, storiesOnly: true, button: "select"),
        example("selection-before-page", count: 2),
        example("page-selection-before-notification", ids: [1], mode: 1, pageSelecting: true),
        example("page-deselection-before-notification", ids: [1], mode: 1, count: 2, pageSelecting: false),
        example("selection-after-page-clears", mode: 1, count: 1, clear: true),
        example("selection-notification-after-clear", mode: 1, count: 1, clear: true, selectAfterClear: true),
    ]
    for count in FixtureDomain.pluralCounts {
        for reporting in FixtureDomain.booleans {
            for (delete, forward) in FixtureDomain.product(FixtureDomain.booleans, FixtureDomain.booleans) {
                examples.append(example("selection-\(count)-\(reporting)-\(delete)-\(forward)", ids: [-1, 2], mode: -1,
                                        searchable: true, count: count, reporting: reporting, delete: delete, forward: forward,
                                        profile: count % 2 == 0, button: "select", section: 1))
            }
        }
    }
    return examples
}
