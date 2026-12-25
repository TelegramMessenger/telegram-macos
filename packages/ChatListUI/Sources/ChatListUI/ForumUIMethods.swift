import Foundation
import InputDataUI
import AppAnalytics
import TelegramCore
import Postbox
import FoundationUtils; import Colors
import LoomUI
import SwiftSignalKit
import TelegramMediaResources
import TelegramContext
import TelegramTheme
import TelegramUtils
import ChatModeTypes
import ChatHistoryModel
import HiddenChats


public struct ForumUI {
    public static func open(_ peerId: PeerId, addition: Bool, context: any AccountContextProtocol, threadId: Int64? = nil, fullWidth: Bool = false, initialAction: ChatInitialAction? = nil, navigationStyle: ViewControllerStyle? = nil) {
        open(peerId, addition: addition, context: context, threadId: threadId, fullWidth: fullWidth, initialAction: initialAction, analyticsContext: nil, navigationStyle: navigationStyle)
    }

    public static func open(_ peerId: PeerId, addition: Bool, context: any AccountContextProtocol, threadId: Int64? = nil, fullWidth: Bool = false, initialAction: ChatInitialAction? = nil, analyticsContext: AnalyticsContext?, navigationStyle: ViewControllerStyle? = nil) {
        let origin = ForumNavigationOrigin(context: context, peerId: peerId, inherited: analyticsContext)
        let presentation = origin.context?.beginPresentation()
        defer { presentation?.end() }

        if threadId == nil, peerId != context.peerId, HiddenChatsContext.context(for: context.account).current.opensWithoutHistory(peerId) {
            ChatListAppActions.navigateToChatObserved(context, .peer(peerId), .history, nil, initialAction, nil, addition, navigationStyle, analyticsContext: origin.context, callback: { _ in })
            return
        }

        let signal: Signal<Bool, NoError>
        
        if let threadId = threadId {
            signal = openTopic(threadId, peerId: peerId, context: context, analyticsContext: origin.context, navigationStyle: navigationStyle) |> map { _ in context.layout == .dual }
        } else {
            let viewAsMessages: Signal<(Bool?, Bool?), NoError> = combineLatest(getCachedDataView(peerId: peerId, postbox: context.account.postbox) |> map { $0 as? CachedChannelData }, context.engine.data.get(TelegramEngine.EngineData.Item.Peer.Peer(id: peerId)))
            |> map { ($0?.viewForumAsMessages.knownValue, $1?._asPeer().displayForumAsTabs) }
            |> deliverOnMainQueue
            |> take(1)
            
            signal = origin.preserving(viewAsMessages) |> mapToSignal { value, displayAsTabs in
                let insertChat:(Bool)->Signal<Bool, NoError> = { displayAsTabs in
                    let ready = Promise<Bool>()
                    ChatListAppActions.navigateToChatObserved(context, .peer(peerId), .history, nil, initialAction, nil, addition, navigationStyle, analyticsContext: origin.context, callback: { controller in
                        ready.set(controller.ready.get() |> map { !displayAsTabs && context.layout != .single && $0 })
                    })
                    return ready.get() |> take(1)
                }
                
                if displayAsTabs == true || context.layout == .minimisize { return insertChat(true) }
                return value == true ? insertChat(false) : .single(true)
            }
        }
        
        _ = origin.preserving(signal |> filter { $0 } |> take(1) |> deliverOnMainQueue).start(next: { _ in
            let navigation = context.mainNavigation
            let current = navigation.controller
            let parent = chatListBinding(current)?.mode
            if parent?.isForumLike == true {
                origin.bind(current)
                if context.layout != .single, current.isLoaded() { current.view.shake(beep: false) }
            } else {
                let mode: PeerListMode = peerId == context.peerId ? .savedMessagesChats(peerId: peerId) : .forum(peerId, fullWidth || context.layout == .minimisize, parent?.groupId == .archive)
                func show<C: AccountContextProtocol>(_ ctx: C) {
                    let controller = origin.perform { ChatListSession(ctx, modal: false, mode: mode).makePage() }
                    origin.bind(controller)
                    navigation.push(controller, style: chatListBinding(controller)?.retainsForumRail == true ? .push : navigationStyle)
                }
                show(context)
            }
            if context.layout == .single { context.bindings.rootNavigation().gotoEmpty(navigationStyle != ViewControllerStyle.none) }
        })
    }
    public static func openTopic(_ threadId: Int64, peerId: PeerId, context: any AccountContextProtocol, messageId: MessageId? = nil, animated: Bool = false, addition: Bool = false, initialAction: ChatInitialAction? = nil, isMonoforum: Bool = false, navigationStyle: ViewControllerStyle? = nil) -> Signal<Bool, NoError> {
        return openTopic(threadId, peerId: peerId, context: context, messageId: messageId, animated: animated, addition: addition, initialAction: initialAction, isMonoforum: isMonoforum, analyticsContext: nil, navigationStyle: navigationStyle)
    }

