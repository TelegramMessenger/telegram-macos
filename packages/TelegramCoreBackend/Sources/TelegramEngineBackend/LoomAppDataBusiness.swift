import Foundation
import LoomCore
import LoomTelegramAPI
import Postbox
import SwiftSignalKit
import TelegramCore

extension LoomAppDataAccountBackend {
    func business(_ read: LoomAppDataRead) -> AppDataSignal? {
        let me = engine.account.peerId, engine = engine
        func updates<T, E>(_ keep: @autoclosure @escaping () -> Signal<T, E>, _ values: @autoclosure @escaping () -> AppValueSignal) -> AppDataSignal {
            Signal { subscriber in
                let work = keep().start(), list = values().start(next: { subscriber.putNext(LoomAppDataUpdate($0)) })
                return ActionDisposable { [work, list] in [work, list].forEach { $0.dispose() } }
            }
        }
        switch read {
        case .businessHours: return engine.data.subscribe(EngineItem.Peer.BusinessHours(id: me)) |> map { LoomAppDataUpdate(LoomAppDataBusinessRecords.hours($0)) }
            |> distinctUntilChanged(isEqual: { $0.value == $1.value })
        case .businessLocation: return engine.data.subscribe(EngineItem.Peer.BusinessLocation(id: me)) |> map { LoomAppDataUpdate(LoomAppDataBusinessRecords.location($0)) }
            |> distinctUntilChanged(isEqual: { $0.value == $1.value })
        case .timezones: return updates(engine.accountData.keepCachedTimeZoneListUpdated(), engine.accountData.cachedTimeZoneList()
                |> filter { $0 != nil } |> map { .list(($0?.items ?? []).map(LoomAppDataBusinessRecords.timezone)) })
        case .businessIntro:
            return engine.data.subscribe(EngineItem.Peer.BusinessIntro(id: me)) |> map { [name = hooks.stickerName] cached in
                let intro: TelegramBusinessIntro? = if case let .known(value) = cached { value } else { nil }
                let files = intro?.stickerFile.map { [$0] } ?? []
                return LoomAppDataUpdate(.record(["enabled": .bool(intro != nil), "title": .string(intro?.title ?? ""), "text": .string(intro?.text ?? ""),
                    "sticker": .string(intro?.stickerFile.map(name) ?? ""),
                ]), native: files)
            }
        case .quickReplies:
            let preview = hooks.messagePreview
            return updates(engine.accountData.keepShortcutMessageListUpdated(), engine.accountData.shortcutMessageList(onlyRemote: false) |> map { list in
                .list(list.items.map { item in
                    ["id": .optionalInt(item.id), "shortcut": .string(item.shortcut), "preview": preview(item.topMessage._asMessage()), "total": .int(item.totalCount)]
                })
            })
        case .businessLinks:
            let entities = hooks.linkEntities
            return updates(engine.accountData.refreshBusinessChatLinks(), engine.data.subscribe(EngineItem.Peer.BusinessChatLinks(id: me))
                |> map { .list(($0?.links ?? []).map { link in
                    ["link": .string(link.url), "name": .string(link.title ?? ""), "text": .string(link.message),
                     "entities": entities(link.message, link.entities), "clicks": .integer(link.viewCount)]
                }) })
        case .greetingSticker:
            let name = hooks.stickerName
            return engine.stickers.randomGreetingSticker()
            |> map { item in LoomAppDataUpdate(item.map { .string(name($0.file)) } ?? "", native: item.map { [$0.file] } ?? []) }
        default: return nil
        }
    }
    func performBusiness(_ requestAction: LoomActionRequest, _ call: LoomCall) {
        switch requestAction.fields {
        case .renameQuickReply(let inputId, let inputName):
            guard let id = Int32(exactly: inputId) else { return }
            engine.accountData.editMessageShortcut(id: id, shortcut: inputName)
        case .deleteQuickReplies(let inputIds): engine.accountData.deleteMessageShortcuts(ids: inputIds.compactMap(Int32.init(exactly:)))
        case .reorderQuickReplies(let inputIds):
            engine.accountData.reorderMessageShortcuts(ids: inputIds.compactMap(Int32.init(exactly:)), completion: {})
        case .renameBusinessLink(let inputUrl, let inputName):
            let url = inputUrl, name = inputName, engine = engine
            _ = (engine.data.get(EngineItem.Peer.BusinessChatLinks(id: engine.account.peerId)) |> castError(AddBusinessChatLinkError.self)
            |> mapToSignal { result -> Signal<TelegramBusinessChatLinks.Link, AddBusinessChatLinkError> in
                guard let link = result?.links.first(where: { $0.url == url }) else { return .complete() }
                return engine.accountData.editBusinessChatLink(url: url, message: link.message, entities: link.entities, title: name.isEmpty ? nil : name)
            }).startStandalone()
        case .deleteBusinessLink(let inputUrl): _ = engine.accountData.deleteBusinessChatLink(url: inputUrl).startStandalone()
        case .setBusinessHours(let inputSchedule): _ = engine.accountData.updateAccountBusinessHours(businessHours: LoomAppDataBusinessRecords.hours((inputSchedule.map(Value.record) ?? .null))).startStandalone()
        case .setBusinessLocation(let address, let inputLat, let inputLon):
            let coordinates = inputLat.flatMap { lat in inputLon.map { TelegramBusinessLocation.Coordinates(latitude: lat, longitude: $0) } }
            _ = engine.accountData.updateAccountBusinessLocation(businessLocation: address.isEmpty ? nil : TelegramBusinessLocation(address: address, coordinates: coordinates)).startStandalone()
        case .setBusinessIntro(let inputTitle, let inputText, let inputSticker):
            let title = inputTitle, text = inputText, sticker = inputSticker.isEmpty ? nil : hooks.stickerFile(inputSticker, call)
            guard inputSticker.isEmpty || sticker != nil else { return }
            let intro = title.isEmpty && text.isEmpty && sticker == nil ? nil : TelegramBusinessIntro(title: title, text: text, stickerFile: sticker)
            _ = engine.accountData.updateBusinessIntro(intro: intro).startStandalone()
        default: return
        }
    }
    func createBusinessLink(_ call: LoomCall) {
        complete(call, engine.accountData.createBusinessChatLink(message: "", entities: [], title: nil), value: { .string($0.url) }, error: { error in
            if case .tooManyLinks = error { return "limit" }
            return "failed"
        })
    }
}

