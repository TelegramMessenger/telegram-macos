import AppKit
import LoomCore
@testable import EntertainmentPanelFixture

func entertainmentPanelExamples() -> [ScreenExample] {
    let white = NSColor(srgbRed: 1, green: 1, blue: 1, alpha: 1)
    let dark = NSColor(srgbRed: 0, green: 0.125, blue: 0.5, alpha: 0.4)
    let wideSticker = CGSize(width: 512, height: 256)
    let tallEffect = CGSize(width: 100, height: 300)

    func example(_ name: String, tabs: [String] = ["emoji", "stickers", "gifs"], selected: Int = 0, edge: Bool = true,
                 backing: NSColor? = nil, overrideDark: Bool? = nil, dark: Bool = false, floating: Bool = true,
                 liquidGlass: Bool = true, blurEnabled: Bool = true, liteBlur: Bool = false, premium: Value = .null) -> ScreenExample {
        ScreenExample(name: name, state: EntertainmentPanelLoomLibrary.initialState(index: selected), events: ["pick": [.int(selected)]]) { observations in
            EntertainmentPanelLoomLibrary.make(
                state: .single(populateTabs(tabs, edge: edge, backing: backing ?? white, overrideDark: overrideDark, dark: dark)),
                shell: .single(shellState(floating: floating, liquidGlass: liquidGlass, blurEnabled: blurEnabled, liteBlur: liteBlur)),
                premium: .single(premium),
                actions: .init(show: { observations.effect("show", [.string($0.rawValue)]) },
                               closePremium: { observations.effect("closePremium", []) },
                               premiumBoarding: { observations.effect("premiumBoarding", []) },
                               scrollUp: { observations.effect("scrollUp", [.string($0.rawValue)]) },
                               selected: { observations.effect("selected", [.int($0)]) },
                               paging: { observations.effect("paging", [.double($0), .bool($1)]) }))
        }
    }

    return [
        example("No available sections", tabs: []),
        example("One section with no floating chrome", tabs: ["stickers"], edge: false, floating: false),
        example("Two avatar sections", tabs: ["stickers", "gifs"], selected: 1, backing: dark, overrideDark: true),
        example("Three sections in menu material", selected: 2, backing: dark, overrideDark: false, dark: true, liquidGlass: false),
        example("Unknown section identifier and non-RGB backing", tabs: ["future", "gifs"], backing: NSColor(patternImage: NSImage(size: CGSize(width: 1, height: 1))), liteBlur: true),
        example("Blur disabled without liquid glass", liquidGlass: false, blurEnabled: false),
        example("Premium sticker without dimensions", premium: premiumState(width: 320, sticker: nil, effect: nil, dark: false)),
        example("Premium sticker and effect with different aspect ratios", premium: premiumState(width: 480, sticker: wideSticker, effect: tallEffect, dark: true)),
        example("Premium sticker with a zero-sized effect", premium: premiumState(width: 350, sticker: wideSticker, effect: .zero, dark: false)),
        example("Premium sticker at zero panel width", premium: premiumState(width: 0, sticker: wideSticker, effect: tallEffect, dark: false)),
    ]
}
