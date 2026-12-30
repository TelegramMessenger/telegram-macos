import FeatureScreensUI
import Foundation
import PlatformServices
import HTMLBubbles
import GalleryUI
import TelegramMedia
import SwiftSignalKit
import TelegramCore
import HiddenChats
import LoomUI
import TelegramScreenBackend
import InAppSettings
import InputDataUI

public final class HiddenChatsCoordinator {
    public static let shared = HiddenChatsCoordinator()

    private static let idleLimit: CFTimeInterval = 5 * 60

    private var transition: HiddenSpaceRevealTransition?
    private var workspaceObservations: [PlatformObservation] = []
    private let passcodeDisposable = MetaDisposable()
    private let hideDisposable = MetaDisposable()
    private var idleTimer: Foundation.Timer?
    private var installed = false
    private var currentContext: () -> (any AppAccountContext)? = { nil }
    private var showEmptyPage: (Bool) -> Void = { _ in }
    private var closeWindows: (Set<EnginePeer.Id>, AccountRecordId) -> Void = { _, _ in }

    private init() {}

    private static let emptyId = "widget.emptychat"
    public static func isEmptyPage(_ controller: LoomScreenHost) -> Bool { (controller as? LoomScreenController)?.screenId == emptyId }

    public static func emptyPage(_ context: any AppAccountContext, isPrivate: Bool) -> LoomScreenHost {
        return LoomScreens.controller(emptyId, context: context, state: ["hiddenSpace": .bool(isPrivate)]) as? LoomScreenHost ?? LoomScreenHost()
    }

    public static func replaceEmptyPage(_ previous: LoomScreenHost, with next: LoomScreenHost, in pages: LoomNavigationHost, context: any AppAccountContext) {
        context.cancelGlobalSearch.set(true)
        if pages.defaultEmpty === previous { pages.defaultEmpty = next }
        if pages.empty === previous { pages.empty = next }
        pages.gotoEmpty(false)
    }

    private func context(of account: AccountRecordId) -> (any AppAccountContext)? {
        return self.currentContext().flatMap { $0.account.id == account ? $0 : nil }
    }

    public func install(rootPath: String, accountManager: AccountManager<TelegramAccountManagerTypes>, isPasscodeLocked: Signal<Bool, NoError>, context: @escaping () -> (any AppAccountContext)?,
                        showEmptyPage: @escaping (Bool) -> Void, closeWindows: @escaping (Set<EnginePeer.Id>, AccountRecordId) -> Void = { _, _ in }) {
        guard !self.installed else { return }
        self.installed = true
        self.currentContext = context
        self.showEmptyPage = showEmptyPage
        self.closeWindows = closeWindows
        HiddenChatsStorage.accountManager = accountManager
        HiddenChatsEntry.shared.configure(directory: URL(fileURLWithPath: rootPath).appendingPathComponent("hidden-space", isDirectory: true))
        HiddenChatsEntry.shared.enter = { [weak self] account, slot, origin in
            self?.enter(account: account, slot: slot, origin: origin)
        }
        ExcludedPeersHooks.excludedPeerIds = { account in
            return HiddenChatsContext.context(for: account).visibility |> map { $0.hiddenPeerIds } |> distinctUntilChanged
        }
        HiddenChatsEntry.shared.addChats = { [weak self] account in
            self?.context(of: account.id).map { self?.pickChatsToHide(context: $0) }
        }
        HiddenChatsEntry.shared.leave = { [weak self] account in
            self?.leave(context: HiddenChatsContext.context(for: account), animated: true)
        }
        HiddenChatsEntry.shared.deleteCurrentSpace = { [weak self] account in
            let hidden = HiddenChatsContext.context(for: account)
            guard hidden.isPrivate, let store = HiddenChatsEntry.shared.spaceStore else {
                return
            }
            _ = hidden.deleteSpace(store: store).start()
            self?.leave(context: hidden, animated: true)
        }
        let events: [PlatformWorkspaceEvent] = [.willSleep, .screensDidSleep, .sessionDidResignActive, .screenDidLock]
        self.workspaceObservations = events.map { Platform.current.workspace.observe($0) { [weak self] in self?.leaveAll() } }
        self.passcodeDisposable.set((isPasscodeLocked |> deliverOnMainQueue).start(next: { [weak self] locked in
            if locked { self?.leaveAll() }
        }))
    }

