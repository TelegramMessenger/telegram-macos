import Foundation
import InputDataUI
import LoomCore
import Postbox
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
        if name == "newsHome.unreadCounts" { return NewsViewedStore.active?.unreadCounts(args) ?? .list([]) }
        return .null
    }

    public static func settingsBinding(call: LoomCall) -> (observeView: (@escaping (Int) -> Void) -> () -> Void, setView: (Int) -> Void, setArchive: (Bool) -> Void, setFolders: ([Int32]) -> Void, restoreChannel: (Int64) -> Void)? {
        guard let model: NewsFeedModel = call.ownerScreen?.hostObject("news.settings") ?? call.ownerScreen?.pageHost?.screen.hostObject("news.settings") else { return nil }
        return (
            observeView: { update in ((model.statePromise.get() |> map { $0.hasReader ? $0.readerMode.rawValue : $0.displayMode.rawValue } |> distinctUntilChanged) |> deliverOnMainQueue).start(next: update).dispose },
            setView: { if let v = NewsDisplayMode(rawValue: $0) { model.changeDisplayMode(v) } },
            setArchive: { model.saveSources(EngineFeedSourcesSettings(excludeArchive: !$0, filterIds: model.feedSettings?.filterIds)) },
            setFolders: { model.saveSources(EngineFeedSourcesSettings(excludeArchive: model.feedSettings?.excludeArchive ?? false, filterIds: $0)) },
            restoreChannel: { model.hideChannel(PeerId($0), hidden: false) }
        )
    }

    public static func feedBinding(call: LoomCall) -> (observe: (String, [Value], LoomCall, @escaping (Value) -> Void) -> (() -> Void)?, perform: (String, [Value], LoomCall) -> Bool, receiveSearch: (String, [EngineFeedEntry]?, [MessageId: Message], [PeerId: Peer], Int) -> Value?, joinTarget: (Int) -> (peerId: Int64, title: String)?)? {
        guard let host: NewsFeedHost = call.ownerScreen?.hostObject("news.feed") ?? call.ownerScreen?.pageHost?.screen.hostObject("news.feed") else { return nil }
        return (host.observe, host.perform, host.receiveSearch, host.joinTarget)
    }

    public static func register() {
        for id in ["news.settings", "news.settings.hidden"] {
            LoomScreenRegistry.registerScreen(id, bundle: .module, requiresAccount: true) { _, arguments in
                guard let model = arguments.native("model", as: NewsFeedModel.self) else { return nil }
                return LoomScreenConfiguration(configure: { _ = (($0 as? LoomScreenModal)?.screen ?? $0 as? LoomScreenController)?.hostObject("news.settings") { model } })
            }
        }
        LoomScreenRegistry.register("news.settings.folders", bundle: .module)
        LoomScreenRegistry.register("news.settings.interests", bundle: .module)
        LoomScreenRegistry.registerScreen("news.settings.language", bundle: .module, requiresAccount: true) { _, _ in LoomScreenConfiguration() }
    }
}

extension NewsFeedModel {
    func saveSources(_ sources: EngineFeedSourcesSettings) {
        _ = (context.engine.feed.saveAddedSources(sources) |> deliverOnMainQueue).startStandalone(next: { [weak self] _ in
            self?.addedFeed?.reload()
        }, error: { [weak self] _ in
            if let self { LoomAppUI.toast(L.unscoped.unknownError, for: self.context.window) }
        })
    }

    func startSettings() {
        actionsDisposable.add((feedService.feedSettings() |> deliverOnMainQueue).startStrict(next: { [weak self] in self?.applySettings($0) }))
        feedService.refreshFeedSettings()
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
        if index != currentPage { feedService.setSelectedTab(openAdded: index == 1) }
    }

    private func requestForYouTranslations(_ request: NewsTranslationRequest) {
        let language = request.language
        var ids: [MessageId] = []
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
            _ = (self.feedService.translatePosts(ids: ids, toLanguage: language) |> deliverOnMainQueue).startStandalone(completed: { [weak self] in
                self?.updateState { if $0.forYouTranslateTo == language { $0.translating.subtract(ids) } }
            })
        }
    }

    func hideChannel(_ id: PeerId, hidden: Bool) {
        forYouFeed?.setChannelPostsHidden(peerId: id, hidden: hidden)
        updateState { state in
            if hidden { state.hiddenForYouChannels.insert(id) } else { state.hiddenForYouChannels.remove(id) }
        }
    }

    func hideFromForYou(_ post: NewsPost) {
        let peerId = post.peer.id
        hideChannel(peerId, hidden: true)
        _ = (feedService.setChannelHidden(peerId: peerId, hidden: true) |> deliverOnMainQueue).startStandalone(error: { [weak self] error in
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
