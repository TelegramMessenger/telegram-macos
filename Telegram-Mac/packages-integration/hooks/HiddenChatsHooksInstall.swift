import Cocoa
import HTMLBubbles
import Quartz
import GalleryUI
import InstantPageUI
import AudioPlayerCore
import ChatListUI
import TGUIKit
import SwiftSignalKit
import Postbox
import TelegramCore
import HiddenChats
import HiddenSpace
import HiddenSpaceUI
import SelectPeersUI
import WidgetUI
import SettingsUI
import InAppSettings
import AboutFeatureUI
import LocalAnimations
import Localization

final class HiddenChatsCoordinator {
    static let shared = HiddenChatsCoordinator()

    private static let idleLimit: CFTimeInterval = 5 * 60
    private static let idleEventTypes: [CGEventType] = [.keyDown, .flagsChanged, .mouseMoved, .leftMouseDown, .rightMouseDown, .scrollWheel, .leftMouseDragged]

    private var transition: HiddenSpaceRevealTransition?
    private var observers: [(NotificationCenter, NSObjectProtocol)] = []
    private let passcodeDisposable = MetaDisposable()
    private let hideDisposable = MetaDisposable()
    private var idleTimer: Foundation.Timer?
    private var installed = false

    private init() {
    }

    func install(rootPath: String, accountManager: AccountManager<TelegramAccountManagerTypes>, isPasscodeLocked: Signal<Bool, NoError>) {
        guard !self.installed else {
            return
        }
        self.installed = true
        HiddenChatsStorage.accountManager = accountManager
        HiddenChatsEntry.shared.configure(directory: URL(fileURLWithPath: rootPath).appendingPathComponent("hidden-space", isDirectory: true))
        HiddenChatsEntry.shared.enter = { [weak self] account, slot, origin in
            self?.enter(account: account, slot: slot, origin: origin)
        }
        ExcludedPeersHooks.excludedPeerIds = { account in
            return HiddenChatsContext.context(for: account).visibility |> map { $0.hiddenPeerIds } |> distinctUntilChanged
        }
        HiddenChatsEntry.shared.addChats = { [weak self] account in
            guard let appContext = appDelegate?.currentApplicationContext, appContext.context.account === account else {
                return
            }
            self?.pickChatsToHide(context: appContext.context)
        }
        HiddenChatsEntry.shared.deleteCurrentSpace = { [weak self] account in
            let hidden = HiddenChatsContext.context(for: account)
            guard hidden.isPrivate, let store = HiddenChatsEntry.shared.spaceStore else {
                return
            }
            _ = hidden.deleteSpace(store: store).start()
            self?.leave(context: hidden, animated: true)
        }
        HiddenChatsSettingsHook.isPrivate = { context in
            return HiddenChatsContext.context(for: context.account).visibility |> map { $0.isPrivate } |> distinctUntilChanged
        }
        HiddenChatsSettingsHook.leave = { _ in
            HiddenChatsCoordinator.shared.leaveAll(animated: true)
        }
        HiddenChatsSettingsHook.open = { context in
            context.bindings.rootNavigation().push(HiddenChatsPhraseController(context: context))
        }
        HiddenSpaceAbout.present = { context in
            let configuration = AboutFeatureConfiguration(
                headerSticker: LocalAnimatedSticker.monkey_unsee,
                headerBackgroundColor: .clear,
                title: HiddenSpaceAbout.title,
                description: HiddenSpaceAbout.description,
                features: HiddenSpaceAbout.features.map { AboutFeatureConfiguration.Feature(icon: $0.icon, title: $0.title, description: $0.description) },
                footerText: HiddenSpaceAbout.footer,
                buttonTitle: strings().monetizationIntroUnderstood
            )
            showModal(with: AboutFeatureModalController(context: context, configuration: configuration), for: context.window)
        }
        let workspace = NSWorkspace.shared.notificationCenter
        for name in [NSWorkspace.willSleepNotification, NSWorkspace.screensDidSleepNotification, NSWorkspace.sessionDidResignActiveNotification] {
            let observer = workspace.addObserver(forName: name, object: nil, queue: .main, using: { [weak self] _ in
                self?.leaveAll()
            })
            self.observers.append((workspace, observer))
        }
        let distributed = DistributedNotificationCenter.default()
        let lockObserver = distributed.addObserver(forName: NSNotification.Name("com.apple.screenIsLocked"), object: nil, queue: .main, using: { [weak self] _ in
            self?.leaveAll()
        })
        self.observers.append((distributed, lockObserver))
        self.passcodeDisposable.set((isPasscodeLocked |> deliverOnMainQueue).start(next: { [weak self] locked in
            if locked {
                self?.leaveAll()
            }
        }))
    }

