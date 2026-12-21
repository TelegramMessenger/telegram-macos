import AppAnalytics
import ChatListUI
import ChatModeTypes
import FeatureScreensUI
import InputDataUI
import LockdownDialogs
import Postbox
import TelegramCoreBackend
import SwiftSignalKit
import LoomAppKit
import TelegramContext
import TelegramCore
import TelegramTheme
import TelegramUtils
import WebAppUI

extension LinkResolver {
    func botInvite(username: String, isExternal: Bool, callback: @escaping LinkPeerCallback, afterComplete: @escaping (Bool) -> Void) {
        let resolved: Signal<ResolvePeerResult, NoError> = context.engine.peers.resolvePeerByName(name: username, referrer: nil, ageLimit: 0)
        let signal: Signal<Peer?, NoError> = ((resolved |> filter { $0 != .progress }) |> map { $0.result?._asPeer() }) |> take(1)
        _ = pending(signal).start(next: { peer in
            guard let bot = peer as? TelegramUser, bot.botInfo != nil, !bot.isDeleted else {
                LoomAppUI.info(L.inAppLinks.botNotFound, for: window)
                afterComplete(false)
                return
            }
            if canInviteUsersToBot(bot) {
                LoomPeerPicker.presentBotInvite(context: context, window: window, bot: bot)
            } else if isExternal {
                confirmLockdownChat(context: context, peerId: bot.id) {
                    context.bindings.rootNavigation().push(PeerInfoSession(context: context, peer: bot).makePage())
                }
            } else {
                callback(bot.id, false, nil, nil)
            }
            afterComplete(true)
        })
    }

    func inviteBotToGroup(username: String, action: ChatInitialAction?, rights: String?, isChannel: Bool, callback: @escaping LinkPeerCallback) {
        _ = pending(namedPeer(username, context: context)).start(next: { bot in
            guard let bot else { return }
            let payload: String = if case let .start(data, _) = action { data } else { "" }
            let title = isChannel ? L.selectPeers.titleSelectChannel : (payload.isEmpty ? L.selectPeers.titleSelectGroupOrChannel : L.selectPeers.titleSelectGroup)
            let peerSettings: PeerPickerSettings = isChannel ? [.channels, .checkInvite] : (payload.isEmpty ? [.groups, .channels, .checkInvite] : [.groups, .checkInvite])
            let picked: Signal<[PeerId], NoError> = LoomPeerPicker.present(window: window, context: context, title: title, source: .chats(settings: peerSettings), limit: 1)
            let loadedPair: Signal<(dest: Peer, source: Peer), NoError> = picked |> filter { !$0.isEmpty } |> mapToSignal { ids in
                let sourceId = ids[0]
                return combineLatest(context.account.postbox.loadedPeerWithId(bot.id), context.account.postbox.loadedPeerWithId(sourceId))
                    |> map { (dest: $0, source: $1) }
            }
            _ = (loadedPair |> deliverOnMainQueue).start(next: { values in
                let add: (PeerId, Bool) -> Void = { peerId, added in
                    if payload.isEmpty || values.source.isChannel {
                        if added {
                            callback(peerId, true, nil, nil)
                        } else {
                            let request = addBotAsMember(context: context, peer: values.dest, to: values.source)
                            _ = linkProgress(request, progress: progress, window: window).start(error: { LoomAppUI.info($0, for: window) }, completed: { callback(values.source.id, true, nil, nil) })
                        }
                    } else {
                        let signal = linkProgress(context.engine.messages.requestStartBotInGroup(botPeerId: bot.id, groupPeerId: peerId, payload: payload), progress: progress, window: context.window)
                        _ = signal.start(next: { result in
                            if case let .channelParticipant(participant) = result {
                                context.peerChannelMemberCategoriesContextsManager.externallyAdded(peerId: peerId, participant: participant)
                            }
                            callback(peerId, true, nil, nil)
                        }, error: { _ in
                            LoomAppUI.info(L.unscoped.unknownError, for: window)
                        })
                    }
                }
                let canPromote: Bool
                switch values.source {
                case let channel as TelegramChannel: canPromote = channel.groupAccess.isCreator || channel.adminRights?.rights.contains(.canAddAdmins) == true
                case let group as TelegramGroup: canPromote = if case .creator = group.role { true } else { false }
                default: return
                }
                if canPromote {
                    LoomScreens.present("channel.addbot", context: context, state: ["peerId": .string(String(values.source.id.toInt64())), "adminId": .string(String(values.dest.id.toInt64())), "requestedRights": .string(rights ?? "")], window: window, onResult: { if let id = $0.asString.flatMap(Int64.init) { add(PeerId(id), true) } })
                } else {
                    LoomAppUI.ask(L.confirm.addBotToGroup(values.source.displayTitle), for: window) { if $0.ok { add(values.source.id, false) } }
                }
            })
        })
    }

