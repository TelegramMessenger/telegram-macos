import Foundation
import InputDataUI
import LoomCore
import LoomTelegramAPI
import NewsRules
import SwiftSignalKit
import TelegramCore
import TelegramEngineBackend
import OnDeviceSpeech

extension NewsPost {
    var translationVisit: (from: String, to: String)? {
        guard let to = translateTo, !to.isEmpty,
              translating || message.attributes.contains(where: { ($0 as? TranslationMessageAttribute)?.toLang == to && ($0 as? TranslationMessageAttribute)?.text.isEmpty == false }),
              let from = Translate.detectLanguage(for: message.text), !newsLanguagesMatch(from, to) else { return nil }
        return (from, to)
    }
}

public enum NewsLoomScreens {
    public static func pure(_ name: String, args: [Value]) -> Value {
        if name == "newsList.menu" { return args.first?.asInt.map(NewsHomeFeeds.liveMenu) ?? .list([]) }
        if name == "newsHome.unreadCounts" { return newsUnreadCounts(args) }
        return .null
    }

}

final class NewsSettingsPage: LoomBoundLibrary, LoomPageBackend {
    private weak var model: NewsFeedModel?

    init?(_ arguments: LoomScreenArguments) {
        model = arguments.native["model"] as? NewsFeedModel
    }

    private func feedModel(_ call: LoomCall) -> NewsFeedModel? {
        model ?? call.ownerScreen?.pageHost?.screen.host(NewsSettingsPage.self)?.model
    }

    func observe(_ request: LoomReadRequest, _ call: LoomCall, _ backend: LoomAppDataAccountBackend, _ emit: @escaping (LoomAppDataUpdate) -> Void) -> (() -> Void)? {
        let values: AppDataSignal
        switch request.fields {
        case .newsView:
            guard let model = feedModel(call) else { return nil }
            values = model.statePromise.get() |> map { $0.hasReader ? $0.readerMode.rawValue : $0.displayMode.rawValue } |> distinctUntilChanged |> map { LoomAppDataUpdate(.int($0)) }
        case .newsSettings:
            values = backend.engine.feed.settings() |> map { value in
                let s = value ?? .default
                return LoomAppDataUpdate(LoomAppData.newsSettings(excludeArchive: s.excludeArchive, filterIds: s.filterIds, openAdded: s.openAdded, forYouTranslateToLanguage: s.forYouTranslateToLanguage, forYouDoNotTranslateLanguages: s.forYouDoNotTranslateLanguages))
            }
        case .newsInterests:
            values = backend.engine.feed.interestCategories() |> map { value in
                guard let c = value else { return LoomAppDataUpdate(.null) }
                let cats = c.categories.map { LoomAppData.newsInterest(id: $0.id, title: $0.title, emoji: $0.emoji, emojiFileId: $0.emojiFileId) }
                return LoomAppDataUpdate(LoomAppData.newsInterests(categories: cats, selectedIds: c.selectedIds))
            }
        case .newsHiddenChannels(let req):
            guard let attempt = req["attempt"]?.asInt else { return nil }
            let query = req["query"]?.asString ?? ""
            let offset = req["offset"]?.asString ?? ""
            values = combineLatest(backend.engine.feed.hiddenChannels(query: query.isEmpty ? nil : query, offset: offset, limit: 50), backend.visibility) |> map { page, visibility in
                guard let page else { return LoomAppDataUpdate(LoomAppData.newsHiddenChannels(attempt: attempt, items: [], nextOffset: nil, count: 0, failed: true)) }
                let visible = page.items.filter { visibility.isVisible($0.peer.id) }
                let items = visible.map { LoomAppData.newsHiddenChannel(peerId: $0.peer.id.toInt64(), title: LoomTelegramReadHooks.peerDisplayTitle($0.peer._asPeer()), avatar: $0.peer.id.avatarName, username: $0.peer.addressName ?? "") }
                return LoomAppDataUpdate(LoomAppData.newsHiddenChannels(attempt: attempt, items: items, nextOffset: page.nextOffset, count: page.count, failed: false), native: visible.map { $0.peer._asPeer() })
            }
        default: return nil
        }
        return (values |> deliverOnMainQueue).start(next: emit).dispose
    }

