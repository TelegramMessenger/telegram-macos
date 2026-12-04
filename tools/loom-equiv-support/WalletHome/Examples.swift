import LoomCore
import LoomTelegram
import WalletHomeFixture

func walletHomeExamples() -> [ScreenExample] {
    let titles = ["Alex", String(repeating: "A long display name ", count: 8), "\u{0645}\u{062D}\u{0645}\u{062F}", ""]
    let cases = [
        ("waiting-for-source", walletHomeFixture(phase: nil, publishesHome: false)),
        ("unknown-state", walletHomeFixture(phase: nil, address: nil, balance: nil, collectiblesTab: true, collapse: [1])),
        ("creating", walletHomeFixture(phase: "creating", address: nil, walt: true, daily: 0)),
        ("empty", walletHomeFixture(phase: "empty", address: nil, walt: false, earnings: 0, previous: -1, daily: 1)),
        ("restoring-no-address", walletHomeFixture(phase: "restoring", address: nil, titles: ["Alex"])),
        ("restoring-saved-address", walletHomeFixture(phase: "restoring", twoStep: false, signing: true, titles: titles, collapse: [1])),
        ("failed", walletHomeFixture(phase: "failed", address: "", twoStep: true, earnings: -1, titles: ["Alex"])),
        ("below-threshold", walletHomeFixture(balance: nil, earnings: 9_999_999_999, previous: 1, collapse: [1])),
        ("missing-rate", walletHomeFixture(balance: .min, currency: "TRY", hasRate: false, collapse: [1])),
        ("at-threshold", walletHomeFixture(balance: 999_999, earnings: 10_000_000_000, daily: 2, minimum: 1_000_000_000, titles: ["Alex"], collapse: [0.6])),
        ("walt-and-previous", walletHomeFixture(walt: true, previous: 1)),
        ("earnings-and-previous", walletHomeFixture(earnings: 10_000_000_001, previous: 1)),
        ("walt-and-earnings", walletHomeFixture(walt: true, earnings: 10_000_000_000)),
        ("all-hidden-history", walletHomeFixture(twoStep: false, hiddenRows: true)),
        ("mixed-visibility-history", walletHomeFixture(twoStep: false, titles: titles, hiddenRows: true)),
        ("all-banners", walletHomeFixture(twoStep: false, lightness: 0.8001, walt: true, earnings: .max, previous: 3_123_456_789, minimum: 3_123_456_789, apps: true, currency: "GBP", titles: titles, more: true, collapse: [1])),
        ("loading-history", walletHomeFixture(signing: true, previous: .max, daily: 5, currency: "AUD", titles: titles, more: true, loading: true, collapse: [0.59])),
        ("continuous-history", walletHomeFixture(daily: 21, minimum: 100_000_000, titles: ["Alex"], more: true, continuous: true)),
        ("empty-collectibles-tab", walletHomeFixture(collectiblesTab: true)),
        ("more-collectibles", walletHomeFixture(collectiblesTab: true, moreCollectibles: true)),
        ("refreshing-collectibles", walletHomeFixture(collectiblesTab: true, moreCollectibles: true, refreshing: true)),
        ("loading-collectibles", walletHomeFixture(collectiblesTab: true, moreCollectibles: true, loadingCollectibles: true)),
        ("one-gift", walletHomeFixture(collectiblesTab: true, gifts: [true])),
        ("mixed-collectibles", walletHomeFixture(collectiblesTab: true, gifts: [false, true, false], suppress: ["item-0"])),
        ("suppressed-gift", walletHomeFixture(collectiblesTab: true, gifts: [true, false], suppress: ["item-0"])),
        ("all-suppressed", walletHomeFixture(titles: titles, collectiblesTab: true, gifts: [true], suppress: ["item-0"])),
        ("gift-while-restoring", walletHomeFixture(phase: "restoring", collectiblesTab: true, gifts: [true])),
        ("collapsed-between-thresholds", walletHomeFixture(collapse: [0.6, 0.55])),
        ("expanded-at-threshold", walletHomeFixture(collapse: [0.8, 0.5, 0.55])),
        ("pending-duplicate", walletHomeFixture(titles: titles, animatedId: "1")),
        ("no-matching-animation", walletHomeFixture(titles: titles, animatedId: "missing")),
        ("transactions-selected", walletHomeFixture(titles: titles, gifts: [false, true], refreshing: true)),
    ]
    let picks = ["currency:EUR", "passcode", "keys", "apps", "info", "unknown"]
    return cases.enumerated().map { index, example in
        ScreenExample(name: example.0, functions: example.1.functions, events: [
            "rightButton": [], "menuPicked": [.string(picks[index % picks.count])], "loadMore": ["list"],
        ], observedSlots: ["headerTitle", "headerSubtitle"], makeLibrary: { _ in
            let libraries = LoomLibraries(LoomTelegramLibraries.declarations)
            if example.1.functions["walletHome.state"] == nil {
                libraries.implementSource("walletHome.state") { _, _, _ in {} }
            }
            for (name, values) in example.1.headers {
                libraries.implementSource(name) { _, _, update in
                    values.forEach(update)
                    return {}
                }
            }
            return libraries
        })
    }
}
