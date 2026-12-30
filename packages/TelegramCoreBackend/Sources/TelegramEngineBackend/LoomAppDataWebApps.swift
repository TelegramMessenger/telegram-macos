import Foundation
import LoomCore
import LoomTelegramAPI
import SwiftSignalKit
import TelegramCore

extension LoomAppDataAccountBackend {
    struct Browser { let tabs: AppValueSignal, find: AppValueSignal, start: () -> Void }
    public func browser(tabs: AppValueSignal, find: AppValueSignal, start: @escaping () -> Void) -> (String, () -> Void) {
        return register(\.browsers, Browser(tabs: tabs, find: find, start: start))
    }

    public enum WebApp {
        case main(EnginePeer.Id, RequestSimpleWebViewSource), simple(String?, RequestSimpleWebViewSource)
        case menu(EnginePeer.Id, String?, String?, Bool, EngineMessage.Id?, Int64?), resolved(RequestWebViewResult)
    }
    public func prepareWebApp(_ app: WebApp, bot: EnginePeer.Id, attach: Bool, theme: [String: Any]) -> (
        String, () -> Void, Signal<(RequestWebViewResult, AttachMenuBot?, BotAppSettings?), RequestWebViewError>) {
        let launch = ValuePipe<Void>()
        let (key, close) = register(\.pendingWebApps, { launch.putNext(()) })
        let result = launch.signal() |> take(1) |> castError(RequestWebViewError.self) |> mapToSignal { [engine] _ -> Signal<(RequestWebViewResult, AttachMenuBot?, BotAppSettings?), RequestWebViewError> in
            let request: Signal<RequestWebViewResult, RequestWebViewError>
            switch app {
            case let .main(peer, source):
                request = engine.messages.requestMainWebView(peerId: peer, botId: bot, source: source, themeParams: theme, compact: false, fullscreen: false)
            case let .simple(url, source): request = engine.messages.requestSimpleWebView(botId: bot, url: url, source: source, themeParams: theme)
            case let .menu(peer, url, payload, fromMenu, replyTo, thread):
                request = engine.messages.requestWebView(peerId: peer, botId: bot, url: url, payload: payload, themeParams: theme, fromMenu: fromMenu, replyToMessageId: replyTo, threadId: thread)
            case let .resolved(value): request = .single(value)
            }
            let menu: Signal<AttachMenuBot?, RequestWebViewError> = attach
                ? (engine.messages.getAttachMenuBot(botId: bot, cached: true) |> map(Optional.init) |> mapError { _ in .generic })
                : .single(nil)
            let settings = engine.data.get(EngineItem.Peer.BotAppSettings(id: bot)) |> deliverOnMainQueue |> castError(RequestWebViewError.self)
            return combineLatest(request, menu, settings)
        }
        return (key, close, result)
    }
}

public extension LoomAppDataRequests {
    func send(_ action: LoomAppDataAction, through dispatch: (String, String) -> Void, _ start: @escaping () -> Void) {
        dispatch(action.rawValue, reserve(action, start))
    }
    func run<T, E>(_ action: LoomAppDataAction, through dispatch: @escaping (String, String) -> Void, _ signal: Signal<T, E>) -> Signal<T, E> {
        Signal { subscriber in
            let disposable = MetaDisposable()
            let ticket = self.reserve(action) { disposable.set(signal.start(next: subscriber.putNext, error: subscriber.putError, completed: subscriber.putCompletion)) }
            dispatch(action.rawValue, ticket)
            return ActionDisposable {
                disposable.dispose()
                Queue.mainQueue().async { self.cancel(ticket) }
            }
        }
    }
}

