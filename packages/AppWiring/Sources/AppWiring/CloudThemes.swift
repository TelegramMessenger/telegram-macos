import SwiftSignalKit
import TelegramCore
import TelegramTheme
import ThemeSettings

func followCloudTheme(_ context: any AppAccountContext) -> Disposable {
    let actualize = MetaDisposable(), apply = MetaDisposable()
    let account = context.account, accountManager = context.sharedContext.accountManager
    let isRepeated: Atomic<Bool> = Atomic(value: false)
    let changes = appearanceSignal |> distinctUntilChanged(isEqual: { $0.presentation.cloudTheme == $1.presentation.cloudTheme })
        |> take(until: { _ in .init(passthrough: isRepeated.swap(true), complete: false) }) |> deliverOnMainQueue
    let follow = changes.start(next: { [weak context] appearance in
        guard let cloudTheme = appearance.presentation.cloudTheme else {
            let palette = appearance.presentation.colors
            actualize.set(applyTheme(accountManager: accountManager, account: account, theme: nil).start())
            apply.set(updateThemeInteractivetly(accountManager: accountManager) { $0.withUpdatedPalette(palette).withUpdatedCloudTheme(nil) }.start())
            return
        }
        _ = applyTheme(accountManager: accountManager, account: account, theme: cloudTheme).start()
        actualize.set((actualizedTheme(account: account, accountManager: accountManager, theme: cloudTheme) |> deliverOnMainQueue).start(next: { [weak context] cloudTheme in
            guard let context else { return }
            apply.set(AppTheme.downloadAndApplyCloudTheme(context: context, theme: cloudTheme, install: theme.cloudTheme?.id != cloudTheme.id).start())
        }))
    })
    return ActionDisposable { follow.dispose(); actualize.dispose(); apply.dispose() }
}
