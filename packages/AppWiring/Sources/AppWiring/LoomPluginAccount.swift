import ChatModeTypes
import Foundation
import HiddenChats
import ImageDecodeXPC
import InputDataUI
import Localization
import LockdownMode
import LoomCore
import LoomPlugins
import LoomTelegramAPI
import LoomUI
import PlatformServices
import SwiftSignalKit
import TelegramCore
import TelegramEngineBackend
import TelegramMediaImages
import TelegramTheme
import TelegramUtils

public final class TelegramLoomPluginAccount: LoomPluginHostImageProvider {
    public private(set) weak var context: (any AppAccountContext)?
    public let runtime: LoomPluginRuntime
    public let interface: LoomPluginInterface
    public let themeProvider: () -> LoomTheme
    public var companion: AnyObject?
    private let host: TelegramLoomPluginHost
    private let visibility: HiddenChatsContext
    private let privacyDisposable = MetaDisposable()
    private let passcodeDisposable = MetaDisposable()
    private let themeDisposable = MetaDisposable()
    private let languageDisposable = MetaDisposable()
    private let messagesDisposable = MetaDisposable()
    private let callsDisposable = MetaDisposable()
    private var observingMessages = false
    private var observingCalls = false
    private var passcodeLocked: Bool?
    private weak var settingsScreen: LoomScreenController?
    private var settingsRequested = false
    private var observers: [NSObjectProtocol] = []
    private var recentMessages: [EngineMessage.Id] = []

