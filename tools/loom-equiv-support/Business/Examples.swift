import LoomCore
import BusinessFixture
import TelegramCore

func businessExamples() -> [ScreenExample] {
    let london = TimeZoneList.Item(id: "Europe/London", title: "London", utcOffset: 0)
    let others = [
        TimeZoneList.Item(id: "Asia/Kathmandu", title: "Kathmandu", utcOffset: 20_700),
        TimeZoneList.Item(id: "Asia/Kolkata", title: FixtureDomain.strings[2], utcOffset: 19_800),
        TimeZoneList.Item(id: "America/St_Johns", title: FixtureDomain.strings[3], utcOffset: -12_600),
        TimeZoneList.Item(id: "America/New_York", title: "New York", utcOffset: -18_000),
        TimeZoneList.Item(id: "Unknown/Zone", title: "", utcOffset: 1),
    ]
    var examples = [ScreenExample(name: "loading", functions: ["businessTimezones.state": .record(["ready": false])],
                                  events: ["key": ["return"]], observedSlots: ["query"])]
    let queries = ["", "lOnDoN", "uTc+5.75", ":30", "absent", FixtureDomain.strings[3]]
    for items in FixtureDomain.lists(first: london, others: others) {
        for selected in [london, others[0]] {
            for (index, query) in queries.enumerated() {
                examples.append(ScreenExample(name: "\(items.count)-\(selected.id)-search-\(index)",
                                              state: ["query": .string(query)], events: ["key": ["return"]],
                                              observedSlots: ["query"], makeLibrary: { log in
                    timezoneFixture(items, selected: selected, effect: log.effect)
                }))
            }
        }
    }
    return examples
}