    private func enter(account: Account, slot: HiddenSpaceSlot, origin: NSView) {
        guard let appContext = appDelegate?.currentApplicationContext, appContext.context.account === account, let window = origin.window else {
            return
        }
        let hidden = HiddenChatsContext.context(for: account)
        if hidden.isPrivate {
            if hidden.activeSlotIndex != slot.index {
                for peerId in hidden.current.hiddenPeerIds {
                    appDelegate?.supportAccountContextValue?.close(peerId: peerId, accountId: account.id)
                }
                closeHiddenOverlays(context: appContext.context, peerIds: hidden.current.hiddenPeerIds)
                closeAllModals(window: appContext.context.window)
                hidden.closeMainSessions(at: appContext.context.timestamp)
                hidden.enterPrivate(slot: slot)
                let context = appContext.context
                appContext.updateHiddenChatsMode(true, card: WidgetHiddenSpaceCard(explain: {
                    HiddenSpaceAbout.show(context: context)
                }, hideChats: { [weak self] in
                    self?.pickChatsToHide(context: context)
                }, leave: { [weak self] in
                    self?.leave(context: hidden, animated: true)
                }))
            }
            appContext.context.cancelGlobalSearch.set(true)
            return
        }
        let transition = HiddenSpaceRevealTransition(window: window, origin: origin)
        self.transition = transition
        hidden.closeMainSessions(at: appContext.context.timestamp)
        for peerId in hidden.current.hiddenPeerIds {
            appDelegate?.supportAccountContextValue?.close(peerId: peerId, accountId: account.id)
        }
        self.pauseLogging()
        hidden.enterPrivate(slot: slot)
        let context = appContext.context
        appContext.updateHiddenChatsMode(true, card: WidgetHiddenSpaceCard(explain: {
            HiddenSpaceAbout.show(context: context)
        }, hideChats: { [weak self] in
            self?.pickChatsToHide(context: context)
        }, leave: { [weak self] in
            self?.leave(context: hidden, animated: true)
        }))
        self.startIdleTimer()
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.35, execute: { [weak self] in
            guard let transition = self?.transition else {
                return
            }
            transition.reveal(completion: { [weak self] in
                self?.transition = nil
            })
        })
    }

    private func pickChatsToHide(context: AccountContext) {
        let hidden = HiddenChatsContext.context(for: context.account)
        let excluded = Array(hidden.current.hiddenPeerIds) + [context.peerId]
        let behavior = SelectChatsBehavior(settings: [.contacts, .remote, .groups, .channels, .bots], excludePeerIds: excluded, limit: 100)
        let signal = selectModalPeers(window: context.window, context: context, title: "Hide Chats", limit: 100, behavior: behavior) //TODOLANG
        |> mapToSignal { peerIds -> Signal<Never, NoError> in
            scrubHiddenChatTraces(context: context, peerIds: Set(peerIds))
            return hidden.hide(peerIds) |> then(unpinHiddenChats(context: context, peerIds: Set(peerIds)))
        }
        self.hideDisposable.set(signal.start())
    }

    func reconcilePins(context: AccountContext) {
        let hidden = HiddenChatsContext.context(for: context.account)
        _ = (hidden.currentWhenLoaded |> take(1) |> mapToSignal { visibility -> Signal<Never, NoError> in
            if visibility.isPrivate {
                return .complete()
            }
            UNUserNotifications.current?.clearNotifies(peerIds: visibility.hiddenPeerIds)
            scrubHiddenChatTraces(context: context, peerIds: visibility.hiddenPeerIds)
            return unpinHiddenChats(context: context, peerIds: visibility.hiddenPeerIds)
        }).start()
    }

    private var pausedLogging: (file: Bool, console: Bool)?

    private func pauseLogging() {
        guard self.pausedLogging == nil else {
            return
        }
        self.pausedLogging = (file: Logger.shared.logToFile, console: Logger.shared.logToConsole)
        Logger.shared.logToFile = false
        Logger.shared.logToConsole = false
    }

    private func resumeLogging() {
        guard let paused = self.pausedLogging else {
            return
        }
        self.pausedLogging = nil
        Logger.shared.logToFile = paused.file
        Logger.shared.logToConsole = paused.console
    }

    private func closeHiddenOverlays(context: AccountContext, peerIds: Set<PeerId>) {
        closeInstantView()
        closeGalleryViewer(false)
        closePipVideo()
        if QLPreviewPanel.sharedPreviewPanelExists(), QLPreviewPanel.shared().isVisible {
            QLPreviewPanel.shared().close()
        }
        if let song = context.sharedContext.getAudioPlayer()?.currentSong, case let .song(message) = song.entry, peerIds.contains(message.id.peerId) {
            context.sharedContext.endInlinePlayer(animated: false)
        }
        let navigation = context.bindings.mainViewController.effectiveNavigation
        if let list = navigation.controller as? ChatListController, list.mode.isForumLike {
            navigation.close(animated: false)
        }
    }

    private func leave(context hidden: HiddenChatsContext, animated: Bool = false) {
        guard hidden.isPrivate else {
            return
        }
        self.transition?.cancel()
        self.transition = nil
        var leaveTransition: HiddenSpaceRevealTransition?
        if animated, let appContext = appDelegate?.currentApplicationContext, appContext.context.account.id == hidden.accountId {
            let context = appContext.context
            let searchView = context.bindings.mainViewController.chatList.genericView.searchView
            let origin: NSView = searchView.window === context.window ? searchView : (context.window.contentView ?? searchView)
            leaveTransition = HiddenSpaceRevealTransition(window: context.window, origin: origin)
        }
        let hiddenPeerIds = hidden.current.hiddenPeerIds
        hidden.leavePrivate()
        UNUserNotifications.current?.clearNotifies(peerIds: hiddenPeerIds)
        for peerId in hiddenPeerIds {
            appDelegate?.supportAccountContextValue?.close(peerId: peerId, accountId: hidden.accountId)
        }
        if let appContext = appDelegate?.currentApplicationContext, appContext.context.account.id == hidden.accountId {
            scrubHiddenChatTraces(context: appContext.context, peerIds: hiddenPeerIds)
            closeHiddenOverlays(context: appContext.context, peerIds: hiddenPeerIds)
            closeAllModals(window: appContext.context.window)
            appContext.updateHiddenChatsMode(false, card: nil)
        }
        if let leaveTransition = leaveTransition {
            self.transition = leaveTransition
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.35, execute: { [weak self] in
                guard let transition = self?.transition, transition === leaveTransition else {
                    return
                }
                transition.reveal(completion: { [weak self] in
                    if self?.transition === leaveTransition {
                        self?.transition = nil
                    }
                })
            })
        }
        if !HiddenChatsContext.all().contains(where: { $0.isPrivate }) {
            self.stopIdleTimer()
            self.resumeLogging()
        }
    }

    func leaveAll(animated: Bool = false) {
        for hidden in HiddenChatsContext.all() where hidden.isPrivate {
            self.leave(context: hidden, animated: animated)
        }
    }

    private func startIdleTimer() {
        self.idleTimer?.invalidate()
        let timer = Foundation.Timer(timeInterval: 30, repeats: true, block: { [weak self] _ in
            let idle = HiddenChatsCoordinator.idleEventTypes.map { CGEventSource.secondsSinceLastEventType(.combinedSessionState, eventType: $0) }.min() ?? 0
            if idle >= HiddenChatsCoordinator.idleLimit {
                self?.leaveAll()
            }
        })
        RunLoop.main.add(timer, forMode: .common)
        self.idleTimer = timer
    }

    private func stopIdleTimer() {
        self.idleTimer?.invalidate()
        self.idleTimer = nil
    }
}

