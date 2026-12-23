import AppAnalytics
import FeatureNavigation
import InputDataUI
import LoomUI
import PlatformServices
import TelegramContext

struct WebappBrowserAccount {
    let stateContext: () -> BrowserStateContext
    let origin: (BrowserTabData.Data, AnalyticsContext?) -> BrowserAnalyticsOrigin
    let store: (BrowserTabData.Data) -> PlatformWebStore
    let avatars: (LoomImageSource) -> any LoomPeerAvatarSource
}

extension WebappBrowserAccount {
    init(_ context: any AccountContextProtocol) {
        stateContext = { .get(context) }
        origin = { BrowserAnalyticsOrigin(account: context, data: $0, inherited: $1) }
        store = { .tab($0, account: context.account.id.int64, visibility: FeatureHiddenChatsHooks.context(for: context.account).current) }
        avatars = { LoomPeerAvatars.make(account: context.account, fallback: $0, placeholderFont: { _ in .avatar(8) }) }
    }
}
