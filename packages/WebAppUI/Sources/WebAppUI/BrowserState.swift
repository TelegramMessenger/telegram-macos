import InlineStickerLayer; import PlatformServices
import HiddenChats
import Foundation
import AppAnalytics
import Strings
import LockdownMode
import LoomCore
import LoomUI
import TelegramCore
import SwiftSignalKit
import InAppSettings
import TelegramContext
import TelegramUtils
import LockdownDialogs
import InputDataUI

extension BrowserTabData.Data {
    var lockdownInformation: String {
        switch self {
        case let .tonsite(url), let .instantView(url, _, _), let .game(url, _, _): return url
        default: return peer.map { L.browser.stateOpenMiniAppInfo($0._asPeer().displayTitle) } ?? ""
        }
    }

    var lockdownScope: LockdownMode.Scope {
        switch self {
        case .tonsite, .instantView: return .extended
        default: return .baseline
        }
    }

    var lockdownCategory: LockdownMode.Category {
        switch self {
        case .mainapp, .webapp, .simple, .straight, .game: return .miniApps
        case .tonsite, .instantView: return .links
        }
    }
}

let accountHolder = Atomic<[AccountRecordId: BrowserStateContext]>(value: [:])

public final class BrowserStateContext {
    public static func termsHeader(context: any AccountContextProtocol, peer: EnginePeer, onInfo: @escaping () -> Void) -> ModalAlertData.Header {
        let rawPeer = peer._asPeer()
        let avatars = LoomPeerAvatars.make(account: context.account, fallback: (context as? LoomUIContextProviding)?.loomImages, placeholderFont: { _ in .avatar(18) })
        avatars.update([rawPeer])
        let layers: LoomHostedLayerFactory = { element in
            LoomEmojiStatusLayer.make(element, avatars: avatars as? any LoomPeerLookup, context: context)
        }

        let title = rawPeer.displayTitle
        let statusSize = PremiumStatusControl.controlSize(rawPeer, false, left: false)

        var state: [String: Value] = [
            "title": .string(title),
            "avatar": .string(LoomPeerAvatars.name(peer.id)),
        ]
        if let statusSize {
            state["mark"] = .string("peerStatus:\(peer.id.toInt64())")
            state["markWidth"] = .int(Int(statusSize.width))
            state["markHeight"] = .int(Int(statusSize.height))
        }

        let source = LoomScreenSource.bundled(id: "webapp.terms_header", bundle: .module)
        let content: Value = .record(["title": .string(title), "markWidth": state["markWidth"] ?? .null,
                                      "info": LoomParsedSpans(LoomRichMarkdown.parse(L.bot.moreAbout)).asValueList()])
        let region = ModalAlertData.LoomRegion(
            source: source,
            state: state,
            height: ModalAlertData.LoomRegion.measuredHeight(source: source, content: content),
            account: context,
            images: avatars,
            layers: layers,
            onEvent: { name, _ in if name == "info" { onInfo() } }
        )
        return ModalAlertData.Header(id: "header", loom: region)
    }

    init(context: any AccountContextProtocol) {
        self.context = context
        keys = Platform.current.input.monitorLocal([.keyDown]) { [weak self] in self?.takes($0) == true ? nil : $0 }
    }

    public static func get(_ context: any AccountContextProtocol) -> BrowserStateContext {
        let holder = accountHolder.with { $0[context.account.id] }
        if let holder, holder.context === context { return holder }
        if holder != nil { cleanup(context.account.id) }
        return accountHolder.modify {
            var value = $0
            value[context.account.id] = .init(context: context)
            return value
        }[context.account.id]!
    }

    public static func focusedWindow(for context: any AccountContextProtocol) -> PageWindow? {
        guard let holder = accountHolder.with({ $0[context.account.id] }), holder.context === context,
              let window = holder.browser?.window, window.isKeyWindow, window.isVisible else { return nil }
        return window
    }

    public static func cleanup(_ accountId: AccountRecordId) {
        accountHolder.with { $0[accountId] }?.hide(close: true)
        _ = accountHolder.modify { var value = $0; value.removeValue(forKey: accountId); return value }
    }

    public static func focus(_ active: [AccountRecordId]) {
        for accountId in active {
            if let holder = accountHolder.with({ $0[accountId] }), let browser = holder.browser {
                holder.show(browser)
            }
        }
        for (key, holder) in accountHolder.with({ $0 }) where !active.contains(key) {
            holder.hide(close: false)
            if holder.browser == nil {
                _ = accountHolder.modify { var value = $0; if value[key] === holder { value.removeValue(forKey: key) }; return value }
            }
        }
    }

