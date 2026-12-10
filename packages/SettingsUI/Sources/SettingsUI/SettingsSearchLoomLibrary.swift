import SwiftSignalKit
import TelegramCore
import TGUIKit
import TelegramContext
import LoomCore
import LoomTelegram

private struct SettingsSearchSnapshot<Context: AccountContextProtocol> {
    let items: [SettingsSearchableItem<Context>]?
    var faq: [SettingsSearchableItem<Context>] = []
    var recentIds: [SettingsSearchableItemId]? = nil

    func item(for id: String) -> SettingsSearchableItem<Context>? {
        if let recentIds {
            guard let item = items?.last(where: { $0.loomId == id }), recentIds.contains(item.id) else { return nil }
            if case let .language(index) = item.id, index > 0 { return nil }
            return item
        }
        return items?.first { $0.loomId == id } ?? faq.last { $0.loomId == id }
    }
}

private final class SettingsSearchShown<Context: AccountContextProtocol> {
    var snapshot: SettingsSearchSnapshot<Context>?
}

private func settingsSearchResults<Context: AccountContextProtocol>(context: Context, searchQuery: Signal<SearchState, NoError>, archivedStickerPacks: Signal<[ArchivedStickerPackItem]?, NoError>, privacySettings: Signal<AccountPrivacySettings?, NoError>) -> Signal<SettingsSearchSnapshot<Context>, NoError> {
    let searchableItems = Promise<[SettingsSearchableItem<Context>]>()
    searchableItems.set(settingsSearchableItems(context: context, archivedStickerPacks: archivedStickerPacks, privacySettings: privacySettings))

    return searchQuery |> mapToSignal { state in
        guard state.state == .Focus else { return .complete() }
        if state.request.isEmpty {
            let catalog = .single(nil) |> then(searchableItems.get() |> map(Optional.some))
            return combineLatest(catalog, context.engine.settingsSearchRecentItems())
                |> map { items, ids in SettingsSearchSnapshot(items: items, recentIds: ids) }
        }
        return combineLatest(searchableItems.get(), faqSearchableItems(context: context))
            |> map { items, faq in
                SettingsSearchSnapshot(items: searchSettingsItems(items: items, query: state.request),
                                       faq: searchSettingsItems(items: faq, query: state.request))
            }
    }
}

private let settingsSearchItemShape = LoomShape.builder(["breadcrumbs", "icon", "id", "title"])

private extension SettingsSearchableItem {
    var loomId: String {
        String(id.index)
    }

    var loomValue: Value {
        settingsSearchItemShape.make(.list(breadcrumbs.map(Value.string)), .string("\(icon)"), .string(loomId), .string(title))
    }
}

func implementSettingsSearch<Context: AccountContextProtocol>(on libraries: LoomLibraries, context: Context, searchState: ValuePromise<SearchState>, privacySettings: Signal<AccountPrivacySettings?, NoError>) {
    let shown = SettingsSearchShown<Context>()

    libraries.implementSource("settingsSearch.results") { _, _, update in
        var sequence = 0
        let focused = searchState.get() |> map { $0.state == .Focus } |> distinctUntilChanged
        let results = focused |> mapToSignal { focused -> Signal<SettingsSearchSnapshot<Context>?, NoError> in
            guard focused else { return .single(nil) }
            let pipeline = settingsSearchResults(context: context, searchQuery: searchState.get(), archivedStickerPacks: .single(nil), privacySettings: privacySettings)
            return .single(nil) |> then(pipeline |> map(Optional.some))
        }
        let disposable = (results |> deliverOnMainQueue).start(next: { result in
            guard let result else {
                shown.snapshot = nil
                sequence = 0
                update(.null)
                return
            }
            if result.items != nil {
                shown.snapshot = result
                sequence += 1
            }
            update(.record([
                "items": result.items.map { .list($0.map(\.loomValue)) } ?? .null,
                "faq": .list(result.faq.map(\.loomValue)),
                "recentIds": result.recentIds.map { .list($0.map { .string(String($0.index)) }) } ?? .null,
                "sequence": .int(sequence),
            ]))
        })
        return {
            disposable.dispose()
        }
    }
    libraries.implementAction("settingsSearch.open") { args, _ in
        guard let id = args.first?.text, let item = shown.snapshot?.item(for: id) else {
            return
        }
        context.engine.addRecentSettingsSearchItem(item.id)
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
        context.engine.clearRecentSettingsSearchItems()
    }
}
