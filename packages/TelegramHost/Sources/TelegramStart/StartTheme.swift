import AppWiring
import ColorPalette
import Foundation
import InputDataUI
import LoomUI
import PlatformServices
import SwiftSignalKit
import TelegramTheme

enum StartTheme {
    static func install(isDark: Bool? = nil) {
        LoomImageNames.named = TelegramVectorIcons.bundledNamed
        LoomPicture.applyContentFilter = { ContentFilter.current.applyBGRA(&$0, width: $1, height: $2, bytesPerRow: $3) }
        telegramUpdateTheme(updateTheme(with: .defaultTheme.withUpdatedToDefault(dark: isDark ?? (Platform.current.application.effectiveAppearance == .dark))), animated: false)
        AppTheme.installHostFonts()
    }

    static func colorTitleBar(of window: PortableWindow) -> Disposable {
        let skin = Signal<Void, NoError> { subscriber in
            subscriber.putNext(())
            let observation = NotificationCenter.default.addObserver(forName: LoomSkinHost.changed, object: nil, queue: nil) { _ in subscriber.putNext(()) }
            return ActionDisposable { NotificationCenter.default.removeObserver(observation) }
        }
        return (combineLatest(appearanceSignal, skin) |> deliverOnMainQueue).start(next: { [weak window] appearance, _ in
            let colors = appearance.presentation.colors, bar = LoomSkinHost.titlebar
            window?.root.backgroundColor = (colors.isDark ? bar?.night : bar?.day) ?? colors.background.cgColor
        })
    }

    static func environment(for presentation: TelegramPresentationTheme, app: LoomUIEnvironment) -> LoomUIEnvironment {
        guard presentation !== theme else { return app }
        return app.derived {
            var context = app.context
            context.theme = AppTheme.loomTheme(presentation)
            return context
        }
    }
}