    private func enter(account: Account, slot: any HiddenChatsSpaceSlot, origin: PlatformHost) {
        guard let context = self.context(of: account.id), let window = origin.hostWindow else { return }
        let hidden = HiddenChatsContext.context(for: account)
        if hidden.isPrivate {
            if hidden.activeSlotIndex != slot.index {
                LoomToast.discardWaiting(in: hidden)
                self.closeWindows(hidden.current.hiddenPeerIds, account.id)
                closeHiddenOverlays(context: context, peerIds: hidden.current.hiddenPeerIds)
                LoomModals.closeAll(in: context.window)
                hidden.closeMainSessions(at: context.timestamp)
                hidden.enterPrivate(slot: slot)
                self.showEmptyPage(true)
            }
            context.cancelGlobalSearch.set(true)
            return
        }
        let transition = HiddenSpaceRevealTransition(context: context, window: window, origin: origin)
        hidden.closeMainSessions(at: context.timestamp)
        self.closeWindows(hidden.current.hiddenPeerIds, account.id)
        self.pauseLogging()
        hidden.enterPrivate(slot: slot)
        self.showEmptyPage(true)
        self.startIdleTimer()
        self.reveal(transition)
    }

    private func reveal(_ transition: HiddenSpaceRevealTransition?) {
        self.transition = transition
        DispatchQueue.main.async(execute: { [weak self] in
            guard let transition, self?.transition === transition else {
                return
            }
            transition.reveal(completion: { [weak self] in
                if self?.transition === transition { self?.transition = nil }
            })
        })
    }

    private func pickChatsToHide(context: any AppAccountContext) {
        let hidden = HiddenChatsContext.context(for: context.account)
        let excluded = Array(hidden.current.hiddenPeerIds) + [context.peerId]
        let signal = LoomPeerPicker.present(window: context.window, context: context, title: L.hiddenChats.hideChats, source: .chats(settings: [.contacts, .remote, .groups, .channels, .bots], excludePeerIds: excluded), limit: 100)
        |> castError(HiddenChatsError.self)
        |> mapToSignal { peerIds -> Signal<Never, HiddenChatsError> in
            return peerIds.isEmpty || !hidden.isPrivate ? .complete() : hidden.hide(peerIds) |> deliverOnMainQueue |> then(deferred { () -> Signal<Never, HiddenChatsError> in
                scrubHiddenChatTraces(context: context, peerIds: Set(peerIds))
                return unpinHiddenChats(context: context, peerIds: Set(peerIds)) |> castError(HiddenChatsError.self)
            })
        }
        self.hideDisposable.set(context.sayIfRefused(signal))
    }

