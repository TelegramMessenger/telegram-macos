import FeatureNavigation
import Foundation
import InAppSettings
import InputDataUI
import LocalAnimations
import LoomCore
import LoomTelegramAPI
import Postbox
import SwiftSignalKit
import TelegramContext
import TelegramCore
import TelegramEngineBackend
import TelegramTheme
import TelegramUtils

func movingFolder(in filters: [ChatListFilter], from: Int, to: Int, showsAllChats: Bool = true) -> [ChatListFilter] {
    let slots = filters.indices.filter { showsAllChats || !filters[$0].isAllChats }
    guard slots.indices.contains(from), slots.indices.contains(to) else { return filters }
    var shown = slots.map { filters[$0] }
    shown.insert(shown.remove(at: from), at: to)
    var copy = filters
    for (slot, filter) in zip(slots, shown) { copy[slot] = filter }
    return copy
}

final class FolderSettingsPage: LoomAppDataHost, LoomBoundLibrary {
    private let context: any AccountContextProtocol, environment: SidebarUIEnvironment, editor: FolderEditor?
    private var filters: [ChatListFilter] = [], featured: [ChatListFeaturedFilter] = []

    init?(_ arguments: LoomScreenArguments) {
        guard let context = arguments.context, let environment = arguments.native("environment", as: SidebarUIEnvironment.self) else { return nil }
        (self.context, self.environment) = (context, environment)
        editor = arguments.native("filter").map { FolderEditor(context, environment, filter: $0, isNew: arguments.native("isNew") ?? false) }
    }
    func bind(_ screen: inout LoomScreenConfiguration) { if editor?.isNew == true { screen.title = L.chatList.filterNewTitle } }
    func attach(_ screen: LoomScreenController) {
        _ = screen.hostObject("folders") { self }
        guard let editor else { return }
        editor.avatars = LoomPeerAvatars.make(account: context.account, fallback: screen.images)
        screen.images = editor.avatars
    }

    func observe(_ request: LoomReadRequest, call _: LoomCall, update: @escaping (Value) -> Void) -> () -> Void {
        guard request.operation == .foldersList else { return editor?.observe(update) ?? {} }
        let featuredKey = PreferencesKeys.chatListFiltersFeaturedState, engine = context.engine
        let counted = combineLatest(chatListFilterPreferences(engine: engine) |> distinctUntilChanged, visibleFolderPredicates(environment, account: context.account))
        |> mapToSignal { folders, predicate in
            engine.account.postbox.transaction { transaction in
                (folders.list.map { ($0, predicate($0).map(transaction.getChatCountMatchingPredicate) ?? 0) }, folders.sidebar)
            }
        }
        let suggested = engine.account.postbox.preferencesView(keys: [featuredKey]) |> map { $0.values[featuredKey]?.get(ChatListFiltersFeaturedState.self)?.filters ?? [] }
        let tags = engine.data.subscribe(TelegramEngine.EngineData.Item.ChatList.FiltersDisplayTags())
        return combineLatest(queue: .mainQueue(), appearanceSignal, counted, suggested, tags).start(next: { [weak self] _, counted, suggested, tags in
            guard let self else { return }
            let filters = counted.0.map(\.0), featured = suggested.filter { value in !filters.contains { $0.data == value.data } }
            (self.filters, self.featured) = (filters, featured)
            let isPremium = context.isPremium
            let rows: [Value] = counted.0.filter { isPremium || !$0.0.isAllChats }.map { filter, count in
                let icon = FolderIcon(filter)
                return ["id": .string(String(filter.sidebarId)), "icon": .string(icon.settingsImage), "iconWidth": .int(Int(sidebarFolderImage(icon.emoticon.iconName).size.width)),
                        "tagColor": .string(filter.data?.color.map { theme.colors.peerColors(Int($0.rawValue)).bottom.hexString } ?? ""),
                        "all": .bool(filter.isAllChats), "shared": .bool(filter.data?.isShared == true), "count": .int(count),
                        "title": .optionalString(filter.customTitle?.text), "entities": .list(filter.entities.compactMap(SidebarEmoji.init).map(sidebarLoomValue))]
            }
            update(["ready": true, "sidebar": .bool(counted.1), "showTags": .bool(tags), "filters": .list(rows),
                    "suggested": .list(featured.enumerated().map { ["index": .int($0), "title": .string($1.title.text), "text": .string($1.description)] })])
        }).dispose
    }

    func perform(_ request: LoomActionRequest, call: LoomCall) {
        func menu(_ action: SidebarMenuAction, _ id: String) {
            guard let filter = filters.first(where: { $0.sidebarId == Int32(id) }) else { return }
            performFilterMenuAction(action, filter: filter, context: context, environment: environment)
        }
        func update(_ change: @escaping ([ChatListFilter]) -> [ChatListFilter]) { _ = context.engine.peers.updateChatListFiltersInteractively(change).start() }
        switch request.fields {
        case .foldersOpen(let id): menu(.edit, id)
        case .foldersAddChats(let id): menu(.addChats, id)
        case .foldersShare(let id): menu(.share, id)
        case .foldersDeleteShared(let id): menu(.delete, id)
        case .foldersCreate:
            LoomScreens.open("settings.folders.folder", context: context, native: ["environment": environment, "filter": ChatListFilter.new(excludeIds: filters.map(\.sidebarId)), "isNew": true], presentation: .push)
        case .foldersLimitReached: AppActions.perform(.featureShowPremiumLimit, context, (.folders, nil))
        case .foldersAddRecommended(let index):
            guard featured.indices.contains(index) else { return }
            let picked = featured[index]
            update { $0 + [ChatListFilter.new(excludeIds: $0.map(\.sidebarId)).withUpdatedData(picked.data).withUpdatedTitle(picked.title)] }
        case .foldersMove(let from, let to):
            let isPremium = context.isPremium
            update { movingFolder(in: $0, from: from, to: to, showsAllChats: isPremium) }
        case .foldersSetSidebar(let on): _ = updateChatListFolderSettings(context.account.postbox) { $0.withUpdatedSidebar(on).withUpdatedSidebarInteracted(true) }.start()
        case .foldersSetTags(let on): context.engine.peers.updateChatListFiltersDisplayTags(isEnabled: on)
        case .foldersTagsPremium, .folderEditorShowFolderTagsPremium: environment.showFolderTagsPremium()
        case .foldersRemove(let id): update { $0.filter { $0.sidebarId != Int32(id) } }
        case .folderEditorOpenPeer(let id): if let id = Int64(id) { environment.openPeerInfo(PeerId(id)) }
        default: editor?.perform(request, call: call)
        }
    }
    func write(_: LoomWriteRequest, call: LoomCall) { editor?.save(call) ?? call.fail("cancelled") }
}
