import Foundation
import InputDataUI
import LoomCore
import LoomTelegramAPI
import NewsRules
import SwiftSignalKit
import TelegramCore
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

extension NewsFeedModel: LoomScreenLibrary, LoomAppDataHost {
    func observe(_ request: LoomReadRequest, call _: LoomCall, update: @escaping (Value) -> Void) -> () -> Void {
        guard case .newsView = request.fields else { return {} }
        let mode = statePromise.get() |> map { $0.hasReader ? $0.readerMode.rawValue : $0.displayMode.rawValue } |> distinctUntilChanged |> deliverOnMainQueue
        return mode.start(next: { update(.int($0)) }).dispose
    }

    func perform(_ request: LoomActionRequest, call: LoomCall) {
        switch request.fields {
        case let .setNewsView(mode): if let mode = NewsDisplayMode(rawValue: mode) { changeDisplayMode(mode) }
        default: break
        }
    }

    func write(_ request: LoomWriteRequest, call: LoomCall) {
        call.waiveTimeout()
        switch request.fields {
        case let .setNewsArchive(include): saveSources(EngineFeedSourcesSettings(excludeArchive: !include, filterIds: feedSettings?.filterIds), call)
        case let .setNewsFolders(ids): saveSources(EngineFeedSourcesSettings(excludeArchive: feedSettings?.excludeArchive ?? false, filterIds: ids.map(Int32.init(clamping:))), call)
        case let .setNewsChannelHidden(raw, hidden):
            let peerId = EnginePeer.Id(Int64(raw))
            _ = (context.engine.feed.setChannelHidden(peerId: peerId, hidden: hidden) |> deliverOnMainQueue).startStandalone(error: { error in
                call.fail(.string(error == .hiddenChannelsLimit ? "limit" : "failed"))
            }, completed: { [weak self] in
                if !hidden { self?.hideChannel(peerId, hidden: false) }
                call.reply()
            })
        default: call.fail("unsupported")
        }
    }
}

extension NewsFeedModel {
    private func saveSources(_ sources: EngineFeedSourcesSettings, _ call: LoomCall) {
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
