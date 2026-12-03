import Cocoa
import SwiftSignalKit
import Postbox
import TelegramCore
import TGUIKit
import InAppSettings
import TelegramContext
import LoomCore
import LoomTelegram

private final class SettingsSearchShown<Context: AccountContextProtocol> {
    var items: [SettingsSearchableItem<Context>] = []
}

private func settingsSearchResults<Context: AccountContextProtocol>(context: Context, searchQuery: Signal<SearchState, NoError>, archivedStickerPacks: Signal<[ArchivedStickerPackItem]?, NoError>, privacySettings: Signal<AccountPrivacySettings?, NoError>) -> Signal<([SettingsSearchableItem<Context>], Bool), NoError> {
    let searchableItems = Promise<[SettingsSearchableItem<Context>]>()
    searchableItems.set(settingsSearchableItems(context: context, archivedStickerPacks: archivedStickerPacks, privacySettings: privacySettings))

    let previousRecentlySearchedItemOrder = Atomic<[SettingsSearchableItemId]>(value: [])
    let fixedRecentlySearchedItems = settingsSearchRecentItems(postbox: context.account.postbox)
        |> map { storedIds -> [SettingsSearchableItemId] in
            var seen = Set<SettingsSearchableItemId>()
            let recentIds = storedIds.map { $0 == .appearance(6) ? .appearance(7) : $0 }.filter { seen.insert($0).inserted }
            var result: [SettingsSearchableItemId] = []
            let _ = previousRecentlySearchedItemOrder.modify { current in
                var updated: [SettingsSearchableItemId] = []
                for id in current {
                    inner: for recentId in recentIds {
                        if recentId == id {
                            updated.append(id)
                            result.append(recentId)
                            break inner
                        }
                    }
                }
                for recentId in recentIds.reversed() {
                    if !updated.contains(recentId) {
                        updated.insert(recentId, at: 0)
                        result.insert(recentId, at: 0)
                    }
                }
                return updated
            }
            return result
    }

    return searchQuery |> mapToSignal { state in
        switch state.state {
        case .Focus:
            if !state.request.isEmpty {
                return combineLatest(searchableItems.get(), faqSearchableItems(context: context))
                    |> mapToSignal { searchableItems, faqSearchableItems -> Signal<([SettingsSearchableItem<Context>], Bool), NoError> in
                        let results = searchSettingsItems(items: searchableItems, query: state.request)
                        let faqResults = searchSettingsItems(items: faqSearchableItems, query: state.request)
                        let finalResults: [SettingsSearchableItem<Context>]
                        if faqResults.first?.id == .faq(1) {
                            finalResults = faqResults + results
                        } else {
                            finalResults = results + faqResults
                        }
                        return .single((finalResults, false))
                    }
            } else {
                return combineLatest(searchableItems.get(), fixedRecentlySearchedItems)
                    |> map { searchableItems, recentItems -> ([SettingsSearchableItem<Context>], Bool) in
                        let searchableItemsMap = searchableItems.reduce([SettingsSearchableItemId : SettingsSearchableItem<Context>]()) { (map, item) -> [SettingsSearchableItemId: SettingsSearchableItem<Context>] in
                            var map = map
                            map[item.id] = item
                            return map
                        }
                        var result: [SettingsSearchableItem<Context>] = []
                        for itemId in recentItems {
                            if let searchItem = searchableItemsMap[itemId] {
                                if case let .language(id) = searchItem.id, id > 0 {
                                } else {
                                    result.append(searchItem)
                                }
                            }
                        }
                        return (result, true)
                }
            }
        case .None:
            return .complete()
        }
    }
}

private let settingsSearchItemShape = LoomShape.builder(["desc", "icon", "id", "title"])

private extension SettingsSearchableItem {
    var loomId: String {
        return "\(id.index)"
    }

    var loomValue: Value {
        return settingsSearchItemShape.make(.string(breadcrumbs.joined(separator: " ")), .string("\(icon)"), .string(loomId), .string(title))
    }
}

func implementSettingsSearch<Context: AccountContextProtocol>(on libraries: LoomLibraries, context: Context, searchState: ValuePromise<SearchState>, privacySettings: Signal<AccountPrivacySettings?, NoError>) {
    let shown = SettingsSearchShown<Context>()

    libraries.implementSource("settingsSearch.results") { _, _, update in
        var animated = false
        let focused = searchState.get() |> map { $0.state == .Focus } |> distinctUntilChanged
        let results = focused |> mapToSignal { focused -> Signal<([SettingsSearchableItem<Context>], Bool)?, NoError> in
            guard focused else { return .single(nil) }
            let pipeline = settingsSearchResults(context: context, searchQuery: searchState.get(), archivedStickerPacks: .single(nil), privacySettings: privacySettings)
            return .single(nil) |> then(pipeline |> map { result -> ([SettingsSearchableItem<Context>], Bool)? in result })
        }
        let disposable = (results |> deliverOnMainQueue).start(next: { result in
            guard let (items, recent) = result else {
                shown.items = []
                animated = false
                update(.record(["items": .list([]), "recent": .bool(false), "animated": .bool(false)]))
                return
            }
            shown.items = items
            update(.record(["items": .list(items.map { $0.loomValue }), "recent": .bool(recent), "animated": .bool(animated)]))
            animated = true
        })
        return {
            disposable.dispose()
        }
    }
    libraries.implementAction("settingsSearch.open") { args, _ in
        guard let id = args.first?.text, let item = shown.items.first(where: { $0.loomId == id }) else {
            return
        }
        addRecentSettingsSearchItem(postbox: context.account.postbox, item: item.id)
        item.present(context, context.bindings.rootNavigation(), { presentation, controller in
            switch presentation {
            case .push:
                if let controller = controller {
                    context.bindings.rootNavigation().push(controller)
                }
            default:
                break
            }
        })
    }
    libraries.implementAction("settingsSearch.clearRecent") { _, _ in
        clearRecentSettingsSearchItems(postbox: context.account.postbox)
    }
}