    func attachBot(_ bot: Peer, botname: String, choose: [String]?, action: ChatInitialAction, messageId: MessageId?, origin inheritedOrigin: InAppLinkOrigin, callback: @escaping LinkPeerCallback) {
        let origin = inheritedOrigin.restricting(context: context, peerId: bot.id)
        let openTarget: (Peer) -> Void = { peer in
            let target = origin.restricting(context: context, peerId: peer.id)
            target.perform {
                LoomSpinnerBinding.during(progress) {
                    callback(peer.id, true, messageId?.peerId == peer.id ? messageId : nil, action)
                }
            }
        }
        let categories = ["users", "groups", "channels", "bots"]
        if let choose, choose.count == 1, !categories.contains(choose[0]) {
            let signal = namedPeer(choose[0], context: context) |> take(1) |> deliverOnMainQueue
            _ = origin.preserving(pending(signal)).start(next: { peer in
                if let peer { openTarget(peer._asPeer()) }
            })
        } else if let choose, !choose.isEmpty {
            var settings: PeerPickerSettings = .init()
            if choose.contains("users") {
                settings.insert(.contacts)
                settings.insert(.remote)
            }
            if choose.contains("bots") { settings.insert(.bots) }
            if choose.contains("groups") { settings.insert(.groups) }
            if choose.contains("channels") { settings.insert(.channels) }
            let selection = origin.perform {
                LoomPeerPicker.present(window: window, context: context, title: L.selectPeers.titleSelectChat, source: .chats(settings: settings), limit: 1)
            }
            _ = origin.preserving(selection |> take(1)).start(next: { peerIds in
                guard let peerId = peerIds.first else { return }
                let target = origin.restricting(context: context, peerId: peerId)
                target.perform {
                    let signal = context.account.postbox.loadedPeerWithId(peerId) |> take(1) |> deliverOnMainQueue
                    _ = target.preserving(signal).start(next: { peer in
                        guard peer.id == peerId else { return }
                        openTarget(peer)
                    })
                }
            })
        } else {
            let navigation = context.bindings.rootNavigation()
            let initialController = navigation.controller
            let initialChat = ChatController.binding(initialController)
            let location = initialChat?.chatLocation
            let target = origin.restricting(context: context, peerId: location?.peerId ?? bot.id)
            let deliver: (Bool) -> Void = { [weak initialController] forceBotChat in
                guard let initialController, navigation.controller === initialController else { return }
                target.perform {
                    if let chat = ChatController.binding(initialController), !forceBotChat {
                        guard chat.chatLocation == location else { return }
                        if let analyticsContext = target.context { chat.inheritAnalyticsContext(analyticsContext) }
                        LoomSpinnerBinding.during(progress) { chat.chatInteraction.invokeInitialAction(action: action) }
                    } else {
                        openTarget(bot)
                    }
                }
            }
            target.perform {
                let signal = context.engine.messages.getAttachMenuBot(botId: bot.id) |> take(1)
                _ = target.preserving(pending(signal)).start(next: { _ in
                    deliver(false)
                }, error: { _ in
                    deliver(bot.username != botname)
                })
            }
        }
    }