    public func reconcilePins(context: any AppAccountContext) {
        let hidden = HiddenChatsContext.context(for: context.account)
        _ = (hidden.currentWhenLoaded |> take(1) |> mapToSignal { visibility -> Signal<Never, NoError> in
            if visibility.isPrivate { return .complete() }
            DeliveredNotifications.clear(peerIds: visibility.hiddenPeerIds, accountId: hidden.accountId)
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

    private func closeHiddenOverlays(context: any AppAccountContext, peerIds: Set<EnginePeer.Id>) {
        closeGalleryViewer(false)
        closePipVideo()
        Platform.current.filePreviews?.hide()
        if let player = APController.shared(context), let song = player.getAudioPlayer()?.currentSong, case let .song(message) = song.entry, peerIds.contains(message.id.peerId) {
            player.endInlinePlayer(animated: false)
        }
        context.mainShell?.closeForum()
    }

    private func leave(context hidden: HiddenChatsContext, animated: Bool = false) {
        guard hidden.isPrivate else { return }
        self.transition?.cancel()
        var leaveTransition: HiddenSpaceRevealTransition?
        if animated, let context = self.context(of: hidden.accountId) {
            let searchView = context.mainShell?.searchField
            let origin: PlatformHost? = searchView?.hostWindow === context.window ? searchView : (context.hostWindow.contentHost ?? searchView)
            leaveTransition = origin.flatMap { HiddenSpaceRevealTransition(context: context, window: context.window, origin: $0) }
        }
        let hiddenPeerIds = hidden.current.hiddenPeerIds
        hidden.leavePrivate()
        LoomToast.discardWaiting(in: hidden)
        DeliveredNotifications.clear(peerIds: hiddenPeerIds, accountId: hidden.accountId)
        self.closeWindows(hiddenPeerIds, hidden.accountId)
        if let context = self.context(of: hidden.accountId) {
            scrubHiddenChatTraces(context: context, peerIds: hiddenPeerIds)
            closeHiddenOverlays(context: context, peerIds: hiddenPeerIds)
            LoomModals.closeAll(in: context.window)
            self.showEmptyPage(false)
        }
        self.reveal(leaveTransition)
        if !HiddenChatsContext.all().contains(where: { $0.isPrivate }) {
            self.stopIdleTimer()
            self.resumeLogging()
        }
    }

    public func leaveAll(animated: Bool = false) {
        for hidden in HiddenChatsContext.all() where hidden.isPrivate {
            self.leave(context: hidden, animated: animated)
        }
    }

    private func startIdleTimer() {
        self.idleTimer?.invalidate()
        let timer = PlatformTimer.runLoop(after: 30, repeats: true, block: { [weak self] _ in
            let input = Platform.current.input
            if min(input.idleTime, input.interactionIdleTime) >= HiddenChatsCoordinator.idleLimit {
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

private func unpinHiddenChats(context: any AppAccountContext, peerIds: Set<EnginePeer.Id>) -> Signal<Never, NoError> {
    if peerIds.isEmpty {
        return .complete()
    }
    let engine = context.engine
    let groups = combineLatest(
        engine.peers.getPinnedItemIds(location: .group(.root)),
        engine.peers.getPinnedItemIds(location: .group(Namespaces.PeerGroup.archive))
    ) |> map { rootItems, archiveItems -> [(TogglePeerChatPinnedLocation, EnginePeer.Id)] in
        [(EnginePeerGroupId.root, rootItems), (Namespaces.PeerGroup.archive, archiveItems)].flatMap { groupId, items in
            items.compactMap { item -> (TogglePeerChatPinnedLocation, EnginePeer.Id)? in
                guard case let .peer(peerId) = item, peerIds.contains(peerId) else { return nil }
                return (.group(groupId), peerId)
            }
        }
    }
    let folders = chatListFilterPreferences(engine: engine) |> take(1) |> map { preferences -> [(TogglePeerChatPinnedLocation, EnginePeer.Id)] in
        var result: [(TogglePeerChatPinnedLocation, EnginePeer.Id)] = []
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

private func scrubHiddenChatTraces(context: any AppAccountContext, peerIds: Set<EnginePeer.Id>) {
    if peerIds.isEmpty {
        return
    }
    for peerId in peerIds {
        HTMLWidgetStorage.shared.removeAll(basePath: context.account.basePath, peerId: peerId)
    }
    let defaults = UserDefaults.settings
    var exact: Set<String> = []
    var prefixes: [String] = []
    var suffixed: [(prefix: String, suffix: String)] = []
    for peerId in peerIds {
        let described = "\(peerId)"
        let numeric = String(peerId.toInt64())
        exact.insert("\(described)_m_muted")
        exact.insert("\(described)_monoforum_state")
        exact.insert("promo_\(described)_1")
        exact.insert("pendingRequests2_\(described)")
        exact.insert("qrStudioLook_\(numeric)")
        prefixes.append("\(described)_confirm_paid_")
        prefixes.append("\(described)_m_muted_")
        prefixes.append("\(described)_monoforum_state_")
        prefixes.append("pendingRequests2_\(described)_")
        prefixes.append("\(described)_kConfirmWebApp")
        prefixes.append("_biometric_bot_\(numeric)_")
        suffixed.append((prefix: "wk2_bot_access_", suffix: "_\(numeric)"))
        suffixed.append((prefix: "qrStudioLook_", suffix: "_\(numeric)"))
    }
    func matches(_ key: String) -> Bool {
        exact.contains(key) || prefixes.contains(where: { key.hasPrefix($0) }) || suffixed.contains(where: { key.hasPrefix($0.prefix) && key.hasSuffix($0.suffix) })
    }
    DesktopSettingsBackend.account(context.account.id.int64).removeKeys(where: matches)
    defaults.dictionaryRepresentation().keys.filter(matches).forEach(defaults.removeObject)
}
