import FoundationUtils
import HTMLBubbles
import InputDataUI
import SwiftSignalKit
import TelegramCore
import InAppSettings
import TelegramContext
import TelegramTheme
import TelegramUtils
import HiddenChats
import ChatHistoryModel

final class ChatListDelivery {
    private enum State: Equatable {
        case visible, covered, moving(ChatListQuery)
    }
    private let state = ValuePromise<State>(.visible, ignoreRepeated: true)
    var covered = false { didSet { if covered != oldValue { moving = nil } } }
    var moving: ChatListQuery? { didSet { state.set(covered ? .covered : moving.map(State.moving) ?? .visible) } }

    func latest<T>(_ input: T, for query: ChatListQuery) -> Signal<T, NoError> {
        state.get() |> filter { $0 != .covered && $0 != .moving(query) } |> take(1) |> map { _ in input }
    }
}

struct ChatListFeed {
    private let context: any AccountContextProtocol
    private let mode: PeerListMode
    private let animateGroupNextTransition: Atomic<EngineChatList.Group?>
    private let rowInputs: Promise<RowInputs>

    typealias ListUpdate = (ChatListViewUpdate, FilterData, ChatFolderUpdates?)

    private struct RowInputs {
        let appearance: Appearance
        let state: ChatListStateProjection
        let inAppSettings: InAppNotificationSettings
        let additionalSettings: AdditionalSettings
        let storyState: EngineStorySubscriptions?
        let suspiciousSession: [NewSessionReview]
        let suggestions: [ServerProvidedSuggestion]
        let crashReportCard: ChatListCrashReportCard?
        let aiAssistant: ChatListAIAssistantItem?
        let aiChats: [ChatListAIChatItem]
        let birthdays: [UIChatListBirthday]
        let myBirthday: TelegramBirthday?
        let missingBalanceState: StarsSubscriptionsContext.State?
        let appConfiguration: AppConfiguration
        let hasAuctionBids: Bool
        let simLimited: Bool
        let pendingRemovals: Set<EnginePeer.Id>
    }

    init(context: any AccountContextProtocol, mode: PeerListMode, state: Signal<PeerListState, NoError>,
         subscriptions: StarsSubscriptionsContext?, nextGroup: Atomic<EngineChatList.Group?>) {
        self.context = context
        self.mode = mode
        self.animateGroupNextTransition = nextGroup
        let storyState: Signal<EngineStorySubscriptions?, NoError> = mode.groupId == .root
            ? combineLatest(context.engine.messages.storySubscriptions(isHidden: true), HiddenChatsContext.context(for: context.account).visibility) |> map { Optional($1.apply(to: $0)) }
            : .single(nil)
        let aiChats: Signal<[ChatListAIChatItem], NoError> = mode == .plain ? (AppActions.perform(.chatListAIChats, context, ()) ?? .single([])) : .single([])
        let suggestions = combineLatest(
            context.engine.notices.getServerProvidedSuggestions(),
            AppActions.perform(.chatListCrashReportCard, context, ()) ?? .single(nil),
            AppActions.perform(.chatListAIAssistant, context, ()) ?? .single(nil),
            aiChats, context.engine.accountData.simBindState()
        )
        let birthdays: Signal<[UIChatListBirthday], NoError> = combineLatest(context.engine.notices.getServerDismissedSuggestions(), context.account.stateManager.contactBirthdays, HiddenChatsContext.context(for: context.account).visibility)
        |> map { dismissed, list, visibility in (list.filter { $0.value.isToday && visibility.isVisible($0.key) }, dismissed) }
        |> mapToSignal { context.engine.chatListBirthdays($0, dismissed: $1) }
        let subState: Signal<StarsSubscriptionsContext.State?, NoError> = subscriptions.map { $0.state |> map(Optional.init) } ?? .single(nil)
        rowInputs = Promise(initializeOnFirstAccess: combineLatest(
            appearanceSignal,
            state |> map(ChatListStateProjection.init) |> distinctUntilChanged,
            appNotificationSettings(accountManager: context.sharedContext.accountManager),
            additionalSettings(accountManager: context.sharedContext.accountManager),
            storyState,
            newSessionReviews(postbox: context.account.postbox),
            suggestions,
            birthdays,
            context.engine.data.subscribe(TelegramEngine.EngineData.Item.Peer.Birthday(id: context.peerId)),
            subState,
            context.engine.chatListConfiguration(),
            context.giftAuctionsManager.state |> map { $0.contains { $0.myState.bidAmount != nil } } |> distinctUntilChanged,
            PendingChatRemovals.get(context).hiddenPeerIds
        ) |> map { appearance, state, inAppSettings, additionalSettings, storyState, suspiciousSession, suggestionsPack, birthdays, myBirthday, missingBalanceState, appConfiguration, hasAuctionBids, pendingRemovals in
            RowInputs(appearance: appearance, state: state, inAppSettings: inAppSettings, additionalSettings: additionalSettings,
                      storyState: storyState, suspiciousSession: suspiciousSession, suggestions: suggestionsPack.0,
                      crashReportCard: suggestionsPack.1, aiAssistant: suggestionsPack.2, aiChats: suggestionsPack.3,
                      birthdays: birthdays, myBirthday: myBirthday, missingBalanceState: missingBalanceState,
                      appConfiguration: appConfiguration, hasAuctionBids: hasAuctionBids, simLimited: suggestionsPack.4?.limited == true, pendingRemovals: pendingRemovals)
        })
    }