    func perform(_ request: LoomActionRequest, _ call: LoomCall, _: LoomAppDataAccountBackend) -> Bool {
        guard case let .setNewsView(mode) = request.fields, let model = feedModel(call) else { return false }
        if let mode = NewsDisplayMode(rawValue: mode) { model.changeDisplayMode(mode) }
        return true
    }

    func write(_ request: LoomWriteRequest, _ call: LoomCall, _ backend: LoomAppDataAccountBackend) -> Bool {
        switch request.fields {
        case .refreshNewsInterests:
            backend.complete(call, backend.engine.feed.refreshInterestCategories())
        case let .setNewsTranslation(language, exceptions):
            backend.deliver(call, backend.engine.feed.setForYouTranslation(toLanguage: language, doNotTranslateLanguages: exceptions.compactMap(\.asString)))
        case let .setNewsInterests(ids):
            backend.deliver(call, backend.engine.feed.setInterestCategories(ids: ids.map(Int32.init(clamping:))))
        case let .setNewsArchive(include):
            guard let model = feedModel(call) else { return false }
            model.saveSources(EngineFeedSourcesSettings(excludeArchive: !include, filterIds: model.feedSettings?.filterIds), call)
        case let .setNewsFolders(ids):
            guard let model = feedModel(call) else { return false }
            model.saveSources(EngineFeedSourcesSettings(excludeArchive: model.feedSettings?.excludeArchive ?? false, filterIds: ids.map(Int32.init(clamping:))), call)
        case let .setNewsChannelHidden(raw, hidden):
            guard let model = feedModel(call) else { return false }
            call.waiveTimeout()
            let peerId = EnginePeer.Id(Int64(raw))
            _ = (model.context.engine.feed.setChannelHidden(peerId: peerId, hidden: hidden) |> deliverOnMainQueue).startStandalone(error: { error in
                call.fail(.string(error == .hiddenChannelsLimit ? "limit" : "failed"))
            }, completed: { [weak model] in
                if !hidden { model?.hideChannel(peerId, hidden: false) }
                call.reply()
            })
        default: return false
        }
        return true
    }
}

extension NewsFeedModel {
    fileprivate func saveSources(_ sources: EngineFeedSourcesSettings, _ call: LoomCall) {
        call.waiveTimeout()
        _ = (context.engine.feed.saveAddedSources(sources) |> deliverOnMainQueue).startStandalone(next: { [weak self] _ in
            self?.addedFeed?.reload()
            call.reply()
        }, error: { _ in call.fail("failed") })
    }

    func startSettings() {
        actionsDisposable.add((context.engine.feed.settings() |> deliverOnMainQueue).startStrict(next: { [weak self] in self?.applySettings($0) }))
        _ = context.engine.feed.refreshSettings().startStandalone()
        actionsDisposable.add((statePromise.get()
        |> map { [weak self] state -> NewsTranslationRequest? in
            guard let settings = self?.feedSettings, let language = state.forYouTranslateTo, let feed = state.forYou else { return nil }
            return NewsTranslationRequest(settings: settings, language: language, items: feed.items)
        }
        |> deliverOn(translationQueue)).startStrict(next: { [weak self] request in
            if let request { self?.requestForYouTranslations(request) }
        }))
    }

    private func applySettings(_ settings: EngineFeedSettings?) {
        feedSettings = settings
        let language = settings?.forYouTranslateToLanguage
        if stateValue.with(\.forYouTranslateTo) != language {
            translationQueue.async { [weak self] in self?.requestedTranslations.removeAll() }
            updateState { $0.forYouTranslateTo = language; $0.translating.removeAll() }
        }
        resolveStartTab()
    }

    func resolveStartTab() {
        guard let settings = feedSettings, !startTabResolved, let onStartTab else { return }
        startTabResolved = true
        if settings.openAdded, currentPage == 0 { onStartTab(1) }
    }

