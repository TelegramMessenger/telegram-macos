import Cocoa
import TelegramCore
import ThemeSettings
import ColorPalette
import SwiftSignalKit
import Postbox
import TGUIKit
import InAppSettings
import Localization
import TelegramTheme
import TelegramContext
import TelegramUtils
import InputDataUI
import AlertsUI
import LocalAnimations
import TelegramIconsTheme
import FoundationUtils
import TelegramMediaUtils
import TelegramLinks
import ChatHistoryModel
import FilePanels
import WallpaperUI
import AppAnalytics

public func generateSingleColorImage(size: CGSize, color: NSColor) -> CGImage? {
    return generateImage(size, contextGenerator: { size, context in
        context.clear(size.bounds)
        context.setFillColor(color.cgColor)
        context.fill(CGRect(origin: CGPoint(), size: size))
    })
}


public func generateSettingsMenuPeerColorsLabelIcon(peer: Peer?, context: any AccountContextProtocol, isDark: Bool = theme.colors.isDark) -> CGImage {
    var colors:[PeerNameColors.Colors] = []
    if let nameColor = peer?.nameColor, let peer = peer, !peer.isGroup && !peer.isSupergroup {
        colors.append(nameColor.nameColors(context, isDark: isDark))
    }
    if let nameColor = peer?.profileColor {
        colors.append(context.peerNameColors.getProfile(nameColor, dark: isDark))
    }
    return  generateSettingsMenuPeerColorsLabelIcon(colors: colors)
}

public func generateSettingsMenuPeerColorsLabelIcon(colors: [PeerNameColors.Colors]) -> CGImage {
    let iconWidth: CGFloat = 24.0
    let iconSpacing: CGFloat = 18.0
    let borderWidth: CGFloat = 2.0
    
    if colors.isEmpty {
        return generateSingleColorImage(size: CGSize(width: iconWidth, height: iconWidth), color: .clear)!
    }

    return generateImage(CGSize(width: CGFloat(max(0, colors.count - 1)) * iconSpacing + CGFloat(colors.count == 0 ? 0 : 1) * iconWidth, height: 24.0), rotatedContext: { size, context in
        context.clear(CGRect(origin: CGPoint(), size: size))
        
        for i in 0 ..< colors.count {
            let iconFrame = CGRect(origin: CGPoint(x: CGFloat(i) * iconSpacing, y: 0.0), size: CGSize(width: iconWidth, height: iconWidth))
            context.setBlendMode(.copy)
            context.setFillColor(NSColor.clear.cgColor)
            context.fillEllipse(in: iconFrame.insetBy(dx: -borderWidth, dy: -borderWidth))
            context.setBlendMode(.normal)
            
            if let image = generatePeerNameColorImage(nameColor: colors[i], isDark: false, bounds: iconFrame.size, size: iconFrame.size) {
                context.saveGState()
                context.translateBy(x: iconFrame.midX, y: iconFrame.midY)
                context.scaleBy(x: 1.0, y: -1.0)
                context.translateBy(x: -iconFrame.midX, y: -iconFrame.midY)
                context.draw(image, in: iconFrame)
                context.restoreGState()
            }
        }
    })!
}


public func generatePeerNameColorImage(nameColor: PeerNameColors.Colors, isDark: Bool, bounds: CGSize = CGSize(width: 40.0, height: 40.0), size: CGSize = CGSize(width: 40.0, height: 40.0)) -> CGImage? {
    return generateImage(bounds, rotatedContext: { contextSize, context in
        let bounds = CGRect(origin: CGPoint(), size: contextSize)
        context.clear(bounds)
        
        let circleBounds = CGRect(origin: CGPoint(x: floorToScreenPixels((bounds.width - size.width) / 2.0), y: floorToScreenPixels((bounds.height - size.height) / 2.0)), size: size)
        context.addEllipse(in: circleBounds)
        context.clip()
        
        if let secondColor = nameColor.secondary {
            var firstColor = nameColor.main
            var secondColor = secondColor
            if isDark, nameColor.tertiary == nil {
                firstColor = secondColor
                secondColor = nameColor.main
            }
            
            context.setFillColor(secondColor.cgColor)
            context.fill(circleBounds)
            
            if let thirdColor = nameColor.tertiary {
                context.move(to: CGPoint(x: contextSize.width, y: 0.0))
                context.addLine(to: CGPoint(x: contextSize.width, y: contextSize.height))
                context.addLine(to: CGPoint(x: 0.0, y: contextSize.height))
                context.closePath()
                context.setFillColor(firstColor.cgColor)
                context.fillPath()
                
                context.setFillColor(thirdColor.cgColor)
                context.translateBy(x: contextSize.width / 2.0, y: contextSize.height / 2.0)
                context.rotate(by: .pi / 4.0)
                
                let rectSide = size.width / 40.0 * 18.0
                let rectCornerRadius = round(size.width / 40.0 * 4.0)
                
                let path = CGPath(roundedRect: CGRect(origin: CGPoint(x: -rectSide / 2.0, y: -rectSide / 2.0), size: CGSize(width: rectSide, height: rectSide)), cornerWidth: rectCornerRadius, cornerHeight: rectCornerRadius, transform: nil)
                context.addPath(path)
                context.fillPath()
            } else {
                context.move(to: .zero)
                context.addLine(to: CGPoint(x: contextSize.width, y: 0.0))
                context.addLine(to: CGPoint(x: 0.0, y: contextSize.height))
                context.closePath()
                context.setFillColor(firstColor.cgColor)
                context.fillPath()
            }
        } else {
            context.setFillColor(nameColor.main.cgColor)
            context.fill(circleBounds)
        }
    })
}

