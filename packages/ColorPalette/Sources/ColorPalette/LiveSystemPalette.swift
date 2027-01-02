import Foundation
import Colors
import PlatformServices

final class LiveSystemPalette: ColorPalette {
    private let underSelectedLock = NSLock()
    private var underSelectedCache: (accent: PlatformColor, value: PlatformColor)?

    init(_ palette: ColorPalette) {
        super.init(palette.info, colors: Array(palette.colors), outgoing: palette.outgoing, live: {
            LiveSystemPalette.color($0, accent: LiveSystemPalette.systemAccent) ?? palette.colors[$0.rawValue]
        })
    }

    private static func system(_ color: PlatformSystemColor) -> PlatformColor { Platform.current.application.systemColor(color, appearance: nil) }
    private static var systemAccent: PlatformColor? {
        Platform.current.application.accentColor.map { PlatformColor(red: $0.red, green: $0.green, blue: $0.blue, alpha: $0.alpha) }
    }

    private static let window = PlatformColor(0x323232)
    private static let control = PlatformColor(0x1E1E1E)
    private static let secondaryLabel = PlatformColor(0xffffff, 0.55)

    private static func color(_ key: PaletteColor, accent: @autoclosure () -> PlatformColor?) -> PlatformColor? {
        switch key {
        case .background:
            return PlatformColor(0x282828)
        case .grayBackground, .bubbleBackground_incoming, .fileActivityForegroundBubble_incoming:
            return window
        case .link, .accent, .accentIcon, .webPreviewActivity, .fileActivityBackground, .waveformForeground, .chatReplyTitle,
             .bubbleBackgroundHighlight_outgoing, .linkBubble_incoming, .fileActivityForegroundBubble_outgoing:
            return accent()
        case .selectText, .selectTextBubble_incoming:
            return accent()?.darker()
        case .accentSelect, .bubbleBorder_outgoing:
            return accent()?.darker(amount: 0.2)
        case .grayIcon, .grayText:
            return secondaryLabel
        case .listGrayText:
            return secondaryLabel.darker(amount: 0.1)
        case .redUI:
            return PlatformColor(0xFF453A)
        case .greenUI:
            return PlatformColor(0x32D74B)
        case .text, .chatReplyTextEnabled:
            return PlatformColor(0xffffff, 0.85)
        case .chatReplyTextDisabled:
            return PlatformColor(0xffffff, 0.25)
        case .listBackground:
            return control.darker(amount: 0.05)
        case .chatBackground:
            return control
        case .border:
            return PlatformColor(0x3d3d3d)
        case .chatReplyTextDisabledBubble_outgoing, .linkBubble_outgoing:
            return .white
        case .groupPeerNameRed:
            return system(.red)
        case .groupPeerNameBlue:
            return system(.blue)
        case .groupPeerNameGreen:
            return system(.green)
        case .groupPeerNameOrange:
            return system(.orange)
        case .bubbleBackgroundHighlight_incoming:
            return window.lighter(amount: 0.2)
        case .selectTextBubble_outgoing:
            return PlatformColor(0x464646)
        default:
            return nil
        }
    }

    override var currentColors: [PlatformColor] {
        let accent = LiveSystemPalette.systemAccent
        return PaletteColor.all.map { liveColor($0, accent: accent) }
    }

    override func liveColor(_ key: PaletteColor) -> PlatformColor {
        return liveColor(key, accent: LiveSystemPalette.systemAccent)
    }

    private func liveColor(_ key: PaletteColor, accent: @autoclosure () -> PlatformColor?) -> PlatformColor {
        switch key {
        case .fileActivityForeground:
            return underSelectedColor
        case .waveformForegroundBubble_outgoing:
            return colors[PaletteColor.grayIconBubble_outgoing.rawValue]
        default:
            return LiveSystemPalette.color(key, accent: accent()) ?? colors[key.rawValue]
        }
    }

    override var bubbleBackground_outgoing: [PlatformColor] {
        return LiveSystemPalette.systemAccent.map { [$0.darker(amount: 0.2)] } ?? outgoing
    }

    override var underSelectedColor: PlatformColor {
        let accent = self.accent
        underSelectedLock.lock()
        defer { underSelectedLock.unlock() }
        if let cache = underSelectedCache, cache.accent == accent {
            return cache.value
        }
        let value = ColorPalette.underSelectedColor(accent: accent, background: background, parent: parent)
        underSelectedCache = (accent, value)
        return value
    }

    override var namedColors: [(name: String, color: PlatformColor)] {
        return []
    }
}
