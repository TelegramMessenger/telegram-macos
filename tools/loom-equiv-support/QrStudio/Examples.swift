import LoomCore
import LoomTelegram
@testable import QrStudioFixture

func qrStudioExamples() -> [ScreenExample] {
    func example(_ name: String, username: String? = "TeLeGrAm", ready: Bool = true, editable: Bool = true,
                 price: Int64? = nil, free: Bool = false, seconds: Double? = nil, temporary: Bool = false,
                 tab: String? = nil, gift: Bool = false, loaded: Bool = true, toast: StudioEvent? = nil) -> ScreenExample {
        ScreenExample(name: name, state: ["sheetOpen": .bool(tab != nil), "activeTab": .string(tab ?? "color")]) { _ in
            let studio = StudioFixture()
            studio.paidPrice = price
            studio.codeState.removeFee = free
            studio.codeState.expires = seconds != nil
            studio.codeState.issuedAt = QrStudioClock.now - studio.codeState.lifetime + (seconds ?? 0)
            if let toast { studio.show(toast) }
            let libraries = LoomTelegramLibraries.registry()
            libraries.implementSource("qrStudio.state") { _, _, update in
                update(studio.state(username: username, hasGift: gift, ready: ready, canEdit: editable, temporary: temporary, loaded: loaded))
                return {}
            }
            libraries.implementSource("qrStudio.pill") { _, _, update in
                update(studio.pill())
                return {}
            }
            return libraries
        }
    }
    return [
        example("loading", ready: false),
        example("read-only", username: nil, editable: false),
        example("colors", tab: "color", toast: .failure),
        example("emoji", tab: "emoji", toast: .emoji),
        example("gifts-loading", tab: "gift", loaded: false),
        example("gifts-empty", tab: "gift", toast: .image),
        example("gifts-populated", tab: "gift", gift: true, toast: .link),
        example("paid", price: 250, toast: .code(.restore)),
        example("large-price", price: 9_007_199_254_740_993),
        example("permanent", price: 250, free: true, toast: .code(.permanent)),
        example("free-minute", price: 250, free: true, seconds: 60, toast: .code(.expire)),
        example("expire-in-minute", price: 250, free: true, seconds: 9.01, toast: .code(.expire, wasFree: true)),
        example("temporary", price: 250, free: true, seconds: 0, temporary: true, toast: .code(.renew)),
    ]
}
