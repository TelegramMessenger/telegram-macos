import GroupsInCommonFixture
import LoomCore

func groupsInCommonExamples() -> [ScreenExample] {
    let largeID: Int64 = 1 << 54
    let names: [(Int64, String?)] = [
        (largeID + 1, FixtureDomain.strings[2]),
        (largeID, FixtureDomain.strings[3]),
        (30, nil),
        (18, ""),
        (22, "Same title"),
        (19, "Same title"),
        (7, "<unknown>"),
        (11, "Hidden"),
    ]
    func example(
        _ name: String,
        standalone: Bool,
        rows: [(Int64, String?)] = [],
        page: PageState? = .ready(canLoadMore: false),
        hidden: [Int64] = [],
        privateIds: [Int64]? = nil,
        nextPage: [(Int64, String?)]? = nil,
        useProfileTheme: Bool = true,
        unconvertibleColor: Bool = false
    ) -> ScreenExample {
        ScreenExample(name: name, state: ["standalone": .bool(standalone)], events: ["scrollEnd": []], makeLibrary: { observations in
            groupsLibrary(rows: rows, themed: !standalone && useProfileTheme, page: page, hidden: hidden, privateIds: privateIds, nextPage: nextPage, unconvertibleColor: unconvertibleColor) { name, args in
                observations.effect(name, args)
            }
        })
    }
    return [
        example("before-source", standalone: true, page: nil),
        example("empty-loading", standalone: false, page: .loading),
        example("empty-ready", standalone: true),
        example("one", standalone: true, rows: [(5, "Hiking")]),
        example("many-standalone", standalone: true, rows: names, hidden: [11]),
        example("many-themed", standalone: false, rows: names, hidden: [11]),
        example("embedded-default-theme", standalone: false, rows: names, hidden: [11], useProfileTheme: false),
        example("unconvertible-theme-color", standalone: false, rows: [(5, "Hiking"), (8, "Reading")], unconvertibleColor: true),
        example("private-visibility", standalone: false, rows: names, hidden: [18], privateIds: [18, 22]),
        example("private-empty", standalone: false, rows: names, privateIds: []),
        example("loading-with-cached-rows", standalone: false, rows: names, page: .loading, hidden: [11]),
        example("next-page", standalone: true, rows: [(55, "Reading")], page: .ready(canLoadMore: true), nextPage: [(6, "Hiking")]),
        example("many-paged", standalone: false, rows: (1...160).reversed().map { (Int64($0), "Group \($0)") }, page: .ready(canLoadMore: true)),
        example("fallback-peer-names", standalone: true, rows: [
            (-1, "<anonymous>"), (2, "<deleted>"), (3, "<phone>"), (4, "<named>"),
            (5, "<community>"), (6, "<folder>"), (7, "<repost>"),
        ]),
    ]
}