extension LoomAppDataAccountBackend {
    struct LiveSession {
        let requests = LoomAppDataRequests()
        let state: (@escaping (Value) -> Void) -> () -> Void, dispatch: (String, String) -> Void
        func send(_ action: LoomAppDataAction, _ start: @escaping () -> Void) { requests.send(action, through: dispatch, start) }
        func run<T, E>(_ action: LoomAppDataAction, _ signal: Signal<T, E>) -> Signal<T, E> { requests.run(action, through: dispatch, signal) }
    }
    public func webPage(state: @escaping (@escaping (Value) -> Void) -> () -> Void, dispatch: @escaping (String, String) -> Void) -> (
    key: String, close: () -> Void, biometry: (EnginePeer.Id) -> Signal<TelegramBotBiometricsState?, NoError>,
    setBiometry: (EnginePeer.Id, TelegramBotBiometricsState) -> Void, attached: (EnginePeer.Id?) -> Signal<Bool, NoError>,
    button: (EnginePeer.Id, String) -> Signal<ReplyMarkupButton, GetRequestedWebViewButtonError>,
    read: (EnginePeer.Id, String) -> Signal<String?, NoError>, write: (EnginePeer.Id, String, String?) -> Signal<Never, BotStorageError>,
    clear: (EnginePeer.Id) -> Signal<Never, BotStorageError>, canSend: (EnginePeer.Id) -> Signal<Bool, NoError>,
    allow: (EnginePeer.Id) -> Signal<Never, NoError>, blocked: (EnginePeer.Id) -> Signal<Bool, NoError>,
    share: (EnginePeer.Id, Bool) -> Signal<Bool, NoError>, invoke: (EnginePeer.Id, String, String) -> Signal<String, InvokeBotCustomMethodError>,
    send: (EnginePeer.Id, String, String) -> Signal<Never, SendWebViewDataError>, enableSensitive: () -> Void) {
        let page = LiveSession(state: state, dispatch: dispatch)
        let (key, close) = register(\.webPages, page), engine = self.engine, blocked = { [weak context = hooks.context] in context?.blockedPeersContext }
        return (key, close, { page.run(.webBiometry, engine.data.subscribe(EngineItem.Peer.BotBiometricsState(id: $0))) },
            { id, state in page.send(.webSetBiometry) { engine.peers.updateBotBiometricsState(peerId: id, update: { _ in state }) } },
            { id in page.run(.webActiveAttachment, engine.messages.attachMenuBots() |> take(1) |> map { bots in
                bots.contains { $0.peer.id == id && !$0.flags.contains(.notActivated) }
            }) }, { page.run(.webRequestedButton, engine.peers.getRequestedWebViewButton(botId: $0, requestId: $1)) },
            { page.run(.webReadStorage, engine.data.get(EngineItem.Peer.BotStorageValue(id: $0, key: $1))) },
            { page.run(.webWriteStorage, engine.peers.setBotStorageValue(peerId: $0, key: $1, value: $2)) },
            { page.run(.webClearStorage, engine.peers.clearBotStorage(peerId: $0)) }, { page.run(.webCanSend, engine.messages.canBotSendMessages(botId: $0)) },
            { page.run(.webAllowSend, engine.messages.allowBotSendMessages(botId: $0)) },
            { page.run(.webBlocked, engine.data.get(EngineItem.Peer.IsBlocked(id: $0)) |> map { $0.knownValue ?? false }) },
            { page.run(.webShareContact, engine.shareBotContact($0, unblock: $1, blocked: blocked)) },
            { page.run(.webCustomMethod, engine.messages.invokeBotCustomMethod(botId: $0, method: $1, params: $2)) },
            { page.run(.webSendData, engine.messages.sendWebViewData(botId: $0, buttonText: $1, data: $2)) },
            { page.send(.webEnableSensitive) { engine.enableSensitiveMedia() } })
    }
}

private extension TelegramEngine {
    func shareBotContact(_ bot: EnginePeer.Id, unblock: Bool, blocked: @escaping () -> BlockedPeersContext?) -> Signal<Bool, NoError> {
        account.postbox.loadedPeerWithId(account.peerId) |> deliverOnMainQueue |> mapToSignal { [account] peer -> Signal<Bool, NoError> in
            guard let peer = peer as? TelegramUser, let phone = peer.phone, !phone.isEmpty else { return .complete() }
            let contact = TelegramMediaContact(firstName: peer.firstName ?? "", lastName: peer.lastName ?? "", phoneNumber: phone, peerId: peer.id, vCardData: nil)
            let send = enqueueMessages(account: account, peerId: bot, messages: [
                .message(text: "", attributes: [], inlineStickers: [:], mediaReference: .standalone(media: contact), threadId: nil,
                         replyToMessageId: nil, replyToStoryId: nil, localGroupingKey: nil, correlationId: nil, bubbleUpEmojiOrStickersets: [])
            ]) |> mapToSignal { ids -> Signal<Bool, NoError> in
                guard let id = ids.first ?? nil else { return .single(true) }
                return account.pendingMessageManager.pendingMessageStatus(id) |> filter { $0.0 == nil } |> take(1) |> map { _ in true }
            }
            guard unblock else { return send }
            guard let context = blocked() else { return .complete() }
            return context.remove(peerId: bot) |> deliverOnMainQueue |> map { _ in false }
            |> then(send |> castError(BlockedPeersContextRemoveError.self)) |> `catch` { _ in .complete() }
        }
    }
}
