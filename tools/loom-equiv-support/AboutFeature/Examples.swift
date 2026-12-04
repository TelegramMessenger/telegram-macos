import AboutFeatureFixture
import Cocoa
import LoomCore

func aboutFeatureExamples() -> [ScreenExample] {
    let header = aboutFeatureImage(width: 240, height: 160)
    let icon = aboutFeatureImage(width: 49, height: 47)
    let wideIcon = aboutFeatureImage(width: 88, height: 36)
    let feature = AboutFeatureConfiguration.Feature(icon: icon, title: "Private", description: "See the [details](https://example.com/private).")
    let rtl = "هذا عنوان عربي طويل لاختبار التفاف النص والاتجاه في النافذة"
    let longName = String(repeating: "A long feature name for a narrow window ", count: 5)
    let many = [
        .init(icon: wideIcon, title: "Zulu", description: ""),
        .init(icon: icon, title: longName, description: "Uses a different icon size."),
        feature,
        .init(icon: icon, title: rtl, description: "اقرأ [التفاصيل](https://example.com/rtl)."),
        feature,
        .init(icon: icon, title: "", description: "An unnamed feature."),
        .init(icon: icon, title: "Alpha", description: rtl),
    ]
    let lowLight = NSColor(srgbRed: 0.7999, green: 0.7999, blue: 0.7999, alpha: 1)
    let highLight = NSColor(srgbRed: 0.8001, green: 0.8001, blue: 0.8001, alpha: 0.5)
    let tinyAlpha = NSColor(srgbRed: 0, green: 0.014, blue: 0.04, alpha: 0.001)

    return [
        ScreenExample(name: "Document defaults", events: aboutFeatureEvents()),
        aboutFeatureExample("Empty model", title: ""),
        aboutFeatureExample("One row and an image", header: header, features: [feature], footer: "",
                            toggle: .init(icon: nil, title: "Off", description: ""), buttonImage: "icon.premiumLock"),
        aboutFeatureExample("Sticker wins over image", header: header, sticker: .diamond, color: lowLight,
                            description: "About the [network](https://example.com/network).",
                            toggle: .init(icon: icon, title: "On", isOn: true), buttonImage: ""),
        aboutFeatureExample("Seven ordered rows with long and RTL text", sticker: .monkey_unsee, color: highLight,
                            title: rtl, description: rtl, features: many, footer: "اقرأ [المزيد](https://example.com/more).",
                            toggle: .init(icon: wideIcon, title: longName, description: rtl, isOn: true), closeLink: true),
        aboutFeatureExample("Unknown button image and sub-byte tint alpha", header: header, color: tinyAlpha,
                            footer: "[Help](https://example.com/help)", buttonImage: "icon.unknownAboutFeature"),
        aboutFeatureExample("Display P3 header tint", header: header,
                            color: NSColor(displayP3Red: 0.12, green: 0.96, blue: 0.23, alpha: 0.8)),
    ]
}

private func aboutFeatureImage(width: Int, height: Int) -> CGImage {
    let image = NSImage(size: CGSize(width: width, height: height), flipped: false) { rect in
        NSColor.white.setFill()
        rect.fill()
        return true
    }
    guard let bitmap = image.cgImage(forProposedRect: nil, context: nil, hints: nil) else {
        preconditionFailure("Could not make fixture image")
    }
    return bitmap
}

private func aboutFeatureEvents(closeLink: Bool = false) -> [String: [Value]] {
    ["primary": [], "cancel": [], "key": [closeLink ? "return" : "escape"], "linked": [.bool(closeLink)]]
}

private func aboutFeatureExample(_ name: String, header: CGImage? = nil, sticker: LocalAnimatedSticker? = nil, color: NSColor = .clear,
                                 title: String = "About this feature", description: String = "", features: [AboutFeatureConfiguration.Feature] = [],
                                 footer: String? = nil, toggle: AboutFeatureConfiguration.Toggle? = nil, buttonImage: String? = nil,
                                 closeLink: Bool = false) -> ScreenExample {
    func makeScreen(_ observations: ScreenObservations?) -> AboutFeatureLoomLibrary.Screen {
        let configuration = AboutFeatureConfiguration(
            headerImage: header, headerSticker: sticker, headerBackgroundColor: color, title: title, description: description,
            features: features, footerText: footer, buttonTitle: "Continue",
            buttonCallback: { observations?.effect("accept", []) },
            toggle: toggle, confirmCallback: { on in observations?.effect("confirm", [.bool(on)]) }
        )
        return AboutFeatureLoomLibrary.make(configuration: configuration, buttonImage: buttonImage)
    }

    return ScreenExample(name: name, state: makeScreen(nil).state, events: aboutFeatureEvents(closeLink: closeLink), makeLibrary: {
        makeScreen($0).libraries
    })
}