private func unpinHiddenChats(context: AccountContext, peerIds: Set<PeerId>) -> Signal<Never, NoError> {
    if peerIds.isEmpty {
        return .complete()
    }
    let engine = context.engine
    let groups = context.account.postbox.transaction { transaction -> [(TogglePeerChatPinnedLocation, PeerId)] in
        var result: [(TogglePeerChatPinnedLocation, PeerId)] = []
        for groupId in [PeerGroupId.root, Namespaces.PeerGroup.archive] {
            for item in transaction.getPinnedItemIds(groupId: groupId) {
                if case let .peer(peerId) = item, peerIds.contains(peerId) {
                    result.append((.group(groupId), peerId))
                }
            }
        }
        return result
    }
    let folders = chatListFilterPreferences(engine: engine) |> take(1) |> map { preferences -> [(TogglePeerChatPinnedLocation, PeerId)] in
        var result: [(TogglePeerChatPinnedLocation, PeerId)] = []
        for filter in preferences.list {
            if case let .filter(id, _, _, data) = filter {
                for peerId in data.includePeers.pinnedPeers where peerIds.contains(peerId) {
                    result.append((.filter(id), peerId))
                }
            }
        }
        return result
    }
    return combineLatest(groups, folders) |> mapToSignal { groups, folders -> Signal<Never, NoError> in
        var signal: Signal<Never, NoError> = .complete()
        for (location, peerId) in groups + folders {
            signal = signal |> then(engine.peers.toggleItemPinned(location: location, itemId: .peer(peerId)) |> ignoreValues)
        }
        return signal
    }
}

