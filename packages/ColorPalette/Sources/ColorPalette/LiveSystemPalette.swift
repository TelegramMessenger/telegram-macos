import Cocoa
import Colors
import PlatformServices

@available(macOS 10.14, *)
final class LiveSystemPalette: ColorPalette {
    private let underSelectedLock = NSLock()
    private var underSelectedCache: (accent: NSColor, value: NSColor)?

    init(_ palette: ColorPalette) {
        super.init(palette.info, colors: Array(palette.colors), outgoing: palette.outgoing, live: {
            LiveSystemPalette.color($0) ?? palette.colors[$0.rawValue]
        })
    }

    private static var systemAccent: NSColor? {
        Platform.current.application.accentColor.map { NSColor(deviceRed: $0.red, green: $0.green, blue: $0.blue, alpha: $0.alpha) }
    }

    private static func deviceColor(_ color: NSColor) -> NSColor {
        return color.usingColorSpaceName(NSColorSpaceName.deviceRGB)!
    }

    private static let window = NSColor(0x323232)
    private static let control = NSColor(0x1E1E1E)
    private static let secondaryLabel = NSColor(0xffffff, 0.55)

    private static func color(_ key: PaletteColor) -> NSColor? {
        switch key {
        case .background:
            return NSColor(0x282828)
        case .grayBackground, .bubbleBackground_incoming, .fileActivityForegroundBubble_incoming:
            return window
        case .link, .accent, .accentIcon, .webPreviewActivity, .fileActivityBackground, .waveformForeground, .chatReplyTitle,
             .bubbleBackgroundHighlight_outgoing, .linkBubble_incoming, .fileActivityForegroundBubble_outgoing:
            return systemAccent
        case .selectText, .selectTextBubble_incoming:
            return systemAccent?.darker()
        case .accentSelect, .bubbleBorder_outgoing:
            return systemAccent?.darker(amount: 0.2)
        case .grayIcon, .grayText:
            return secondaryLabel
        case .listGrayText:
            return secondaryLabel.darker(amount: 0.1)
        case .redUI:
            return NSColor(0xFF453A)
        case .greenUI:
            return NSColor(0x32D74B)
        case .text, .chatReplyTextEnabled:
            return NSColor(0xffffff, 0.85)
        case .chatReplyTextDisabled:
            return NSColor(0xffffff, 0.25)
        case .listBackground:
            return control.darker(amount: 0.05)
        case .chatBackground:
            return control
        case .border:
            return NSColor(0x3d3d3d)
        case .chatReplyTextDisabledBubble_outgoing, .linkBubble_outgoing:
            return deviceColor(NSColor.white)
        case .groupPeerNameRed:
            return deviceColor(NSColor.systemRed)
        case .groupPeerNameBlue:
            return deviceColor(NSColor.systemBlue)
        case .groupPeerNameGreen:
            return deviceColor(NSColor.systemGreen)
        case .groupPeerNameOrange:
            return deviceColor(NSColor.systemOrange)
        case .bubbleBackgroundHighlight_incoming:
            return window.lighter(amount: 0.2)
        case .selectTextBubble_outgoing:
            return NSColor(0x464646)
        default:
            return nil
        }
    }

    override func liveColor(_ key: PaletteColor) -> NSColor {
        switch key {
        case .fileActivityForeground:
            return underSelectedColor
        case .waveformForegroundBubble_outgoing:
            return colors[PaletteColor.grayIconBubble_outgoing.rawValue]
        default:
            return LiveSystemPalette.color(key) ?? colors[key.rawValue]
        }
    }

    override var bubbleBackground_outgoing: [NSColor] {
        return LiveSystemPalette.systemAccent.map { [$0.darker(amount: 0.2)] } ?? outgoing
    }

    override var underSelectedColor: NSColor {
        let accent = self.accent
        underSelectedLock.lock()
        defer { underSelectedLock.unlock() }
        if let cache = underSelectedCache, cache.accent.isEqual(accent) {
            return cache.value
        }
        let value = ColorPalette.underSelectedColor(accent: accent, background: background, parent: parent)
        underSelectedCache = (accent, value)
        return value
    }

    override var namedColors: [(name: String, color: NSColor)] {
        return []
    }
}
