import InlineStickerLayer; import PlatformServices
import FeatureNavigation
import Foundation
import AppAnalytics
import Strings
import LockdownMode
import LoomAppKit; import FoundationUtils
import LoomCore
import LoomUI
import TelegramCore
import Postbox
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

public class WebappRecentlyUsed: ValueEquatable {
    public func isValueEqual(to rhs: WebappRecentlyUsed) -> Bool { self === rhs }
    public var tabdata: BrowserTabData
    public init(tabdata: BrowserTabData) { self.tabdata = tabdata }
}

public struct WebappsState: Equatable {
    public var recentlyUsed: [WebappRecentlyUsed] = []
    public init(recentlyUsed: [WebappRecentlyUsed] = []) { self.recentlyUsed = recentlyUsed }
}

private let accountHolder = Atomic<[AccountRecordId: BrowserStateContext]>(value: [:])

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

    private init(context: any AccountContextProtocol) {
        self.context = context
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

    public static func focusedWindow(for context: any AccountContextProtocol) -> Window? {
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

    public static func checkActive(_ active: [AccountRecordId]) {
        for key in accountHolder.with({ $0.keys }) where !active.contains(key) {
            cleanup(key)
        }
    }

    public static func checkKey(_ event: PlatformInputEvent) -> PlatformInputEvent? {
        guard event.modifiers.contains(.command) else { return event }
        let keyCodes: [KeyboardKey] = [.Escape, .Zero, .One, .Two, .Three, .Four, .Five, .Six, .Seven, .Eight, .Nine]
        var invoked = false
        for value in accountHolder.with({ $0.values }) where value.browser?.window === event.hostWindow {
            if isCloseTabKey(event) {
                value.browser?.closeTab()
                invoked = true
            } else if keyCodes.contains(where: { $0.rawValue == event.keyPress }) {
                (event.hostWindow as? Window)?.sendEvent(event)
                invoked = true
            }
        }
        return invoked ? nil : event
    }

    static func isCloseTabKey(_ event: PlatformInputEvent) -> Bool {
        event.characters?.lowercased() == "w"
    }

    public private(set) var browser: WebappBrowserController? = nil
    private let context: any AccountContextProtocol
    private let browserState: Promise<[BrowserTabData]> = Promise([])
    private var joinChatOperations: [BrowserTabData.Unique: JoinChatWebViewOperation] = [:]

    public func show(_ browser: WebappBrowserController) {
        guard !browser.markAsDeinit else { return }
        self.browser = browser
        browser.show()
        browserState.set(browser.publicState)
    }

    public func hide(close: Bool = true) {
        hide(close: close, cancelJoinOperations: true)
    }

    func hide(close: Bool, cancelJoinOperations: Bool) {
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

    private let statePromise = ValuePromise<WebappsState>(.init(), ignoreRepeated: true)
    private let stateValue = Atomic<WebappsState>(value: .init())

    public struct FullState: Equatable {
        public struct ResolvedRecently: Equatable {
            public let tab: BrowserTabData
            public init(tab: BrowserTabData) { self.tab = tab }
        }

        public struct Recommended: Equatable {
            public let peer: EnginePeer
            public init(peer: EnginePeer) { self.peer = peer }
        }

        public let opened: [BrowserTabData]
        public let state: WebappsState
        public let recentlyMenu: [ResolvedRecently]
        public let recommended: [Recommended]
        public let recentUsedApps: [Recommended]

        public init(opened: [BrowserTabData], state: WebappsState, recentlyMenu: [ResolvedRecently], recommended: [Recommended], recentUsedApps: [Recommended]) {
            self.opened = opened; self.state = state; self.recentlyMenu = recentlyMenu
            self.recommended = recommended; self.recentUsedApps = recentUsedApps
        }
    }

    public func fullState() -> Signal<FullState, NoError> {
        let context = self.context
        return combineLatest(statePromise.get(), browserState.get()) |> mapToSignal { value, browserState in
            let recommendedList: (Signal<[EnginePeer.Id]?, NoError>) -> Signal<[FullState.Recommended], NoError> = { signal in
                signal |> mapToSignal { appIds in
                    guard let appIds else { return .single([]) }
                    return context.engine.data.subscribe(EngineDataMap(appIds.map(TelegramEngine.EngineData.Item.Peer.Peer.init))) |> map { peers in
                        appIds.compactMap { (peers[$0] as? EnginePeer).map(FullState.Recommended.init) }
                    }
                }
            }
            let recommendedApps = recommendedList(context.engine.peers.recommendedAppPeerIds())
            let recentUsedApps = combineLatest(recommendedList(context.engine.peers.recentApps() |> map(Optional.init)), FeatureHiddenChatsHooks.context(for: context.account).visibility) |> map { apps, visibility in
                Array(apps.filter { $0.peer._asPeer().botInfo?.flags.contains(.hasWebApp) == true && visibility.allowsActivity(from: $0.peer.id) }.prefix(10))
            }
            let combinedRecentApps: [FullState.ResolvedRecently] = value.recentlyUsed.compactMap { recent in
                browserState.contains(where: { $0.unique == recent.tabdata.unique }) ? nil : .init(tab: recent.tabdata)
            }
            return combineLatest(recommendedApps, recentUsedApps) |> map { recommendedApps, recentUsedApps in
                let recommended = recommendedApps.filter { rec in !recentUsedApps.contains(where: { $0.peer.id == rec.peer.id }) }
                return FullState(opened: browserState, state: value, recentlyMenu: combinedRecentApps, recommended: recommended, recentUsedApps: recentUsedApps)
            }
        }
    }

    private func updateState(_ f: (inout WebappsState) -> Void) {
        statePromise.set(stateValue.modify { var current = $0; f(&current); return current })
    }

    public func add(_ recently: WebappRecentlyUsed) {
        guard recently.tabdata.peer?.addressName != context.appConfiguration.getStringValue("verify_age_bot_username", orElse: ""),
              recently.tabdata.data.canBeRecent else { return }
        updateState { current in
            if let index = current.recentlyUsed.firstIndex(where: { $0.tabdata.unique == recently.tabdata.unique }) {
                current.recentlyUsed.move(at: index, to: 0)
                current.recentlyUsed[0] = recently
            } else {
                current.recentlyUsed.insert(recently, at: 0)
            }
        }
    }

    public func setExternalState(_ unique: BrowserTabData.Unique, external: WebpageModalState) {
        updateState { current in
            guard let index = current.recentlyUsed.firstIndex(where: { $0.tabdata.unique == unique }) else { return }
            var tabdata = current.recentlyUsed[index].tabdata
            tabdata.external = external
            current.recentlyUsed[index] = WebappRecentlyUsed(tabdata: tabdata)
        }
    }

    public func getExternal(_ unique: BrowserTabData.Unique) -> WebpageModalState? {
        stateValue.with { $0.recentlyUsed.first(where: { $0.tabdata.unique == unique })?.tabdata.external }
    }

    public func closeAll() { hide() }

    func openJoinChatWebView(botId: PeerId, url: String?, queryId: Int64, peerId: PeerId?, analyticsContext: AnalyticsContext?) {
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

    public func open(tab: BrowserTabData.Data, uniqueId: BrowserTabData.Unique? = nil, scope: LockdownMode.Scope? = nil) {
        open(tab: tab, uniqueId: uniqueId, analyticsContext: nil, scope: scope)
    }

    public func open(tab: BrowserTabData.Data, uniqueId: BrowserTabData.Unique? = nil, analyticsContext: AnalyticsContext?, scope: LockdownMode.Scope? = nil) {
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
        let request = BrowserDecision(origin: origin)
        let invoke: (Bool) -> Void = { [weak self] confirmed in
            request.resolve {
                guard !cancelled.with({ $0 }), let self else { complete(false); return }
                guard LockdownMode.effectiveRule(for: tab.lockdownCategory, scope: scope) != .never else {
                    let information = tab.lockdownCategory == .miniApps ? L.lockdown.blockedMiniApps : L.lockdown.blockedLinks
                    LoomAppUI.toast(information, for: self.browser?.window ?? context.window)
                    complete(false)
                    return
                }
                if confirmed, let peer = tab.peer { FastSettings.markWebAppAsConfirmed(peer.id, accountId: context.peerId) }
                if let browser = self.browser, !browser.markAsDeinit {
                    browser.addConfirmed(tab, uniqueId: uniqueId, analyticsContext: origin.context)
                    browser.makeKeyAndOrderFront()
                } else {
                    guard let controller = WebappBrowserController(context: context, initialTab: tab, initialUniqueId: uniqueId, analyticsContext: origin.context) else {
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
            let window = (browser?.markAsDeinit == false ? browser?.window : nil) ?? context.window
            let title = category == .miniApps ? L.lockdown.confirmOpenMiniAppTitle : L.inApp.linksOpenLinkTitle
            let blocked = category == .miniApps ? L.lockdown.blockedMiniApps : L.lockdown.blockedLinks
            presented = true
            confirmLockdownCategory(for: window, category: category, scope: scope, title: title, information: tab.lockdownInformation, action: L.lockdown.confirmOpen, blockedInformation: blocked, useLoomCaption: true) { confirmed in
                if confirmed { invoke(false) } else { request.resolve { complete(false) } }
            }
        } else if let peer = tab.peer, FastSettings.shouldConfirmWebApp(peer.id, accountId: context.peerId), peer.addressName != verifyAgeBot {
            let signal = context.engine.data.get(TelegramEngine.EngineData.Item.Peer.BotPrivacyPolicyUrl(id: peer.id)) |> take(1) |> deliverOnMainQueue
            policyDisposable.set(origin.preserving(signal).start(next: { [weak self] privacyUrl in
                guard !cancelled.with({ $0 }), let self else { return }
                let window = self.browser?.markAsDeinit == false ? self.browser?.window : context.window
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
