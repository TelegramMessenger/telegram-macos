import AppAnalytics
import InputDataUI
import LoomUI
import TelegramContext

struct WebappBrowserAccount {
    let stateContext: () -> BrowserStateContext
    let origin: (BrowserTabData.Data, AnalyticsContext?) -> BrowserAnalyticsOrigin
    let avatars: (LoomImageSource) -> any LoomPeerAvatarSource
}

extension WebappBrowserAccount {
    init(_ context: any AccountContextProtocol) {
        stateContext = { .get(context) }
        origin = { BrowserAnalyticsOrigin(account: context, data: $0, inherited: $1) }
        avatars = { LoomPeerAvatars.make(account: context.account, fallback: $0, placeholderFont: { _ in .avatar(8) }) }
    }
}