    func noteUserSelectedTab(_ index: Int) {
        startTabResolved = true
        if index != currentPage { _ = context.engine.feed.setSelectedTab(openAdded: index == 1).startStandalone() }
    }

    private func requestForYouTranslations(_ request: NewsTranslationRequest) {
        let language = request.language
        var ids: [EngineMessage.Id] = []
        for item in request.items {
            guard case let .post(post) = item, !post.message.text.isEmpty, requestedTranslations[post.message.id] != language else { continue }
            requestedTranslations[post.message.id] = language
            if post.message.attributes.contains(where: { ($0 as? TranslationMessageAttribute)?.toLang == language }) { continue }
            if newsShouldTranslateForYouPost(request.settings, sourceLanguage: Translate.detectLanguage(for: post.message.text)) {
                ids.append(post.message.id)
            }
        }
        guard !ids.isEmpty else { return }
        DispatchQueue.main.async { [weak self, ids] in
            guard let self, self.stateValue.with(\.forYouTranslateTo) == language else { return }
            self.updateState { $0.translating.formUnion(ids) }
            _ = (self.context.engine.feed.translatePosts(ids: ids, toLanguage: language) |> deliverOnMainQueue).startStandalone(completed: { [weak self] in
                self?.updateState { if $0.forYouTranslateTo == language { $0.translating.subtract(ids) } }
            })
        }
    }

    func hideChannel(_ id: EnginePeer.Id, hidden: Bool) {
        forYouFeed?.setChannelPostsHidden(peerId: id, hidden: hidden)
        updateState { state in
            if hidden { state.hiddenForYouChannels.insert(id) } else { state.hiddenForYouChannels.remove(id) }
        }
    }

    func hideFromForYou(_ post: NewsPost) {
        let peerId = post.peer.id
        hideChannel(peerId, hidden: true)
        _ = (context.engine.feed.setChannelHidden(peerId: peerId, hidden: true) |> deliverOnMainQueue).startStandalone(error: { [weak self] error in
            self?.hideChannel(peerId, hidden: false)
            if error == .hiddenChannelsLimit, let window = self?.context.window {
                LoomAppUI.toast(L.news.settingsHideLimit, for: window)
            }
        })
    }
}

struct NewsTranslationRequest {
    let settings: EngineFeedSettings
    let language: String
    let items: [NewsFeedItem]
}

func newsShouldTranslateForYouPost(_ settings: EngineFeedSettings, sourceLanguage: String?) -> Bool {
    guard let targetLanguage = settings.forYouTranslateToLanguage, !targetLanguage.isEmpty else { return false }
    guard let sourceLanguage, !sourceLanguage.isEmpty else { return true }
    return !newsLanguagesMatch(sourceLanguage, targetLanguage) && !settings.forYouDoNotTranslateLanguages.contains { newsLanguagesMatch(sourceLanguage, $0) }
}

private func newsLanguageKey(_ code: String) -> (base: String, script: String?) {
    let subtags = code.lowercased().replacingOccurrences(of: "_", with: "-").split(separator: "-").map(String.init)
    guard let base = subtags.first else { return ("", nil) }
    guard base == "zh" else { return (base, nil) }
    let rest = subtags.dropFirst()
    if rest.contains("hant") || rest.contains(where: { ["tw", "hk", "mo"].contains($0) }) { return (base, "hant") }
    if rest.contains("hans") || rest.contains(where: { ["cn", "sg"].contains($0) }) { return (base, "hans") }
    return (base, nil)
}

private func newsLanguagesMatch(_ lhs: String, _ rhs: String) -> Bool {
    let l = newsLanguageKey(lhs)
    let r = newsLanguageKey(rhs)
    guard l.base == r.base else { return false }
    guard let ls = l.script, let rs = r.script else { return true }
    return ls == rs
}

private func newsUnreadCounts(_ args: [Value]) -> Value {
    guard let store = NewsViewedStore.active, let runs = args.first?.asList else { return .list([]) }
    return .list(runs.map { run in
        guard let pair = run.asList, pair.count == 2, let identities = pair[1].asList else { return .int(-1) }
        return .int(store.unreadCount(identities.compactMap(\.asString)))
    })
}