    public static func hideAll() -> () -> Void {
        isCovered = true
        for holder in accountHolder.with({ $0.values }) where holder.browser?.isHidden == false {
            holder.hide(close: false)
            holder.showsLater = true
        }
        return {
            isCovered = false
            for holder in accountHolder.with({ $0.values }) where holder.showsLater { holder.browser.map(holder.show) }
        }
    }

    public static func checkActive(_ active: [AccountRecordId]) {
        for key in accountHolder.with({ $0.keys }) where !active.contains(key) {
            cleanup(key)
        }
    }

    private func takes(_ event: PlatformInputEvent) -> Bool {
        guard let browser, let window = browser.window, window === event.hostWindow, let shortcut = BrowserShortcut(event) else { return false }
        switch shortcut {
        case .closeTab: browser.closeTab()
        case .forwardToWindow:
            guard let event = event as? LoomInputEvent else { return false }
            window.deliver(event)
        }
        return true
    }

    public private(set) var browser: WebappBrowserController? = nil
    private static var isCovered = false
    private var showsLater = false
    private let context: any AccountContextProtocol
    private let browserState: Promise<[BrowserTabData]> = Promise([])
    private var joinChatOperations: [BrowserTabData.Unique: JoinChatWebViewOperation] = [:]
    private var keys: PlatformObservation?

    public func show(_ browser: WebappBrowserController) {
        guard !browser.markAsDeinit else { return }
        self.browser = browser
        showsLater = Self.isCovered
        guard !showsLater else { return }
        browser.show()
        browserState.set(browser.publicState)
    }

    func hide(close: Bool = true, cancelJoinOperations: Bool = true) {
        showsLater = false
        if close, cancelJoinOperations { cancelJoinChatOperations() }
        let browser = self.browser
        browser?.hide({ [weak self, weak browser] in
            guard close, let self, let browser, self.browser === browser else { return }
            self.browser = nil
        }, close: close)
        if close, self.browser == nil || self.browser === browser {
            browserState.set(.single([]))
        }
    }

    public typealias FullState = BrowserAppsState
    private let recentApps = BrowserRecentApps()

    public func fullState() -> Signal<FullState, NoError> {
        let context = self.context
        return recentApps.fullState(opened: browserState.get(), sources: BrowserAppSources(
            recommended: { context.engine.peers.recommendedAppPeerIds() },
            recent: { context.engine.peers.recentApps() },
            peers: { ids in
                context.engine.data.subscribe(EngineDataMap(ids.map(TelegramEngine.EngineData.Item.Peer.Peer.init))) |> map { $0.compactMapValues { $0 } }
            },
            allowsActivity: { HiddenChatsContext.context(for: context.account).visibility |> map { visibility in { visibility.allowsActivity(from: $0) } } }
        ))
    }

    public func add(_ recently: WebappRecentlyUsed) {
        recentApps.add(recently, verifyAgeBot: context.appConfiguration.getStringValue("verify_age_bot_username", orElse: ""))
    }

    public func setExternalState(_ unique: BrowserTabData.Unique, external: WebpageModalState) {
        recentApps.setExternalState(unique, external: external)
    }

    public func getExternal(_ unique: BrowserTabData.Unique) -> WebpageModalState? {
        recentApps.getExternal(unique)
    }

    func openJoinChatWebView(botId: EnginePeer.Id, url: String?, queryId: Int64, peerId: EnginePeer.Id?, analyticsContext: AnalyticsContext?) {
        let uniqueId: BrowserTabData.Unique = .webapp(queryId)
        joinChatOperations.removeValue(forKey: uniqueId)?.cancel(closeTab: true)
        let operation = JoinChatWebViewOperation(context: context, owner: self, botId: botId, url: url, queryId: queryId, peerId: peerId, analyticsContext: analyticsContext, finished: { [weak self] operation in
            guard self?.joinChatOperations[uniqueId] === operation else { return }
            self?.joinChatOperations.removeValue(forKey: uniqueId)
        })
        joinChatOperations[uniqueId] = operation
        operation.start()
    }

    func cancelJoinChatOperation(uniqueId: BrowserTabData.Unique) {
        joinChatOperations.removeValue(forKey: uniqueId)?.cancel(closeTab: false)
    }

    private func cancelJoinChatOperations() {
        let operations = Array(joinChatOperations.values)
        joinChatOperations.removeAll()
        for operation in operations { operation.cancel(closeTab: false) }
    }

    func closeJoinChatTab(uniqueId: BrowserTabData.Unique) { browser?.removeTab(uniqueId) }

    public func open(tab: BrowserTabData.Data, uniqueId: BrowserTabData.Unique? = nil, analyticsContext: AnalyticsContext? = nil, scope: LockdownMode.Scope? = nil) {
        _ = openCancellable(tab: tab, uniqueId: uniqueId, analyticsContext: analyticsContext, scope: scope)
    }