private func scrubHiddenChatTraces(context: AccountContext, peerIds: Set<PeerId>) {
    if peerIds.isEmpty {
        return
    }
    for peerId in peerIds {
        HTMLWidgetStorage.shared.removeAll(basePath: context.account.basePath, peerId: peerId)
    }
    let defaults = UserDefaults.standard
    var exact: Set<String> = []
    var prefixes: [String] = []
    var suffixed: [(prefix: String, suffix: String)] = []
    for peerId in peerIds {
        let described = "\(peerId)"
        let numeric = String(peerId.toInt64())
        exact.insert("\(described)_m_muted")
        exact.insert("\(described)_monoforum_state")
        exact.insert("\(described)_kConfirmWebApp")
        exact.insert("promo_\(described)_1")
        exact.insert("pendingRequests2_\(described)")
        exact.insert("qrStudioLook_\(numeric)")
        prefixes.append("\(described)_confirm_paid_")
        prefixes.append("_biometric_bot_\(numeric)_")
        suffixed.append((prefix: "wk2_bot_access_", suffix: "_\(numeric)"))
        suffixed.append((prefix: "qrStudioLook_", suffix: "_\(numeric)"))
    }
    for key in defaults.dictionaryRepresentation().keys {
        if exact.contains(key) || prefixes.contains(where: { key.hasPrefix($0) }) || suffixed.contains(where: { key.hasPrefix($0.prefix) && key.hasSuffix($0.suffix) }) {
            defaults.removeObject(forKey: key)
        }
    }
}
