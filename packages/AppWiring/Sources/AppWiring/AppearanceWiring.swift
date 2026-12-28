import ColorPalette
import Foundation
import FoundationUtils
import InAppSettings
import InputDataUI
import LoomUI
import PlatformServices
import Postbox
import SettingsUI
import SwiftSignalKit
import TelegramCore
import TelegramTheme
import ThemeSettings

extension AppTheme {
    private struct Assets: Equatable { let scale: CGFloat, icons = ThemeIconRoles.generation, bubbles = MessageBubbleStyle.generation }

    public static func follow(_ accountManager: AccountManager<TelegramAccountManagerTypes>, launch launchTheme: LaunchThemeSettings, scale: Signal<CGFloat, NoError>,
                              show: @escaping (_ apply: @escaping ((any PlatformAppearanceWindow)?) -> Void) -> Void) -> Disposable {
        let stored = launchTheme.settings, launch = TelegramSkins.shared.resolve(stored)
        LoomSkinHost.unskinned = launch.skinned ? skinBaseColors(stored.palette) : nil
        show { telegramUpdateTheme(updateTheme(with: launch.settings, resolvedSystemPalette: launch.skinned ? launch.settings.palette : nil), window: $0, animated: false) }
        var previous = launch.settings.withUpdatedPalette(theme.colors), inputs = (stored, System.backingScale), revision = 0
        var applied = Assets(scale: System.backingScale), initialTheme: LaunchThemeSettings? = launchTheme
        let themeKey = ApplicationSharedPreferencesKeys.themeSettings
        let liveTheme = accountManager.sharedData(keys: [themeKey]) |> map { view in
            LaunchThemeSettings.resolve(view.entries[themeKey], initial: &initialTheme)
        }
        TelegramSkins.shared.persistTheme = { id, dark in
            _ = updateThemeInteractivetly(accountManager: accountManager) {
                $0.skin?.id == id ? $0 : $0.applyingSkin(id, dark: dark)
            }.start()
        }
        if stored.skin != nil || launch.skinned { TelegramSkins.shared.syncTheme() }
        func display(_ next: TelegramPresentationTheme, settings: ThemePaletteSettings, scale: CGFloat, base: ColorPalette?, switching: Bool) {
            let chat = previous.bubbled != settings.bubbled
            #if os(Linux)
            // Recoloring the full portable window already consumes the frame
            // budget. Avoid scheduling a second appearance transition on top of it.
            let animated = false
            #else
            let animated = !switching && settings.changesLook(from: previous)
            #endif
            previous = settings
            LoomSkinHost.unskinned = base.map(skinBaseColors)
            let assets = Assets(scale: scale)
            if switching, applied == assets, theme.isEqual(next) { return }
            applied = assets
            let commit = { show { telegramUpdateTheme(next, window: $0, animated: animated, chatStyleChanged: !switching && chat) } }
            if animated { LoomAppearance.change(commit) } else { commit() }
        }
        func refresh() {
            let (stored, scale) = inputs, (settings, skinned) = TelegramSkins.shared.resolve(stored)
            revision &+= 1
            guard previous.palette != settings.palette || previous.bubbled != settings.bubbled || previous.wallpaper != settings.wallpaper ||
                  previous.fontSize != settings.fontSize || previous.cloudTheme != settings.cloudTheme || previous.contentFilter != settings.contentFilter ||
                  previous.fontFamily != settings.fontFamily || applied != Assets(scale: scale) else { return }
            resourcesQueue.async { [version = revision] in
                let next = updateTheme(with: settings, resolvedSystemPalette: settings.palette, scaleFactor: scale)
                DispatchQueue.main.async { if revision == version { display(next, settings: settings, scale: scale, base: skinned ? stored.palette : nil, switching: false) } }
            }
        }
        let subscriptions = DisposableSet()
        subscriptions.add(resolvedThemeInputs(settings: liveTheme, backingScale: scale, systemColors: systemThemeColorsSignal()).start(next: { inputs = $0; refresh() }))
        let changes = NotificationCenter.default.addObserver(forName: LoomSkinHost.changed, object: nil, queue: nil) { _ in if !LoomAppearance.isChanging { refresh() } }
        TelegramSkins.shared.prepareAppearance = { runtime, ready in
            let (stored, scale) = inputs
            resourcesQueue.async { [version = revision] in
                let (settings, skinned) = TelegramSkins.resolve(stored, for: runtime)
                let next = updateTheme(with: settings, resolvedSystemPalette: settings.palette, scaleFactor: scale)
                DispatchQueue.main.async {
                    ready(skinned, { version == revision }) {
                        revision &+= 1
                        let prepared = next.withIcons(generateIcons(from: next.colors))
                        display(prepared, settings: settings, scale: scale, base: skinned ? stored.palette : nil, switching: true)
                    }
                }
            }
        }
        subscriptions.add(ActionDisposable {
            NotificationCenter.default.removeObserver(changes)
            TelegramSkins.shared.persistTheme = nil
            TelegramSkins.shared.prepareAppearance = nil
        })
        return subscriptions
    }

    private static func skinBaseColors(_ palette: ColorPalette) -> (LoomUIContext) -> LoomUIContext {
        let style = LoomThemeStyle(colors: LoomTheme.telegram(palette, nextIcon: nil).colors)
        return { context in
            var context = context
            style.apply(to: &context.theme)
            return context
        }
    }
}