    func openCancellable(tab: BrowserTabData.Data, uniqueId: BrowserTabData.Unique? = nil, analyticsContext: AnalyticsContext?, completion: ((Bool) -> Void)? = nil, scope: LockdownMode.Scope? = nil) -> Disposable {
        let scope = scope ?? tab.lockdownScope
        let cancelled = Atomic(value: false)
        let policyDisposable = MetaDisposable()
        var presented = false
        var completed = false
        let complete: (Bool) -> Void = { opened in
            guard !completed else { return }
            completed = true
            completion?(opened)
        }
        let context = self.context
        let origin = BrowserAnalyticsOrigin(account: context, data: tab, inherited: analyticsContext)
        let request = AnalyticsDecision(context: origin.context, onEnd: origin.end)
        let invoke: (Bool) -> Void = { [weak self] confirmed in
            request.resolve {
                guard !cancelled.with({ $0 }), let self else { complete(false); return }
                guard LockdownMode.effectiveRule(for: tab.lockdownCategory, scope: scope) != .never else {
                    let information = tab.lockdownCategory == .miniApps ? L.lockdown.blockedMiniApps : L.lockdown.blockedLinks
                    LoomAppUI.toast(information, for: self.browser?.window ?? context.hostWindow)
                    complete(false)
                    return
                }
                if confirmed, let peer = tab.peer { AccountPreferences(context.account.id.int64).markWebAppAsConfirmed(peer.id, accountId: context.peerId) }
                if let browser = self.browser, !browser.markAsDeinit {
                    browser.addConfirmed(tab, uniqueId: uniqueId, analyticsContext: origin.context)
                    browser.makeKeyAndOrderFront()
                } else {
                    guard let controller = WebappBrowserController(context: context, account: WebappBrowserAccount(context), initialTab: tab, initialUniqueId: uniqueId, analyticsContext: origin.context) else {
                        complete(false)
                        return
                    }
                    self.show(controller)
                }
                complete(true)
            }
        }
        let verifyAgeBot = context.appConfiguration.getStringValue("verify_age_bot_username", orElse: "")
        let category = tab.lockdownCategory
        if LockdownMode.effectiveRule(for: category, scope: scope) != .allow {
            let window = (browser?.markAsDeinit == false ? browser?.window : nil) ?? context.hostWindow
            let title = category == .miniApps ? L.lockdown.confirmOpenMiniAppTitle : L.inApp.linksOpenLinkTitle
            let blocked = category == .miniApps ? L.lockdown.blockedMiniApps : L.lockdown.blockedLinks
            presented = true
            confirmLockdownCategory(for: window, category: category, scope: scope, title: title, information: tab.lockdownInformation, action: L.lockdown.confirmOpen, blockedInformation: blocked) { confirmed in
                if confirmed { invoke(false) } else { request.resolve { complete(false) } }
            }
        } else if let peer = tab.peer, AccountPreferences(context.account.id.int64).shouldConfirmWebApp(peer.id, accountId: context.peerId), peer.addressName != verifyAgeBot {
            let signal = context.engine.data.get(TelegramEngine.EngineData.Item.Peer.BotPrivacyPolicyUrl(id: peer.id)) |> take(1) |> deliverOnMainQueue
            policyDisposable.set(origin.preserving(signal).start(next: { [weak self] privacyUrl in
                guard !cancelled.with({ $0 }), let self else { return }
                let window = self.browser?.markAsDeinit == false ? self.browser?.window : context.hostWindow
                guard let window else { return }
                let data = ModalAlertData(title: nil, info: L.webApp.firstOpenTerms(privacyUrl ?? L.botInfo.launchInfoPrivacyUrl), description: nil, ok: L.bot.launchApp, options: [], mode: .confirm(text: L.modal.cancel, isThird: false), header: BrowserStateContext.termsHeader(context: context, peer: peer, onInfo: {
                    guard !cancelled.with({ $0 }) else { return }
                    request.resolve {
                        BrowserAppActions.openChatObserved(context, peer.id, analyticsContext: origin.context)
                        LoomModals.closeAll(in: window)
                        complete(false)
                    }
                }))
                presented = true
                showModalAlert(for: window, data: data, completion: { _ in invoke(true) }, cancel: {
                    request.resolve { complete(false) }
                }, onDeinit: {
                    request.dismissed()
                    DispatchQueue.main.async { complete(false) }
                })
            }, completed: {
                if !presented { request.resolve { complete(false) } }
            }))
        } else {
            invoke(false)
        }
        return ActionDisposable {
            _ = cancelled.swap(true)
            let cleanup: () -> Void = {
                policyDisposable.dispose()
                if !presented { request.resolve {} }
                complete(false)
            }
            if Queue.mainQueue().isCurrent() { cleanup() } else { Queue.mainQueue().async(cleanup) }
        }
    }
}