    private func listUpdates(for filters: Signal<FilterData, NoError>) -> Signal<ListUpdate, NoError> {
        let context = self.context
        let mode = self.mode
        let hiddenChats = HiddenChatsContext.context(for: context.account)
        let filtersHiddenChats: Bool
        switch mode.location {
        case .chatList, .savedMessagesChats:
            filtersHiddenChats = true
        default:
            filtersHiddenChats = false
        }
        return combineLatest(filters |> distinctUntilChanged(isEqual: { $0.query == $1.query }), hiddenChats.visibility) |> mapToSignal { data, visibility in
            let baseFilter: ChatListFilter? = ChatListAgentsFolder.isAgents(data.filter) ? .allChats : data.filter
            let archiveState: Signal<HiddenChatsArchiveState, NoError> = filtersHiddenChats && mode.groupId == .root ? hiddenChats.archivedHiddenState(visibility) : .single(.unaffected)
            let updates: Signal<ChatFolderUpdates?, NoError>
            if case let .filter(folderId, _, _, folder) = data.filter, folder.isShared {
                updates = (.single(nil) |> then(context.engine.peers.subscribedChatFolderUpdates(folderId: folderId))) |> distinctUntilChanged
            } else {
                updates = .single(nil)
            }
            return combineLatest(archiveState, updates, chatListViewForLocation(chatListLocation: mode.location, location: data.request, filter: filtersHiddenChats ? visibility.apply(to: baseFilter) : baseFilter, account: context.account))
            |> mapToSignal { archiveState, updates, view in
                var view = view
                if filtersHiddenChats { view.list = visibility.apply(to: view.list, archive: archiveState) }
                return context.engine.protectingPreviews(of: view.list) |> map { view.list = $0; return (view, data, updates) }
            }
        }
    }

