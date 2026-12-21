import Cocoa
import ColorPalette
import TelegramCore
import LoomAppKit; import Colors

private extension PeerNameColors.Colors {
    init?(colors: EngineAvailableColorOptions.MultiColorPack) {
        let values = colors.colors
        guard let main = values.first else { return nil }
        self.init(
            main: NSColor(rgb: main),
            secondary: values.count > 1 ? NSColor(rgb: values[1]) : nil,
            tertiary: values.count > 2 ? NSColor(rgb: values[2]) : nil
        )
    }
}

extension PeerNameColors {
    public func getProfile(_ color: PeerNameColor, dark: Bool = false, subject: Subject = .background, fallbackToRawColor: Bool = true) -> Colors {
        let key = color.rawValue
        func match(_ light: [Int32: Colors], _ darkColors: [Int32: Colors]) -> Colors? {
            dark ? darkColors[key] ?? light[key] : light[key]
        }
        switch subject {
        case .background: break
        case .palette: if let colors = match(profilePaletteColors, profilePaletteDarkColors) { return colors }
        case .stories: if let colors = match(profileStoryColors, profileStoryDarkColors) { return colors }
        }
        if let colors = match(profileColors, profileDarkColors) { return colors }
        if fallbackToRawColor, case let .other(value) = color { return Colors(main: NSColor(UInt32(bitPattern: value))) }
        return Colors(main: NSColor(rgb: 0xcc5049))
    }

    public static func with(availableReplyColors: EngineAvailableColorOptions, availableProfileColors: EngineAvailableColorOptions) -> PeerNameColors {
        let replies = availableReplyColors.options
        let profile = availableProfileColors.options
        let background = parsedColors(profile, pack: \.background)
        let palette = parsedColors(profile, pack: \.palette)
        let stories = parsedColors(profile, pack: \.stories)
        let fallback = replies.isEmpty ? PeerNameColors.defaultValue : nil
        let replyColors = fallback.map { (light: $0.colors, dark: $0.darkColors) } ?? parsedColors(replies, pack: \.background)
        let channelBoostLevel = Dictionary(replies.compactMap { opt in opt.value.requiredChannelMinBoostLevel.map { (opt.key, $0) } }, uniquingKeysWith: { _, new in new })
        let groupBoostLevel = Dictionary(replies.compactMap { opt in opt.value.requiredGroupMinBoostLevel.map { (opt.key, $0) } }, uniquingKeysWith: { _, new in new })
        return PeerNameColors(
            colors: replyColors.light,
            darkColors: replyColors.dark,
            displayOrder: fallback?.displayOrder ?? orderedKeys(replies),
            profileColors: background.light,
            profileDarkColors: background.dark,
            profilePaletteColors: palette.light,
            profilePaletteDarkColors: palette.dark,
            profileStoryColors: stories.light,
            profileStoryDarkColors: stories.dark,
            profileDisplayOrder: orderedKeys(profile),
            nameColorsChannelMinRequiredBoostLevel: channelBoostLevel,
            nameColorsGroupMinRequiredBoostLevel: groupBoostLevel
        )
    }

    private static func parsedColors(
        _ options: [EngineAvailableColorOptions.Option],
        pack: (EngineAvailableColorOptions.ColorOption) -> EngineAvailableColorOptions.MultiColorPack?
    ) -> (light: [Int32: Colors], dark: [Int32: Colors]) {
        var light: [Int32: Colors] = [:]
        var dark: [Int32: Colors] = [:]
        for option in options {
            if let value = pack(option.value.light).flatMap(Colors.init(colors:)) { light[option.key] = value }
            if let value = option.value.dark.flatMap(pack).flatMap(Colors.init(colors:)) { dark[option.key] = value }
        }
        return (light, dark)
    }

    private static func orderedKeys(_ options: [EngineAvailableColorOptions.Option]) -> [Int32] {
        var seen = Set<Int32>()
        return options.compactMap { seen.insert($0.key).inserted ? $0.key : nil }
    }
}