    init(context: any AppAccountContext, root: URL, passcode: Signal<Bool, NoError>, host: TelegramLoomPluginHost,
         preparedRegistry: LoomPluginRegistry.Prepared, placements: [String: LoomPluginPanelPlacement], connect: (TelegramLoomPluginAccount) -> Void) throws {
        self.context = context
        self.host = host
        let visibility = HiddenChatsContext.context(for: context.account)
        self.visibility = visibility
        let itemCache = context.engine.itemCache
        let trust = LoomPluginInstallTrust(publisherKey: host.publisherKey.flatMap { Data(base64Encoded: $0) })
        let repository = host.repositoryURL
            .flatMap { URL(string: $0) }
            .flatMap { LoomPluginRepository(baseURL: $0, trust: trust) }
        let registry = try LoomPluginRegistry(root: root, store: { [weak context] in
            context?.loomStore ?? LoomStorePostbox.makeStore(itemCache: itemCache)
        }, verifier: trust.verifier, requireTrustedInstall: true, prepared: preparedRegistry,
           previousRunCrashed: host.previousRunCrashed)
        let themeProvider = { [weak context] in context?.loomUI.refreshTheme().theme ?? .light }
        self.themeProvider = themeProvider
        runtime = LoomPluginRuntime(registry: registry, backend: context.loomTelegramReads(visibility), writeBackend: { [weak context] in
            context.map { LoomTelegramEngineWriteBackend(engine: $0.engine) }
        }, isPeerVisible: { peer in
            TelegramReadPeerID(peer.id).map { TelegramLoomApps.isVisible($0, visibility) } == true
        })
        interface = LoomPluginInterface(runtime: runtime, parent: context.window, placementFile: root.appendingPathComponent("panels.json"),
                                        theme: themeProvider, trust: trust, repository: repository, localize: _NSLocalizedString,
                                        locale: { Locale(identifier: appCurrentLanguage.primaryLanguage.languageCode) }, placements: placements, dock: host.dock)
        interface.settingsMedia = context.loomMedia
        let pluginInterface = interface
        runtime.hostImageProvider = self
        interface.showDetails = { [weak self] id in
            self?.showPluginDetailsModal(id, source: nil)
        }
        interface.presentModal = { [weak context, weak pluginInterface] request, event, closed in
            guard let context, let pluginInterface, let modal = LoomScreens.modal(request.id, context: context, state: request.state,
                native: ["media": request.media as Any, "images": pluginInterface.settingsImages], onClose: closed) else { return nil }
            modal.screen.onEvent = event
            _ = LoomModalMorphContext.withSource(request.source ?? LoomModalMorphContext.current) {
                LoomScreens.present(modal, for: context.window)
            }
            guard let view = modal.screen.loomView else {
                modal.close()
                return nil
            }
            return LoomPluginModalPresentation(view: view, close: { [weak modal] in modal?.close() })
        }
        interface.showToast = { [weak context] text in
            guard let context else { return }
            LoomAppUI.toast(text, for: context.window)
        }
        interface.didChange = { [weak self] in
            guard let self else { return }
            TelegramLoomPlugins.refreshHooks()
            self.refreshMessages()
            self.host.refreshSurfaces()
        }
        connect(self)
        runtime.setAvailable(false)
        privacyDisposable.set((visibility.visibility |> deliverOnMainQueue).start(next: { [weak self] current in
            self?.updateAvailability()
            self?.runtime.privacyDidChange(visibility: TelegramReadVisibility(
                hiddenPeerIds: Set(current.hiddenPeerIds.map(telegramReadPeerKey)), isPrivate: current.isPrivate
            ))
            self?.host.refreshSurfaces()
        }))
        passcodeDisposable.set((passcode |> deliverOnMainQueue).start(next: { [weak self] locked in
            self?.passcodeLocked = locked
            self?.updateAvailability()
        }))
        themeDisposable.set(themeSignal.start(next: { [weak self] _ in
            self?.interface.updateTheme()
            self?.host.refreshSurfaces()
        }))
        languageDisposable.set(languageSignal.start(next: { [weak self] _ in
            self?.host.refreshSurfaces()
        }))
        let notifications = NotificationCenter.default
        observers = [LockdownMode.changed, Platform.current.application.notification(.didHide), Platform.current.application.notification(.didUnhide)].map { name in
            notifications.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in self?.updateAvailability() }
        }
        updateAvailability()
        interface.startUpdates()
    }

    deinit {
        for observer in observers { NotificationCenter.default.removeObserver(observer) }
        privacyDisposable.dispose()
        passcodeDisposable.dispose()
        themeDisposable.dispose()
        languageDisposable.dispose()
        messagesDisposable.dispose()
        callsDisposable.dispose()
    }

    public func loadHostImage(_ handle: LoomPluginImageHandle, maxPixelSize: Int,
                       update: @escaping (LoomPixelImage?) -> Void, completion: @escaping () -> Void) -> LoomImageRequest? {
        guard let context else { update(nil); return nil }
        let account = context.account
        let signal: Signal<LoomPixelImage?, NoError>
        switch handle {
        case let .avatar(peer):
            guard let pluginPeer = LoomPluginPeer(peer.string), runtime.isPeerVisible(pluginPeer) else {
                update(nil)
                return nil
            }
            let peerId = EnginePeer.Id(namespace: ._internalFromInt32Value(peer.namespace), id: ._internalFromInt64Value(peer.id))
            signal = context.engine.data.get(TelegramEngine.EngineData.Item.Peer.Peer(id: peerId))
                |> mapToSignal { peer -> Signal<LoomPixelImage?, NoError> in
                    guard let peer else { return .single(nil) }
                    let raw = peer._asPeer(), size = CGSize(width: maxPixelSize, height: maxPixelSize)
                    return peerAvatarImage(account: account,
                                           photo: .peer(raw, raw.smallProfileImage, peer.namePeerColor, peerDisplayLetters(raw), nil, nil),
                                           displayDimensions: size, scale: 1, font: .systemFont(ofSize: size.height / 3), genCap: false)
                        |> map { $0.0 }
                }
        case let .photo(message):
            guard let pluginPeer = LoomPluginPeer(message.peer.string), runtime.isPeerVisible(pluginPeer) else {
                update(nil)
                return nil
            }
            let peerId = EnginePeer.Id(namespace: ._internalFromInt32Value(message.peer.namespace), id: ._internalFromInt64Value(message.peer.id))
            let messageId = EngineMessage.Id(peerId: peerId, namespace: message.namespace, id: message.id)
            signal = context.engine.data.get(TelegramEngine.EngineData.Item.Messages.Message(id: messageId)) |> map { $0.map { [$0._asMessage()] } ?? [] }
                |> mapToSignal(context.engine.markingCopyProtected)
                |> mapToSignal { messages -> Signal<LoomPixelImage?, NoError> in
                    guard let message = messages.first, !message.containsSecretMedia, !message.isCopyProtected(),
                          let photo = message.media.first(where: { $0 is TelegramMediaImage }) as? TelegramMediaImage else { return .single(nil) }
                    return Self.cachedThumbnail(context.engine, representations: photo.representations, inline: photo.immediateThumbnailData, maxPixelSize: maxPixelSize)
                }
        case let .giftSticker(id):
            signal = context.engine.payments.cachedStarGifts()
                |> take(1)
                |> mapToSignal { gifts -> Signal<LoomPixelImage?, NoError> in
                    let representation = gifts?.lazy.compactMap { gift -> TelegramMediaImageRepresentation? in
                        guard case let .generic(gift) = gift, gift.id == id else { return nil }
                        return gift.file.previewRepresentations.first
                    }.first
                    guard let representation else { return .single(nil) }
                    return Self.cachedThumbnail(context.engine, representations: [representation], maxPixelSize: maxPixelSize)
                }
        }
        let disposable = (signal |> deliverOnMainQueue).start(next: update, completed: completion)
        return LoomImageRequest { disposable.dispose() }
    }

    private static func cachedThumbnail(_ engine: TelegramEngine, representations: [TelegramMediaImageRepresentation], inline: Data? = nil, maxPixelSize: Int) -> Signal<LoomPixelImage?, NoError> {
        cachedImageBytes(representations, inlineThumbnail: inline) { engine.resources.data(resource: EngineMediaResource($0)) |> map(\.mediaResourceData) }
            |> mapToSignal { bytes -> Signal<LoomPixelImage?, NoError> in
                guard let bytes else { return .single(nil) }
                return Signal { subscriber in
                    let options = ImageDecodeOptions(maxPixelSize: min(LoomPluginLimits.hostImagePixelDimension, maxPixelSize))
                    let task = ImageDecodeClient.shared.decodeWithRetry(bytes, options: options) { result in
                        subscriber.putNext(result?.image)
                        subscriber.putCompletion()
                    }
                    return ActionDisposable { task.cancel() }
                }
            }
    }

    public func showSettings() {
        if runtime.available, let context {
            let navigation = context.bindings.rootNavigation()
            if let settingsScreen, let index = navigation.stack.firstIndex(of: settingsScreen) {
                if navigation.controller !== settingsScreen { navigation.to(index: index) }
                return
            }
            guard let screen = LoomScreens.controller("plugin.settings", context: context, state: interface.settingsState(), native: ["images": interface.settingsImages],
                onClose: { [weak interface] in interface?.closeSettings() }) as? LoomScreenController else { return }
            screen.onEvent = { [weak self, weak interface, weak screen] action, args in
                let source = LoomPluginInterface.morphSource(of: screen?.loomView)
                    ?? (action == "add" ? { [weak screen] in screen?.navigationBarSurface?.interactionView(id: "navigation.action.0") ?? screen?.navigationBarSurface } : nil)
                if action == "details", let id = args.first?.asString, !id.isEmpty {
                    self?.showPluginDetailsModal(id, source: source)
                } else {
                    interface?.handleSettingsAction(action, args: args, source: source)
                }
            }
            interface.settingsChanged = { [weak self, weak screen] state in
                for (name, value) in state { screen?.set(name, value) }
                screen?.handle("sync")
                self?.updateDetails(state)
            }
            settingsScreen = screen
            navigation.push(screen)
        } else if passcodeLocked != true, !LockdownMode.isEnabled, !visibility.current.isPrivate {
            settingsRequested = true
        }
    }

    private weak var detailsScreen: LoomScreenController?
    private var detailsID: String?

    private func updateDetails(_ state: [String: Value]) {
        guard let details = detailsScreen else { return }
        for (name, value) in state { details.set(name, value) }
        guard let id = detailsID, runtime.registry.record(id) == nil else { return }
        detailsID = nil
        details.hostModal?.close()
    }

    private func showPluginDetailsModal(_ id: String, source: (() -> AnyObject?)?) {
        guard runtime.available, let context else { return }
        if let detailsScreen, detailsScreen.hostModal != nil { return }
        interface.handleSettingsAction("details", args: [.string(id)])
        guard let modal = LoomScreens.modal("plugin.details", context: context, state: interface.settingsState().merging(["selectedID": .string(id)]) { $1 }, native: ["images": interface.settingsImages],
            onClose: { [weak self] in
                guard let self else { return }
                self.detailsID = nil
                self.interface.handleSettingsAction("details", args: [.string("")])
                if self.settingsScreen == nil { self.interface.settingsChanged = nil }
            }
        ) else { return }
        modal.screen.onEvent = { [weak interface, weak modal] action, args in
            interface?.handleSettingsAction(action, args: args, source: LoomPluginInterface.morphSource(of: modal?.screen.loomView))
        }
        if interface.settingsChanged == nil {
            interface.settingsChanged = { [weak self] state in self?.updateDetails(state) }
        }
        detailsScreen = modal.screen
        detailsID = id
        _ = LoomModalMorphContext.withSource(source ?? LoomModalMorphContext.current) {
            LoomScreens.present(modal, for: context.window)
        }
    }

    func shutdown() {
        runtime.setAvailable(false)
        interface.dismiss()
        companion = nil
    }

    private func updateAvailability() {
        let blocked = passcodeLocked == true || LockdownMode.isEnabled || visibility.current.isPrivate
        let available = !blocked && passcodeLocked == false && visibility.isLoaded
        runtime.setAvailable(available)
        if available { TelegramLoomPlugins.serviceAvailable() }
        runtime.setBackgroundSuspended(!available || Platform.current.application.isHidden)
        if !available { interface.dismiss() }
        if blocked { settingsRequested = false }
        if available, settingsRequested {
            settingsRequested = false
            showSettings()
        }
        refreshMessages()
    }

    private func refreshMessages() {
        refreshCalls()
        let observing = runtime.available && !Platform.current.application.isHidden &&
            runtime.registry.records.contains { $0.enabled && $0.grants.contains("messages.read") }
        guard observing != observingMessages else { return }
        observingMessages = observing
        guard observing, let context else { messagesDisposable.set(nil); return }
        let subscriptions = DisposableSet(), engine = context.engine
        subscriptions.add((Self.incomingMessages(engine) |> deliverOnMainQueue).start(next: { [weak self] messages in
            guard let self else { return }
            for message in messages where self.canDispatch(message) {
                guard !self.recentMessages.contains(message.id) else { continue }
                self.recentMessages.append(message.id)
                if self.recentMessages.count > 128 { self.recentMessages.removeFirst() }
                let peer = TelegramLoomPlugins.pluginPeer(message.id.peerId)
                let id = TelegramLoomPlugins.pluginMessage(message.id).id
                let mention = message.attributes.contains { $0 is ConsumablePersonalMentionMessageAttribute }
                let reply = message.attributes.contains { $0 is ReplyMessageAttribute }
                let hasMedia = !message.media.isEmpty
                let timestamp = Int(message.timestamp)
                let chatKind: String?
                if let user = message.peers[message.id.peerId] as? TelegramUser {
                    chatKind = user.botInfo == nil ? "user" : "bot"
                } else if let channel = message.peers[message.id.peerId] as? TelegramChannel {
                    if case .broadcast = channel.info { chatKind = "channel" } else { chatKind = "group" }
                } else {
                    chatKind = message.peers[message.id.peerId] is TelegramGroup ? "group" : nil
                }
                let payload = TelegramEventRecords.newMessage(
                    timestamp: timestamp, peerId: peer.id, messageId: id, message: project(message),
                    threadId: message.threadId.map { .string(String($0)) } ?? .null,
                    isMention: mention, isReply: reply, hasMedia: hasMedia
                )
                self.runtime.dispatchEvent(TelegramEvent(
                    kind: .newMessage, timestamp: timestamp, peerId: TelegramReadPeerID(peer.id),
                    messageId: TelegramReadMessageID(id), payload: payload,
                    metadata: TelegramEventMetadata(isMention: mention, isReply: reply, hasMedia: hasMedia,
                                                    chatKind: chatKind, text: message.text)
                ))
            }
        }))
        subscriptions.add((context.account.stateManager.reactionNotifications |> mapToQueue { events in
            engine.markingCopyProtected(events.prefix(64).map(\.2)) |> map { Array(zip(events, $0)) }
        } |> deliverOnMainQueue).start(next: { [weak self] events in
            guard let self else { return }
            for ((actor, reaction, _, time), message) in events where self.canDispatch(message) {
                let peer = telegramReadPeerKey(message.id.peerId)
                let id = TelegramLoomPlugins.pluginMessage(message.id).id
                let timestamp = Int(time)
                guard self.runtime.isPeerVisible(TelegramLoomPlugins.pluginPeer(actor.id)) else { continue }
                let projected = project(message)
                let reactions: LoomCore.Value
                if case let .record(fields) = projected { reactions = fields["reactions"] ?? .list([]) }
                else { reactions = .list([]) }
                self.runtime.dispatchEvent(TelegramEvent(
                    kind: .reaction, timestamp: timestamp, peerId: TelegramReadPeerID(peer), messageId: TelegramReadMessageID(id),
                    payload: TelegramEventRecords.reaction(timestamp: timestamp, peerId: peer, messageId: id,
                        reactions: reactions, added: .list([project(reaction)]), actorPeerId: telegramReadPeerKey(actor.id))
                ))
            }
        }))
        subscriptions.add((context.account.stateManager.deletedMessages |> deliverOnMainQueue).start(next: { [weak self] events in
            guard let self else { return }
            let messages = events.prefix(200).compactMap { event -> EngineMessage.Id? in
                guard case let .messageId(id) = event, id.namespace == Namespaces.Message.Cloud else { return nil }
                return id
            }
            let timestamp = Int(Date().timeIntervalSince1970)
            for (peerId, ids) in Dictionary(grouping: messages, by: \.peerId) {
                let peer = telegramReadPeerKey(peerId)
                self.runtime.dispatchEvent(TelegramEvent(
                    kind: .delete, timestamp: timestamp, peerId: TelegramReadPeerID(peer),
                    payload: TelegramEventRecords.delete(timestamp: timestamp, peerId: peer,
                        messageIds: ids.map { TelegramLoomPlugins.pluginMessage($0).id })
                ))
            }
        }))
        messagesDisposable.set(subscriptions)
    }

    private func refreshCalls() {
        let observing = runtime.available && !Platform.current.application.isHidden &&
            runtime.registry.records.contains { $0.enabled && $0.grants.contains("calls.read") }
        guard observing != observingCalls else { return }
        observingCalls = observing
        guard observing, let context else { callsDisposable.set(nil); return }
        var ringing = Set<UUID>()
        var missed = Set<Int64>()
        let subscriptions = DisposableSet()
        subscriptions.add((context.account.callSessionManager.ringingStates() |> deliverOnMainQueue).start(next: { [weak self] states in
            guard let self else { return }
            let current = Set(states.map(\.id))
            let timestamp = Int(Date().timeIntervalSince1970)
            for call in states.prefix(16) where !ringing.contains(call.id) {
                self.runtime.dispatchEvent(.incomingCall(timestamp: timestamp, peerId: telegramReadPeerKey(call.peerId),
                    callId: call.id.uuidString, state: "ringing", isVideo: call.isVideo, isGroup: call.conferenceSource != nil))
            }
            ringing = current
        }))
        subscriptions.add((Self.incomingMessages(context.engine) |> deliverOnMainQueue).start(next: { [weak self] messages in
            guard let self else { return }
            for message in messages where self.canDispatch(message) {
                guard let action = message.media.first as? TelegramMediaAction,
                      case let .phoneCall(callId, .missed?, _, isVideo) = action.action,
                      missed.insert(callId).inserted else { continue }
                self.runtime.dispatchEvent(.incomingCall(timestamp: Int(message.timestamp),
                    peerId: telegramReadPeerKey(message.id.peerId), callId: String(callId), state: "missed", isVideo: isVideo))
            }
        }))
        callsDisposable.set(subscriptions)
    }

    private static func incomingMessages(_ engine: TelegramEngine) -> Signal<[EngineRawMessage], NoError> {
        engine.account.stateManager.notificationMessages |> mapToQueue { batches in
            engine.markingCopyProtected(batches.prefix(16).flatMap { $0.0.prefix(32).filter { $0.flags.contains(.Incoming) } })
        }
    }

    func canDispatch(_ message: EngineRawMessage) -> Bool {
        message.id.namespace == Namespaces.Message.Cloud &&
            runtime.isPeerVisible(TelegramLoomPlugins.pluginPeer(message.id.peerId)) &&
            !message.containsSecretMedia && !message.isCopyProtected()
    }
}

