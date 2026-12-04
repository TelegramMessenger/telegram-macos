import LoomCore
@testable import ChannelStatsSectionsFixture

func channelStatsSectionsExamples() -> [ScreenExample] {
    func example(_ name: String, channel: Bool = true, monetization: Bool = true, stars: Bool = true,
                 onlyMonetization: Bool = false, available: Set<String> = ["statistics", "boosts", "monetization", "stars"]) -> ScreenExample {
        let presentation = fixtureTabs(channel: channel, monetization: monetization, stars: stars,
                                       onlyMonetization: onlyMonetization, available: available)
        return ScreenExample(name: name, state: presentation.state, observedSlots: ["tabs"], makeLibrary: { _ in
            presentation.libraries
        })
    }

    return [
        ScreenExample(name: "document defaults", observedSlots: ["tabs"], makeLibrary: { _ in defaultTabsLibraries() }),
        example("unavailable", available: []),
        example("statistics only", available: ["statistics"]),
        example("boosts only", available: ["boosts"]),
        example("stars only", available: ["stars"]),
        example("all sections"),
        example("group", channel: false),
        example("monetization and stars", onlyMonetization: true),
        example("monetization only", stars: false, onlyMonetization: true),
        example("unavailable boosts and revenue", available: ["statistics", "stars"]),
        example("revenue disabled", monetization: false),
    ]
}
