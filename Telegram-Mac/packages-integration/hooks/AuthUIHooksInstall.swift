import Cocoa
import TGUIKit
import TelegramCore
import AuthUI
import SwiftSignalKit
#if APP_STORE
import TelegramUtils
#else
import Sparkle
#endif

#if APP_STORE
private func makeStoreAuthUpdateContext() -> AuthUpdateLoomLibrary.Context {
    let dismissed = ValuePipe<AuthUpdateLoomLibrary.Phase>()
    let status = Signal<AuthUpdateLoomLibrary.Phase, NoError> { subscriber in
        subscriber.putNext(.unavailable)
        let disposables = DisposableSet()
        disposables.add(dismissed.signal().start(next: { subscriber.putNext($0) }))
        disposables.add(storeUpdateAvailability().start(next: { available in
            subscriber.putNext(available ? .ready : .unavailable)
        }))
        return disposables
    }
    return AuthUpdateLoomLibrary.Context(status: status, install: {
        execute(inapp: inAppLink.external(link: itunesAppLink, false))
        dismissed.putNext(.unavailable)
    }, agesUpdate: false)
}
#endif

func installAuthUIHooks() {
    let hooks = AuthUIHooks(executeInApp: { link in
        switch link {
        case let .external(link, confirm):
            execute(inapp: .external(link: link, confirm))
        }
    }, makeUpdateContext: { sharedContext in
        #if APP_STORE
        guard sharedContext is SharedAccountContext else { return nil }
        return makeStoreAuthUpdateContext()
        #else
        guard let context = sharedContext as? SharedAccountContext else { return nil }
        let status = appUpdateStateSignal |> map { state -> AuthUpdateLoomLibrary.Phase in
            switch state.loadingState {
            case let .readyToInstall(item):
                return item.isCritical ? .critical : .ready
            case .installing:
                return .installing
            default:
                return .unavailable
            }
        }
        return AuthUpdateLoomLibrary.Context(status: status, install: {
            updateApplication(sharedContext: context)
        })
        #endif
    })
    AuthUIHooks.install(hooks)
}