    func entries(for filters: Signal<FilterData, NoError>, delivery: ChatListDelivery? = nil, preview: Bool = false) -> Signal<(ListUpdate, [AppearanceWrapperEntry<UIChatListEntry>], ChatListStateProjection), NoError> {
        let updates = listUpdates(for: filters)
        let context = self.context
        let mode = self.mode
        let animateGroupNextTransition = self.animateGroupNextTransition
        let shell = ChatListShell()
        let inputs = combineLatest(queue: prepareQueue, updates, rowInputs.get())
        let changes = delivery.map { delivery in
            inputs |> mapToSignal { pair in delivery.latest(pair, for: pair.0.1.query) } |> deliverOn(prepareQueue)
        } ?? inputs
        return changes |> mapToQueue { value, inputs in
            let (update, filterData, folderUpdates) = value
            let state = inputs.state
            guard preview || filterData.filter == state.filterData.filter else { return .complete() }
            let folders = FilterData(tabs: state.filterData.tabs.filter { !ChatListAgentsFolder.isAgents($0) },
                                     showTags: state.filterData.showTags, requestTimestamp: 0)
            let showsOnlyAgents = ChatListAgentsFolder.isAgents(filterData.filter)
            let hiddenItems = state.hiddenItems
            var mapped: [UIChatListEntry] = []
            mapped.reserveCapacity((showsOnlyAgents ? 0 : update.list.items.count) + update.list.groupItems.count + 3)

            func appendChat(_ item: EngineChatList.Item, additional: UIChatAdditionalItem? = nil) {
                let space: PeerActivitySpace
                var generalStatus: ItemHideStatus?
                switch item.id {
                case let .forum(threadId):
                    space = .init(peerId: item.renderedPeer.peerId, category: .thread(threadId))
                    if threadId == 1, item.threadData?.isHidden == true {
                        generalStatus = hiddenItems.generalTopic ?? .hidden(true)
                    }
                case let .chatList(peerId):
                    if !state.mode.isSavedMessages, inputs.pendingRemovals.contains(peerId) { return }
                    space = .init(peerId: peerId, category: .global)
                }
                mapped.append(.chat(item, state.activities.activities[space] ?? [], additional, filter: filterData.filter,
                                    generalStatus: generalStatus, selectedForum: state.selectedForum, appearMode: state.controllerAppear,
                                    hideContent: state.appear == .short, folders: folders, communityCategories: update.communityCategories,
                                    canPreviewChat: inputs.additionalSettings.previewChats,
                                    assistantReply: inputs.aiAssistant?.unreadPeers.contains(item.renderedPeer.peerId) ?? false))
            }

            if !showsOnlyAgents {
                for item in update.list.items { appendChat(item) }
            }
            let list = update.list
            let plan = ChatListSlots(shell.decide("rowPlan", .record([
                "plain": .bool(state.mode == .plain), "forum": .bool(state.forumPeer != nil), "short": .bool(state.appear == .short),
                "all": .bool(filterData.filter == .allChats),
                "later": .bool(list.hasLater), "empty": .bool(mapped.isEmpty), "groups": .bool(!list.groupItems.isEmpty),
                "stories": .bool(inputs.storyState?.items.isEmpty == false), "agents": .bool(showsOnlyAgents),
                "assistant": .bool(inputs.aiAssistant?.showsRow == true), "chats": .bool(ChatListAgentsFolder.showsAgents(in: filterData.filter)),
                "dev": .bool(inputs.appConfiguration.getGeneralValue("dev", orElse: 0) == 1)
            ])))
            if plan["extras"] {
                var index = list.groupItems.count
                for extra in list.additionalItems where !hiddenItems.promo.contains(extra.item.renderedPeer.peerId) {
                    appendChat(extra.item, additional: UIChatAdditionalItem(item: extra, index: index))
                    index += 1
                }
            }
            if plan["groups"] {
                let groups = plan["archive"] ? [.init(id: .archive, topMessage: nil, items: [], unreadCount: 0)] : list.groupItems
                for (index, group) in groups.reversed().enumerated() {
                    let animated = !preview && animateGroupNextTransition.swap(nil) == group.id
                    mapped.append(.group(index, group, animated, hiddenItems.archive, state.controllerAppear, false, inputs.storyState))
                }
            }
            if plan["assistant"], let item = inputs.aiAssistant { mapped.append(.aiAssistant(item)) }
            if plan["chats"], !inputs.aiChats.isEmpty {
                for item in filterAIChatsForWindow(inputs.aiChats, list: list) {
                    mapped.append(.aiChat(item, appearMode: state.controllerAppear, hideContent: state.appear == .short))
                }
            }
            if plan["demo"] {
                for (index, chat) in HTMLDemoCatalog.chats.enumerated() { mapped.append(.htmlDemo(index, chat.id)) }
            }
            let freezeTime = inputs.appConfiguration.getGeneralValue("freeze_since_date", orElse: 0)
            let hiddenVisibility = HiddenChatsContext.context(for: context.account).current
            let bannerKind = selectChatListBanner(
                mode: mode, state: state, filter: filterData.filter, hasLater: update.list.hasLater,
                hasSuspicious: !inputs.suspiciousSession.isEmpty, hasCrashReport: inputs.crashReportCard != nil,
                suggestions: inputs.suggestions, hasMissingBalance: inputs.missingBalanceState.map { $0.balance.value > 0 && !$0.subscriptions.isEmpty } == true,
                hasBirthdays: !inputs.birthdays.isEmpty, hasMyBirthday: inputs.myBirthday != nil, freezeTime: freezeTime,
                systemUnsupported: false,
                hasFolderUpdates: folderUpdates != nil, hasAuctionBids: inputs.hasAuctionBids,
                isPrivateHidden: hiddenVisibility.isPrivate, hiddenAddHintDismissed: hiddenVisibility.addHintDismissed,
                shell: shell, empty: mapped.isEmpty, loading: update.list.isLoading, agents: showsOnlyAgents, simLimited: inputs.simLimited)
            switch shell.placeholder {
            case "empty": mapped.append(.empty(filterData.filter, mode, state.splitState, .init(state.forumPeer?.peer), hideContent: state.appear == .short))
            case "loading": mapped.append(.loading(filterData.filter))
            default: break
            }
            if let bannerKind {
                let banner: UIChatListEntry? = {
                    switch bannerKind {
                    case .hiddenChatsAdd: return .custom(ChatListBannerAction.hidden(context.account, shell.caption("hiddenChatsAdd")))
                    case .auction: return .auction
                    case .suspicious: return inputs.suspiciousSession.first.map(UIChatListEntry.suspicious)
                    case .crashReport: return inputs.crashReportCard.map { .custom(ChatListBannerAction.crash($0)) }
                    case .buyStars:
                        guard let balance = inputs.missingBalanceState else { return nil }
                        let labels = shell.caption("buyStars", [
                            "amount": .int(Int(balance.balance.value)),
                            "names": .list(balance.subscriptions.prefix(2).map { .string($0.peer._asPeer().compactDisplayTitle) })
                        ])
                        return .custom(ChatListBannerAction.balance(context, labels))
                    case let .customLink(index):
                        if case let .link(id, url, title, subtitle) = inputs.suggestions[index] {
                            return .custom(ChatListBannerAction.suggestion(context, id: id, url: url, title: title, subtitle: subtitle))
                        }
                        return nil
                    case .grace: return .grace(true)
                    case .setupBirthday: return .birthdays([])
                    case .birthdays: return .birthdays(inputs.birthdays)
                    case .simLimited:
                        let labels = shell.caption("simLimited")
                        return .custom(ChatListBannerAction(kind: .simLimited, text: labels.text("title"), info: labels.text("info"), open: {
                            LoomScreens.open("settings.sessions", context: context)
                        }))
                    case .frozen: return .custom(ChatListBannerAction.frozen(context, shell.caption("frozen")))
                    case .systemDeprecated: return .systemDeprecated(filterData.filter)
                    case .sharedFolderUpdated: return folderUpdates.map(UIChatListEntry.sharedFolderUpdated)
                    }
                }()
                if let banner { mapped.append(banner) }
            }
            mapped.append(.space)
            mapped.sort()
            let entries = mapped.map { AppearanceWrapperEntry(entry: $0, appearance: inputs.appearance) }
            return .single((value, entries, state))
        }
    }
}
