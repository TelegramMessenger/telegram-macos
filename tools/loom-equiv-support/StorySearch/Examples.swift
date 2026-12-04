import LoomCore
import LoomTelegram
import StorySearchFixture

func storysearchExamples() -> [ScreenExample] {
    let names = FixtureDomain.strings
    let one = FoundStory(id: 1, peer: 1, author: names[2], views: 1, duration: 65, privacy: 0)
    let mixed: [FoundStory] = [
        one, FoundStory(id: 1, peer: 1, author: "Duplicate", views: 999, privacy: 3),
        FoundStory(id: 2, peer: 2, author: names[3], views: 0, privacy: 3, live: true),
        FoundStory(id: 3, peer: 1, author: names[0], views: nil, duration: 0, privacy: 1),
        FoundStory(id: 4, peer: 1, author: "A", views: 1_099, duration: 3661.75, privacy: 2),
        FoundStory(id: 5, peer: 1, author: "B", views: 999_999, privacy: 3),
        FoundStory(id: 6, peer: 1, author: "C", views: 1_999_999, unsupported: true),
        FoundStory(id: 7, peer: 1, author: names[3], views: Int(Int32.max)),
        FoundStory(id: 8, peer: 1, author: "D", views: -1, duration: 59.75),
        FoundStory(id: 9, peer: 1, author: "E", views: 12_350, privacy: 0),
        FoundStory(id: 10, peer: nil, author: "Unavailable", views: 42),
        FoundStory(id: 11, peer: 1, author: "Mismatch", storyPeer: 2, views: nil),
        FoundStory(id: 12, peer: -1, author: "No reference", views: nil),
    ]
    let coordinate: Value = .record(["latitude": 25.2048, "longitude": 55.2708])
    let venue: Value = .record(["city": .string(names[3]), "street": .string(names[2]), "distance": "2 km"])
    func example(_ name: String, _ items: [FoundStory], loading: Bool = false, cache: Bool = true, more: Bool = false,
                 total: Int, location: Value = .null, details: Value = .null) -> ScreenExample {
        ScreenExample(name: name, state: ["coordinate": location], functions: ["storySearch.venueDetails": details],
                      events: ["appear": [], "scrollEnd": [], "rightButton": [], "openMaps": []]) { _ in
            let libraries = LoomTelegramLibraries.registry()
            libraries.implementSource("storySearch.results") { _, _, update in
                update(foundPage(items, loading: loading, cache: cache, more: more, total: total))
                return {}
            }
            return libraries
        }
    }
    return [
        example("empty", [], total: 0),
        example("loading", [], loading: true, cache: false, more: true, total: 0),
        example("retry-without-cache", [], cache: false, more: true, total: 0, location: coordinate),
        example("venue-empty", [], total: 0, location: coordinate, details: venue),
        example("one", [one], total: 1),
        example("mixed", mixed, more: true, total: 100, location: coordinate, details: venue),
    ]
}