    func webApp(_ bot: Peer, appname: String, command: String?, messageId: MessageId?, origin inheritedOrigin: InAppLinkOrigin, callback: @escaping (Peer, MessageId?, ChatInitialAction?) -> Void) {
        let botOrigin = InAppLinkOrigin(inheritedOrigin.context ?? Analytics.shared.unresolvedContext()).restricting(context: context, peerId: bot.id)
        if appname.isEmpty {
            botOrigin.perform {
                BrowserStateContext.get(context).open(tab: .mainapp(bot: .init(bot), source: .inline(startParam: command ?? "")), analyticsContext: botOrigin.context)
            }
            return
        }

        let navigation = context.bindings.rootNavigation()
        let initialChat = ChatController.binding(navigation.stack.first { ChatController.binding($0) != nil })
        let location = initialChat?.chatLocation
        let hadChat = initialChat != nil
        let peerId = location?.peerId ?? bot.id
        let origin = botOrigin.restricting(context: context, peerId: peerId)
        let isCurrent: () -> Bool = { [weak initialChat] in
            let current = ChatController.binding(navigation.stack.first { ChatController.binding($0) != nil })
            if hadChat {
                guard let initialChat, current === initialChat else { return false }
                return initialChat.chatLocation == location
            }
            return current == nil
        }
        var finished = false
        let fallback: (MessageId?) -> Void = { messageId in
            guard !finished else { return }
            finished = true
            guard isCurrent() else { return }
            origin.perform { callback(bot, messageId, nil) }
        }
        let open: (BotApp, RequestWebViewResult) -> Void = { [weak initialChat] botApp, result in
            guard !finished else { return }
            finished = true
            guard isCurrent() else { return }
            origin.perform {
                if let initialChat {
                    if let analyticsContext = origin.context { initialChat.inheritAnalyticsContext(analyticsContext) }
                    initialChat.chatInteraction.invokeInitialAction(action: .openWebview(botPeer: .init(bot), botApp: botApp, result: result))
                } else {
                    BrowserStateContext.get(context).open(tab: .straight(bot: .init(bot), peerId: peerId, title: botApp.title, result: result), analyticsContext: origin.context)
                }
            }
        }
        let request: (BotApp, Bool) -> Void = { botApp, allowWrite in
            guard !finished, isCurrent() else { return }
            origin.perform {
                let signal = context.engine.messages.requestAppWebView(peerId: peerId, appReference: .id(id: botApp.id, accessHash: botApp.accessHash), payload: command, themeParams: generateWebAppThemeParams(theme), compact: false, fullscreen: false, allowWrite: allowWrite) |> take(1) |> deliverOnMainQueue
                _ = origin.preserving(pending(signal)).start(next: { result in
                    open(botApp, result)
                }, error: { _ in
                    fallback(messageId)
                })
            }
        }
        origin.perform {
            let signal = context.engine.messages.getBotApp(botId: bot.id, shortName: appname) |> take(1) |> deliverOnMainQueue
            _ = origin.preserving(pending(signal)).start(next: { botApp in
                guard !finished, isCurrent() else { return }
                if !botApp.flags.contains(.notActivated) {
                    request(botApp, false)
                    return
                }
                let decision = InAppLinkDecision(origin: origin)
                var options: [ModalAlertData.Option] = []
                if botApp.flags.contains(.requiresWriteAccess) {
                    options.append(.init(string: L.bot.allowSendMessages(bot.displayTitle), isSelected: true, mandatory: true))
                }
                let data = ModalAlertData(title: nil, info: L.webApp.firstOpenTerms(L.botInfo.launchInfoPrivacyUrl), description: nil, ok: L.bot.launchApp, options: options, mode: .confirm(text: L.modal.cancel, isThird: false), header: BrowserStateContext.termsHeader(context: context, peer: .init(bot), onInfo: {
                    decision.resolve {
                        guard !finished, isCurrent() else { return }
                        fallback(nil)
                        LoomModals.closeAll(in: window)
                    }
                }))
                showModalAlert(for: window, data: data, completion: { result in
                    decision.resolve {
                        guard !finished, isCurrent() else { return }
                        FastSettings.markWebAppAsConfirmed(bot.id)
                        request(botApp, result.selected[0] ?? false)
                    }
                }, cancel: {
                    decision.resolve { finished = true }
                }, onDeinit: {
                    decision.dismissed()
                })
            }, error: { _ in
                fallback(messageId)
            })
        }
    }

    func createBot(_ managerUsername: String, botUsername: String, title: String?) {
        let manager = namedPeer(managerUsername, context: context)
        _ = pending(manager).start(next: { peer in
            if let user = peer?._asPeer() as? TelegramUser, let botInfo = user.botInfo, botInfo.flags.contains(.canManageBots) {
                present(LoomScreens.modal("compose.createbot", context: context, state: ["managerUsername": .string(managerUsername), "botUsername": .string(botUsername), "botName": .string(title ?? ""), "viaDeeplink": true]))
            } else {
                LoomAppUI.toast(L.inAppLinks.botManagementDisabled(managerUsername), for: window)
            }
        })
    }
}
