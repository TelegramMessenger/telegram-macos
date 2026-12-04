import LoomCore
import PremiumBoardingFixture

func premiumBoardingExamples() -> [ScreenExample] {
    func example(_ name: String, state: [String: Value] = [:], _ configure: (inout BoardingSample) -> Void) -> ScreenExample {
        var sample = BoardingSample()
        configure(&sample)
        return ScreenExample(name: name, state: state, events: ["buy": [], "close": [], "loaded": [], "scrollEnd": []],
                             observedSlots: ["months"]) { log in sample.library(effect: log.effect) }
    }
    let mixed = ["unknown", "business_intro", "stories", "business", "more_upload", "business_links", "double_limits", "stories", "business_intro"]
    return [
        example("loading") { $0.months = [3] },
        example("empty order") { $0.order = [] },
        example("one existing business") { $0.order = ["business"] },
        example("mixed order and periods", state: ["months": 6]) {
            $0.order = mixed
            $0.months = [24, 12, 1, 6, 3]
        },
        example("discount at a Float rounding boundary") {
            $0.months = [1, 6]
            $0.prices = [50, 126]
        },
        example("business first and duplicated") { $0.order = ["business", "stories", "business"] },
        example("business sections") {
            $0.entry = .business
            $0.order = mixed
        },
        example("business empty") {
            $0.entry = .business
            $0.order = ["unknown"]
        },
        example("standalone", state: ["focus": "toggle_ads"]) {
            $0.entry = .standalone
            $0.order = mixed
            $0.ads = true
            $0.premium = true
        },
        example("grace payment unavailable") {
            $0.entry = .grace
            $0.canPay = false
        },
        example("limited no limit") { $0.entry = .limited(nil) },
        example("limited one") { $0.entry = .limited(1) },
        example("premium status") { $0.premium = true },
        example("open page", state: ["offset": 128, "months": 3]) {
            $0.openPage = true
            $0.order = ["stories"]
        },
        example("empty name and slug") {
            $0.name = ""
            $0.entry = .gift(sent: false, recipient: true, slug: "", unclaimed: true)
            $0.premium = true
            $0.canPay = false
        },
        example("long RTL gift") {
            $0.name = FixtureDomain.strings[3] + FixtureDomain.strings[2]
            $0.entry = .gift(sent: false, recipient: false, slug: String(repeating: "👩🏽‍💻", count: 21), unclaimed: true)
        },
        example("twenty character slug") {
            $0.entry = .gift(sent: false, recipient: true, slug: String(repeating: "e\u{301}", count: 20), unclaimed: true)
        },
        example("UTF-16 cap splits a surrogate") {
            $0.prefix = String(repeating: "a", count: 16_374)
            $0.entry = .gift(sent: false, recipient: true, slug: "😀", unclaimed: true)
        },
        example("sent gift with rich peer title") {
            $0.name = "[Ada](elsewhere) **name**"
            $0.giftDays = 365
            $0.entry = .gift(sent: true, recipient: false, slug: nil, unclaimed: false)
        },
        example("custom emoji pack") {
            $0.name = FixtureDomain.strings[3]
            $0.emojiStatus = true
            $0.packTitle = "Pack [literal](url) **stars**"
        },
        example("claimed gift") {
            $0.entry = .gift(sent: false, recipient: true, slug: "claimed", unclaimed: false)
        },
        example("self gift") {
            $0.entry = .gift(sent: true, recipient: true, slug: "self", unclaimed: true)
            $0.canPay = false
        },
        example("sent gift") { $0.entry = .gift(sent: true, recipient: false, slug: "sent", unclaimed: true) },
        example("gift without slug") { $0.entry = .gift(sent: false, recipient: true, slug: nil, unclaimed: true) },
        example("profile emoji status") {
            $0.name = FixtureDomain.strings[3]
            $0.emojiStatus = true
        },
    ] + [0, 999, 1000, 2500, 3_500_000, 1_000_000_000_000, Int.max, -1].map { size in
        example("upload bytes \(size)") {
            $0.order = ["more_upload"]
            $0.bytes = size
        }
    }
}