public struct CloudThemesCachedData {
    public let themes: [TelegramTheme]

    public init(themes: [TelegramTheme]) {
        self.themes = themes
    }
}


public struct AppearanceAccentColor : Equatable {
    public let accent: PaletteAccentColor
    public let cloudTheme: TelegramTheme?
    public let cachedTheme: InstallCloudThemeCachedData?
    public init(accent: PaletteAccentColor, cloudTheme: TelegramTheme?, cachedTheme: InstallCloudThemeCachedData? = nil) {
        self.accent = accent
        self.cloudTheme = cloudTheme
        self.cachedTheme = cachedTheme
    }
}

public struct InstallCloudThemeCachedData : Equatable {
    public let palette: ColorPalette
    public let wallpaper: Wallpaper
    public let cloudWallpaper: TelegramWallpaper?

    public init(palette: ColorPalette, wallpaper: Wallpaper, cloudWallpaper: TelegramWallpaper?) {
        self.palette = palette
        self.wallpaper = wallpaper
        self.cloudWallpaper = cloudWallpaper
    }
}
public enum InstallThemeSource : Equatable {
    case local(ColorPalette)
    case cloud(TelegramTheme, InstallCloudThemeCachedData?)
}


enum MonochromeThemeIntroStore {
    private static let key = "monochromeThemeTried"

    static var tried: Bool {
        return UserDefaults.standard.bool(forKey: key)
    }

    static func markTried() {
        if !tried {
            UserDefaults.standard.set(true, forKey: key)
        }
    }
}

public func toggleDarkMode(context: any AccountContextProtocol) {
    requestDarkModeToggle(context: context) {
        verifyAlert_button(for: context.window, header: L.darkMode.confirmNightModeHeader, information: L.darkMode.confirmNightModeText, ok: L.darkMode.confirmNightModeOK, successHandler: { _ in
            applyDarkModeToggle(context: context, disableAutoNight: true)
        })
    }
}

func requestDarkModeToggle(context: any AccountContextProtocol, confirm: @escaping () -> Void) {
    let nightSettings = autoNightSettings(accountManager: context.sharedContext.accountManager) |> take(1) |> deliverOnMainQueue
    _ = nightSettings.start(next: { settings in
        if settings.systemBased || settings.schedule != nil {
            confirm()
        } else {
            applyDarkModeToggle(context: context, disableAutoNight: false)
        }
    })
}

func applyDarkModeToggle(context: any AccountContextProtocol, disableAutoNight: Bool) {
    if disableAutoNight {
        sendThemeModeChange(dark: !theme.colors.isDark)
        _ = context.sharedContext.accountManager.transaction { transaction -> Void in
            transaction.updateSharedData(ApplicationSharedPreferencesKeys.autoNight, { entry in
                let settings: AutoNightThemePreferences = entry?.get(AutoNightThemePreferences.self) ?? AutoNightThemePreferences.defaultSettings
                return PreferencesEntry(settings.withUpdatedSystemBased(false).withUpdatedSchedule(nil))
            })
            transaction.updateSharedData(ApplicationSharedPreferencesKeys.themeSettings, { entry in
                let settings = entry?.get(ThemePaletteSettings.self) ?? ThemePaletteSettings.defaultTheme
                return PreferencesEntry(settings.withUpdatedToDefault(dark: !theme.colors.isDark).withUpdatedDefaultIsDark(!theme.colors.isDark))
            })
        }.start()
    } else {
        sendThemeModeChange(dark: !theme.colors.isDark)
        _ = updateThemeInteractivetly(accountManager: context.sharedContext.accountManager, f: { settings -> ThemePaletteSettings in
            return settings.withUpdatedToDefault(dark: !theme.colors.isDark).withUpdatedDefaultIsDark(!theme.colors.isDark)
        }).start()
    }
}

func sendThemeModeChange(dark: Bool) {
    Analytics.shared.send(AnalyticsEvents.settingsChange(.appearanceThemeMode(dark ? .dark : .light)))
}

func sendThemeModeSystem() {
    Analytics.shared.send(AnalyticsEvents.settingsChange(.appearanceThemeMode(.system)))
}