    public static func openTopic(_ threadId: Int64, peerId: PeerId, context: any AccountContextProtocol, messageId: MessageId? = nil, animated: Bool = false, addition: Bool = false, initialAction: ChatInitialAction? = nil, isMonoforum: Bool = false, analyticsContext: AnalyticsContext?, navigationStyle: ViewControllerStyle? = nil) -> Signal<Bool, NoError> {
        let origin = ForumNavigationOrigin(context: context, peerId: peerId, inherited: analyticsContext)
        let presentation = origin.context?.beginPresentation()
        defer { presentation?.end() }

        
        let controller = context.bindings.rootNavigation().controller
        
        if AppActions.perform(.chatFocusOrInvokeTopic, context, (peerId, threadId, true, messageId, initialAction, { origin.bind(controller) })) == true {
            return origin.preserving(controller.ready.get())
        }
        
        let threadMessageId = makeThreadIdMessageId(peerId: peerId, threadId: threadId)
        let signal: Signal<ThreadInfo?, FetchChannelReplyThreadMessageError>
        
        if isMonoforum {
            signal = .single(nil)
        } else {
            signal = fetchAndPreloadReplyThreadInfo(context: context, subject: .groupMessage(threadMessageId), preload: false) |> map(Optional.init)
            |> deliverOnMainQueue
            
        }
        
        _ = context.engine.peers.updateForumViewAsMessages(peerId: peerId, value: false).start()
        
        let ready: Promise<Bool> = Promise()
        
        var receivedResult = false
        _ = origin.preserving(signal |> take(1)).start(next: { result in
            receivedResult = true
            
            let updatedMode: ChatMode
            
                        
            let chatLocation: ChatLocation
            
            let chatLocationContextHolder = result?.contextHolder ?? Atomic<ChatLocationContextHolder?>(value: nil)

            
            if let result {
                chatLocation = .thread(result.message)
                updatedMode = .thread(mode:  .topic(origin: threadMessageId))
            } else {
                chatLocation = .makeSaved(peerId, peerId: PeerId(threadId), isMonoforum: true)
                updatedMode = .history
            }
            ChatListAppActions.navigateToChatObserved(context, chatLocation, updatedMode, .init(messageId: messageId), initialAction, chatLocationContextHolder, addition, navigationStyle ?? (animated ? .push : nil), analyticsContext: origin.context, callback: { controller in
                ready.set(controller.ready.get())
            })
            
        }, error: { error in
            ready.set(.single(false))
        }, completed: {
            if !receivedResult {
                ready.set(.single(false))
            }
        })
        
        return origin.preserving(ready.get())
    }
    
    public static func openSavedMessages(_ threadId: Int64, context: any AccountContextProtocol, messageId: MessageId? = nil, animated: Bool = false, addition: Bool = false, initialAction: ChatInitialAction? = nil, navigationStyle: ViewControllerStyle? = nil) -> Signal<Bool, NoError> {
        
        let controller = context.bindings.rootNavigation().controller
        
        if AppActions.perform(.chatFocusOrInvokeTopic, context, (context.peerId, threadId, false, messageId, initialAction, nil)) == true {
            return controller.ready.get()
        }
        
        let threadMessage = ChatReplyThreadMessage(peerId: context.peerId, threadId: threadId, channelMessageId: nil, isChannelPost: false, isForumPost: false, isMonoforumPost: false, maxMessage: nil, maxReadIncomingMessageId: nil, maxReadOutgoingMessageId: nil, unreadCount: 0, initialFilledHoles: IndexSet(), initialAnchor: .automatic, isNotAvailable: false)
        let threadMessageId = makeThreadIdMessageId(peerId: context.peerId, threadId: threadId)
        
        let ready: Promise<Bool> = Promise()
        
        context.openChat(.thread(threadMessage), mode: .thread(mode: .savedMessages(origin: threadMessageId)), focus: .init(messageId: messageId), additional: addition, style: navigationStyle ?? (animated ? .push : nil)) { controller in
            ready.set(controller.ready.get())
        }
        
        return ready.get()
    }
    
    public static func openInfo(_ peerId: PeerId, context: any AccountContextProtocol) {
        let navigation = context.bindings.rootNavigation()
        if let current = chatListProfile(navigation.controller), current.peerId == peerId, current.threadInfo == nil { return }
        context.openProfile(peerId, in: navigation)
    }
    public static func createTopic(_ peerId: PeerId, context: any AccountContextProtocol) {
        LoomScreens.open("forum.topic", context: context, state: ["peer": .string(String(peerId.toInt64()))])
    }
    public static func editTopic(_ peerId: PeerId, data: MessageHistoryThreadData, threadId: Int64, context: any AccountContextProtocol) {
        LoomScreens.open("forum.topic", context: context, state: ["peer": .string(String(peerId.toInt64())), "threadId": .string(String(threadId)),
            "name": .string(data.info.title), "originalIcon": .string(data.info.icon.map(String.init) ?? ""),
            "originalColor": .int(Int(data.info.iconColor)), "hidden": .bool(data.isHidden)])
    }
}