private extension LoomPluginPeer {
    var composerPeerId: EnginePeer.Id? {
        guard let id = TelegramReadPeerID(self.id), id.namespace != Namespaces.Peer.SecretChat._internalGetInt32Value() else { return nil }
        return peerID(id)
    }
}

extension TelegramEngine: @retroactive LoomPluginComposerBackend {
    public func observeComposerPeer(_ peer: LoomPluginPeer, _ update: @escaping (LoomPluginComposerPeer?) -> Void) -> () -> Void {
        guard let id = peer.composerPeerId else { update(nil); return {} }
        let changes = data.subscribe(EngineItem.Peer.Peer(id: id), EngineItem.Messages.PeerUnreadCount(id: id),
                                     EngineItem.Peer.CachedData(id: id), EngineItem.Peer.IsPremiumRequiredForMessaging(id: id))
        let observation = (changes |> deliverOnMainQueue).startStandalone(next: { peer, unread, cachedData, requiresPremium in
            update(peer.map {
                let peer = $0._asPeer()
                let rights = peer.textSendingRights(cachedData: cachedData, isPremiumRequired: requiresPremium)
                return LoomPluginComposerPeer(title: peer.displayTitle, canSend: rights.canSend, unreadCount: unread, restriction: rights.reason)
            })
        })
        return observation.dispose
    }

    public func sendComposedText(_ text: String, to peer: LoomPluginPeer, completion: @escaping (Bool) -> Void) {
        guard let id = peer.composerPeerId else { completion(false); return }
        let sent = messages.enqueueOutgoingMessage(to: id, replyTo: nil, threadId: nil, storyId: nil,
                                                   content: .text(text, []), silentPosting: false, scheduleTime: nil)
        _ = (sent |> deliverOnMainQueue).startStandalone(next: { completion($0.contains { $0 != nil }) })
    }

    public func markComposerPeerRead(_ peer: LoomPluginPeer) {
        guard let id = TelegramReadPeerID(peer.id) else { return }
        _ = messages.togglePeersUnreadMarkInteractively(peerIds: [peerID(id)], setToValue: false).startStandalone()
    }
}
