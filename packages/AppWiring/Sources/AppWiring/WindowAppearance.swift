import ColorPalette
import Foundation
import LoomCore
import LoomUI
import PlatformServices
import TelegramTheme

public final class WindowAppearance {
    private let split: LoomSplit, pages: LoomNavigationHost
    private var phase = 0

    public init(split: LoomSplit, pages: LoomNavigationHost) { (self.split, self.pages) = (split, pages) }

    public func applyTheme() {
        pages.backgroundColor = .clear
        for pane in split.panes where pane.splitPaneIsLoaded { (pane as? LoomScreenHost)?.applyAppearance(theme) }
        split.wallpaperInverted = theme.colors.isDark
        split.wallpaperPhase = phase
        split.wallpaper = LoomWallpaperMode(theme.controllerBackgroundMode, color: Self.opaque)
    }

    public func turnWallpaper() {
        phase = (phase + 7) % 8
        if split.wallpaper != nil { split.wallpaperPhase = phase }
    }

    private static func opaque(_ color: LoomColor) -> LoomColor {
        let rgb = PlatformColor(color).withAlphaComponent(1).sRGB
        func byte(_ channel: CGFloat) -> UInt32 { UInt32((max(0, min(1, channel)) * 255).rounded()) }
        return LoomTheme.rgb(byte(rgb.redComponent) << 16 | byte(rgb.greenComponent) << 8 | byte(rgb.blueComponent))
    }
}