enum LoomAppDataBusinessRecords {
    static func hours(_ hours: TelegramBusinessHours?) -> Value {
        ["enabled": .bool(hours != nil), "timezone": .string(hours?.timezoneId ?? ""),
            "intervals": .list((hours?.weeklyTimeIntervals ?? []).map { .list([.int($0.startMinute), .int($0.endMinute)]) })]
    }
    static func hours(_ value: Value) -> TelegramBusinessHours? {
        guard case let .record(fields) = value, let timezone = fields["timezone"]?.asString, case let .list(items)? = fields["intervals"] else { return nil }
        return TelegramBusinessHours(timezoneId: timezone, weeklyTimeIntervals: items.compactMap { item in
            guard case let .list(pair) = item, pair.count == 2, let start = pair[0].asInt, let end = pair[1].asInt else { return nil }
            return .init(startMinute: start, endMinute: end)
        })
    }
    static func location(_ location: TelegramBusinessLocation?) -> Value {
        ["enabled": .bool(location != nil), "address": .string(location?.address ?? ""), "lat": location?.coordinates.map { .double($0.latitude) } ?? .null,
            "lon": location?.coordinates.map { .double($0.longitude) } ?? .null]
    }
    static func timezone(_ item: TimeZoneList.Item) -> Value { .record(["id": .string(item.id), "title": .string(item.title), "offset": .integer(item.utcOffset)]) }

}
