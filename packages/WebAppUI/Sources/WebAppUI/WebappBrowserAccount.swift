import AppAnalytics
import HiddenChats
import InputDataUI
import LoomApp
import PlatformServices
import SwiftSignalKit
import TelegramContext
import TelegramCore

struct WebappBrowserAccount {
    let stateContext: () -> BrowserStateContext
    let origin: (BrowserTabData.Data, AnalyticsContext?) -> BrowserAnalyticsOrigin
    let store: (BrowserTabData.Data) -> PlatformWebStore
    let avatars: (LoomImageSource) -> any LoomPeerAvatarSource
    let prepareWebApp: (BrowserTabData.Data, Bool, [String: Any]) -> Signal<(RequestWebViewResult, AttachMenuBot?, BotAppSettings?), RequestWebViewError>?
    let pageBackend: WebpageBackend
}

extension WebappBrowserAccount {
    init(_ context: any AccountContextProtocol) {
        stateContext = { .get(context) }
        origin = { BrowserAnalyticsOrigin(account: context, data: $0, inherited: $1) }
        store = { .tab($0, account: context.account.id.int64, visibility: HiddenChatsContext.context(for: context.account).current) }
        avatars = { LoomPeerAvatars.make(account: context.account, fallback: $0, placeholderFont: { _ in .avatar(8) }) }
        prepareWebApp = { tab, attach, theme in
            guard let bot = tab.peer?.id else { return nil }
            let engine = context.engine
            let request: Signal<RequestWebViewResult, RequestWebViewError>
            switch tab {
            case let .mainapp(_, source):
                request = engine.messages.requestMainWebView(peerId: context.peerId, botId: bot, source: source, themeParams: theme, compact: false, fullscreen: false)
            case let .simple(_, url, _, source):
                request = engine.messages.requestSimpleWebView(botId: bot, url: url, source: source, themeParams: theme)
            case let .webapp(_, peer, _, url, payload, thread, reply, fromMenu):
                request = engine.messages.requestWebView(peerId: peer, botId: bot, url: url, payload: payload, themeParams: theme, fromMenu: fromMenu, replyToMessageId: reply, threadId: thread)
            case let .straight(_, _, _, result):
                request = .single(result)
            default:
                return nil
            }
            let menu: Signal<AttachMenuBot?, RequestWebViewError> = attach
                ? (engine.messages.getAttachMenuBot(botId: bot, cached: true) |> map(Optional.init) |> mapError { _ in .generic })
                : .single(nil)
            let settings = engine.data.get(TelegramEngine.EngineData.Item.Peer.BotAppSettings(id: bot)) |> deliverOnMainQueue |> castError(RequestWebViewError.self)
            return combineLatest(request, menu, settings)
        }
        pageBackend = WebpageBackend(context)
    }
}
