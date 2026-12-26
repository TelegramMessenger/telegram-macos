import Foundation
import InAppSettings
import LoomCore
import LoomTelegramAPI
import Postbox
import SwiftSignalKit
import TelegramCore

extension LoomAppDataAccountBackend {
    func newsSettingsRead(_ requestRead: LoomReadRequest) -> AppDataSignal? {
        switch requestRead.fields {
        case .newsSettings:
            return engine.feed.settings() |> map { value in
                let s = value ?? .default
                return LoomAppDataUpdate(LoomAppData.newsSettings(excludeArchive: s.excludeArchive, filterIds: s.filterIds, openAdded: s.openAdded, forYouTranslateToLanguage: s.forYouTranslateToLanguage, forYouDoNotTranslateLanguages: s.forYouDoNotTranslateLanguages))
            }
        case .newsInterests:
            return engine.feed.interestCategories() |> map { value in
                guard let c = value else { return LoomAppDataUpdate(.null) }
                let cats = c.categories.map { LoomAppData.newsInterest(id: $0.id, title: $0.title, emoji: $0.emoji, emojiFileId: $0.emojiFileId) }
                return LoomAppDataUpdate(LoomAppData.newsInterests(categories: cats, selectedIds: c.selectedIds))
            }
        case .newsHiddenChannels(let request):
            guard let attempt = request["attempt"]?.asInt else { return nil }
            let query = request["query"]?.asString ?? "", offset = request["offset"]?.asString ?? ""
            return combineLatest(engine.feed.hiddenChannels(query: query.isEmpty ? nil : query, offset: offset, limit: 50), hooks.visibility) |> map { page, visibility in
                guard let page else { return LoomAppDataUpdate(LoomAppData.newsHiddenChannels(attempt: attempt, items: [], nextOffset: nil, count: 0, failed: true)) }
                let visible = page.items.filter { visibility.isVisible($0.peer.id) }
                let items = visible.map { LoomAppData.newsHiddenChannel(peerId: $0.peer.id.toInt64(), title: LoomTelegramReadHooks.current.peerDisplayTitle($0.peer._asPeer()), avatar: $0.peer.id.avatarName, username: $0.peer.addressName ?? "") }
                return LoomAppDataUpdate(LoomAppData.newsHiddenChannels(attempt: attempt, items: items, nextOffset: page.nextOffset, count: page.count, failed: false), native: visible.map { $0.peer._asPeer() })
            }
        default: return nil
        }
    }

    func refreshNewsInterests(_ call: LoomCall) { complete(call, engine.feed.refreshInterestCategories()) }
}
