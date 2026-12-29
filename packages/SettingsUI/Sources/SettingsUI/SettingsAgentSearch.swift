import Foundation
import TelegramCore
import LoomCore
import SwiftSignalKit
import TelegramContext
import InputDataUI
import LoomUI
import TelegramTheme

public struct SettingsAgentItem: Equatable {
    public let id: Int64
    public let title: String
    public let path: [String]
}

public enum SettingsAgentSearch {
    static func catalog<Context: AccountContextProtocol>(context: Context, data: SettingsRootData<Context>, recent: Bool, features: Value) -> Signal<Value, NoError> {
        let entries = settingsSearchableItems(context: context, features: features)
        let menu = recent ? Signal<[SettingsSearchableItem<Context>]?, NoError>.single(nil) |> then(entries |> map(Optional.some)) : entries |> map(Optional.some)
        let faq: Signal<[SettingsSearchableItem<Context>], NoError> = .single([]) |> then(recent && LoomSkinHost.token("accountInfoLayout", screen: "settings.root") != 1 ? .complete() : faqSearchableItems(context: context))
        let history: Signal<[SettingsSearchableItemId]?, NoError> = recent ? context.engine.settingsSearchRecentItems() |> map(Optional.some) : .single(nil)
        return combineLatest(menu, faq, history) |> deliverOnMainQueue |> map { items, questions, ids in
            if let items { data.catalog = items + questions }
            return ["items": items.map { .list($0.map(\.value)) } ?? .null,
                    "faq": .list(questions.map(\.value)), "recentIds": ids.map { .list($0.map { .string(String($0.index)) }) } ?? .null]
        }
    }

    static func openResult<Context: AccountContextProtocol>(context: Context, data: SettingsRootData<Context>, id: Int64, index: Int?, call: LoomCall) {
        guard let position = index ?? data.catalog.firstIndex(where: { $0.id.index == id }), data.catalog.indices.contains(position) else { return call.reply() }
        let item = data.catalog[position]
        guard item.id.index == id else { return call.reply() }
        context.engine.addRecentSettingsSearchItem(item.id)
        if let load = item.load {
            call.waiveTimeout()
            let request = (load(context) |> deliverOnMainQueue).start(next: { call.reply($0) }, completed: { call.reply() })
            call.onCancel { request.dispose() }
            data.searchRequest.set(ActionDisposable { request.dispose(); call.reply() })
            return
        }
        item.open(context, context.bindings.rootNavigation()) { presentSettingsSearchController($0, context: context) }
        call.reply()
    }

    public static func search<Context: AccountContextProtocol>(context: Context, query: String, limit: Int = 15) -> Signal<[SettingsAgentItem], NoError> {
        return settingsSearchableItems(context: context)
            |> take(1)
            |> map { items in
                let found = Array(searchSettingsItems(items: items, query: query).filter { opensScreen($0.id) }.prefix(limit))
                return zip(found, settingsSearchDisplayTexts(found)).map { SettingsAgentItem(id: $0.id.index, title: $1.title, path: $1.breadcrumbs) }
            }
    }

    static func opensScreen(_ id: SettingsSearchableItemId) -> Bool {
        switch id {
        case .profile(4), .profile(5):
            return false
        case let .language(index):
            return index == 0
        default:
            return true
        }
    }

    public static func open<Context: AccountContextProtocol>(context: Context, id: Int64) -> Signal<Bool, NoError> {
        return settingsSearchableItems(context: context)
            |> take(1)
            |> deliverOnMainQueue
            |> map { items in
                guard let item = items.first(where: { $0.id.index == id }), opensScreen(item.id) else {
                    return false
                }
                if let load = item.load {
                    _ = load(context).start()
                } else {
                    item.open(context, context.bindings.rootNavigation()) { presentSettingsSearchController($0, context: context) }
                }
                return true
            }
    }
}

func presentSettingsSearchController(_ controller: LoomScreenHost, context: any AccountContextProtocol) {
    _ = LoomScreens.present(controller, presentation: .automatic, push: { context.bindings.rootNavigation().push($0) }, show: { LoomScreens.present($0, for: context.window) })
}
