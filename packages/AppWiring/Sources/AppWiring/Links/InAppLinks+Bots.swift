import TelegramLinks
import LoomUI
import AppAnalytics
import ChatModeTypes
import FeatureScreensUI
import InputDataUI
import LockdownDialogs
import TelegramEngineBackend
import TelegramScreenBackend
import ChatCore
import InAppSettings
import SwiftSignalKit
import TelegramCore
import TelegramTheme
import WebAppUI

extension LinkResolver {
    func botInvite(username: String, isExternal: Bool, callback: @escaping LinkPeerOpener, afterComplete: @escaping (Bool) -> Void) {
        let resolved: Signal<ResolvePeerResult, NoError> = context.engine.peers.resolvePeerByName(name: username, referrer: nil, ageLimit: 0)
        let signal: Signal<EngineRawPeer?, NoError> = ((resolved |> filter { $0 != .progress }) |> map { $0.result?._asPeer() }) |> take(1)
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
                    context.openProfile(bot.id)
                }
            } else {
                callback(bot.id, false, nil, nil)
            }
            afterComplete(true)
        })
    }

    func inviteBotToGroup(username: String, action: ParsedChatLinkAction?, rights: String?, isChannel: Bool, callback: @escaping LinkPeerOpener) {
        _ = pending(namedPeer(username, context: context)).start(next: { bot in
            guard let bot else { return LoomAppUI.info(L.inAppLinks.botNotFound, for: window) }
            let payload: String = if case let .start(data, _) = action { data } else { "" }
            let title = isChannel ? L.selectPeers.titleSelectChannel : (payload.isEmpty ? L.selectPeers.titleSelectGroupOrChannel : L.selectPeers.titleSelectGroup)
            let peerSettings: PeerPickerSettings = isChannel ? .botAdminChannels : (payload.isEmpty ? [.groups, .channels, .checkInvite] : [.groups, .checkInvite])
            let picked: Signal<[EnginePeer.Id], NoError> = LoomPeerPicker.present(window: window, context: context, title: title, source: .chats(settings: peerSettings), limit: 1)
            let selected: Signal<EnginePeer?, NoError> = picked |> filter { !$0.isEmpty } |> mapToSignal { ids in
                context.engine.data.get(TelegramEngine.EngineData.Item.Peer.Peer(id: ids[0]))
            }
            _ = (selected |> deliverOnMainQueue).start(next: { peer in
                guard let group = peer?._asPeer(), group is TelegramChannel || group is TelegramGroup else { return }
                let add: (EnginePeer.Id, Bool) -> Void = { peerId, added in
                    if payload.isEmpty || group.isChannel {
                        if added {
                            callback(peerId, true, nil, nil)
                        } else {
                            let request = addBotAsMember(context: context, botId: bot.id, to: group.id)
                            _ = linkProgress(request, progress: progress, window: window).start(error: { LoomAppUI.info($0, for: window) }, completed: { callback(group.id, true, nil, nil) })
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
                let canPromote = (group as? TelegramChannel)?.hasPermission(.addAdmins) ?? group.groupAccess.isCreator
                if canPromote {
                    LoomScreens.present("channel.addbot", context: context, state: ["peerId": .string(String(group.id.toInt64())), "adminId": .string(String(bot.id.toInt64())), "requestedRights": .string(rights ?? "")], window: window, onResult: { if let id = $0.asString.flatMap(Int64.init) { add(EnginePeer.Id(id), true) } })
                } else {
                    LoomAppUI.ask(L.confirm.addBotToGroup(group.displayTitle), for: window) { if $0.ok { add(group.id, false) } }
                }
            })
        })
    }

    func attachBot(_ bot: EngineRawPeer, botname: String, choose: [String]?, action: ChatInitialAction, messageId: EngineMessage.Id?, origin inheritedOrigin: InAppLinkOrigin, callback: @escaping LinkPeerOpener) {
        let origin = inheritedOrigin.restricting(context: context, peerId: bot.id)
        let openTarget: (EngineRawPeer) -> Void = { peer in
            let target = origin.restricting(context: context, peerId: peer.id)
            target.perform {
                LoomSpinnerBinding.during(progress) {
                    callback(peer.id, true, messageId?.peerId == peer.id ? messageId : nil, action)
                }
            }
        }
        let categories: [String: PeerPickerSettings] = ["users": [.contacts, .remote], "groups": .groups, "channels": .channels, "bots": .bots]
        if let choose, choose.count == 1, categories[choose[0]] == nil {
            let signal = namedPeer(choose[0], context: context) |> take(1) |> deliverOnMainQueue
            _ = origin.preserving(pending(signal)).start(next: { peer in
                if let peer { openTarget(peer._asPeer()) } else { LoomAppUI.info(L.alert.userDoesntExists, for: window) }
            })
        } else if let choose, !choose.isEmpty {
            let settings = PeerPickerSettings(choose.compactMap { categories[$0] })
            let selection = origin.perform {
                LoomPeerPicker.present(window: window, context: context, title: L.selectPeers.titleSelectChat, source: .chats(settings: settings), limit: 1)
            }
            _ = origin.preserving(selection |> take(1)).start(next: { peerIds in
                guard let peerId = peerIds.first else { return }
                let target = origin.restricting(context: context, peerId: peerId)
                target.perform {
                    let signal = context.engine.data.get(TelegramEngine.EngineData.Item.Peer.Peer(id: peerId)) |> deliverOnMainQueue
                    _ = target.preserving(signal).start(next: { peer in
                        guard let peer = peer?._asPeer(), peer.id == peerId else { return }
                        openTarget(peer)
                    })
                }
            })
        } else {
            let navigation = context.bindings.rootNavigation()
            let initialController = navigation.controller
            let initialChat = chatSession(initialController)
            let location = initialChat?.chatLocation
            let target = origin.restricting(context: context, peerId: location?.peerId ?? bot.id)
            let deliver: (Bool) -> Void = { [weak initialController] forceBotChat in
                guard let initialController, navigation.controller === initialController else { return }
                target.perform {
                    if let chat = chatSession(initialController), !forceBotChat {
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

    func webApp(_ bot: EngineRawPeer, appname: String, command: String?, messageId: EngineMessage.Id?, origin inheritedOrigin: InAppLinkOrigin, callback: @escaping (EngineRawPeer, EngineMessage.Id?, ChatInitialAction?) -> Void) {
        let botOrigin = InAppLinkOrigin(inheritedOrigin.context ?? Analytics.shared.unresolvedContext()).restricting(context: context, peerId: bot.id)
        if appname.isEmpty {
            botOrigin.perform {
                BrowserStateContext.get(context).open(tab: .mainapp(bot: .init(bot), source: .inline(startParam: command ?? "")), analyticsContext: botOrigin.context)
            }
            return
        }

        let navigation = context.bindings.rootNavigation()
        let initialChat = chatSession(navigation.stack.last { chatSession($0) != nil })
        let location = initialChat?.chatLocation
        let hadChat = initialChat != nil
        let peerId = location?.peerId ?? bot.id
        let origin = botOrigin.restricting(context: context, peerId: peerId)
        let isCurrent: () -> Bool = { [weak initialChat] in
            let current = chatSession(navigation.stack.last { chatSession($0) != nil })
            if hadChat {
                guard let initialChat, current === initialChat else { return false }
                return initialChat.chatLocation == location
            }
            return current == nil
        }
        var finished = false
        let fallback: (EngineMessage.Id?) -> Void = { messageId in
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
                let decision = AnalyticsDecision(context: origin.context)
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
                        AccountPreferences(context.account.id.int64).markWebAppAsConfirmed(bot.id, accountId: context.peerId)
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
        _ = pending(namedPeer(managerUsername, context: context)).start(next: { peer in
            if let user = peer?._asPeer() as? TelegramUser, let botInfo = user.botInfo, botInfo.flags.contains(.canManageBots) {
                present(LoomScreens.modal("compose.createbot", context: context, state: ["managerUsername": .string(managerUsername), "botUsername": .string(botUsername), "botName": .string(title ?? ""), "viaDeeplink": true]))
            } else {
                LoomAppUI.toast(L.inAppLinks.botManagementDisabled(managerUsername), for: window)
            }
        })
    }
}
