import Cocoa
import AlertsUI
import TGUIKit
import Postbox
import SwiftSignalKit
import TelegramCore
import Translate

extension NewsFeedModel {
    func startSettings() {
        settingsDisposable.set((feedService.feedSettings() |> deliverOnMainQueue).startStrict(next: { [weak self] settings in
            self?.applySettings(settings)
        }))
        feedService.refreshFeedSettings()
        translationDisposable.set((statePromise.get()
        |> map { [weak self] state -> NewsTranslationRequest? in
            guard let settings = self?.feedSettings, let language = state.forYouTranslateTo, let feed = state.forYou else { return nil }
            return NewsTranslationRequest(settings: settings, language: language, items: feed.items)
        }
        |> deliverOn(translationQueue)).startStrict(next: { [weak self] request in
            if let request {
                self?.requestForYouTranslations(request)
            }
        }))
    }

    private func applySettings(_ settings: EngineFeedSettings?) {
        feedSettings = settings
        let language = settings.flatMap { $0.forYouTranslateToLanguage }
        if stateValue.with({ $0.forYouTranslateTo }) != language {
            translationQueue.async { [weak self] in
                self?.requestedTranslations.removeAll()
            }
            updateState { current in
                var state = current
                state.forYouTranslateTo = language
                return state
            }
        }
        resolveStartTab()
    }

    func resolveStartTab() {
        guard let settings = feedSettings, !startTabResolved, let onStartTab else { return }
        startTabResolved = true
        if settings.openAdded, currentPage == 0 {
            onStartTab(1)
        }
    }

    func noteUserSelectedTab(_ index: Int) {
        startTabResolved = true
        guard index != currentPage else { return }
        feedService.setSelectedTab(openAdded: index == 1)
    }

    private func requestForYouTranslations(_ request: NewsTranslationRequest) {
        let settings = request.settings
        let language = request.language
        var ids: [MessageId] = []
        for item in request.items {
            guard case let .post(post) = item, !post.message.text.isEmpty, requestedTranslations[post.message.id] != language else { continue }
            requestedTranslations[post.message.id] = language
            if post.message.attributes.contains(where: { ($0 as? TranslationMessageAttribute)?.toLang == language }) { continue }
            guard newsShouldTranslateForYouPost(settings, sourceLanguage: Translate.detectLanguage(for: post.message.text)) else { continue }
            ids.append(post.message.id)
        }
        if !ids.isEmpty {
            feedService.translatePosts(ids: ids, toLanguage: language)
        }
    }

    func hideFromForYou(_ post: NewsPost) {
        let peerId = post.peer.id
        forYouFeed?.removeChannel(peerId)
        _ = (feedService.setChannelHidden(peerId: peerId, hidden: true) |> deliverOnMainQueue).startStandalone(error: { [weak self] error in
            self?.forYouFeed?.restoreChannel(peerId)
            if error == .hiddenChannelsLimit, let window = self?.context.window {
                showModalText(for: window, text: L.news.settingsHideLimit)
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
    guard let targetLanguage = settings.forYouTranslateToLanguage, !targetLanguage.isEmpty else {
        return false
    }
    guard let sourceLanguage, !sourceLanguage.isEmpty else {
        return true
    }
    if newsLanguagesMatch(sourceLanguage, targetLanguage) {
        return false
    }
    return !settings.forYouDoNotTranslateLanguages.contains(where: { newsLanguagesMatch(sourceLanguage, $0) })
}

private func newsLanguageKey(_ code: String) -> (base: String, script: String?) {
    let subtags = code.lowercased().replacingOccurrences(of: "_", with: "-").split(separator: "-").map(String.init)
    guard let base = subtags.first else {
        return ("", nil)
    }
    guard base == "zh" else {
        return (base, nil)
    }
    let rest = subtags.dropFirst()
    if rest.contains("hant") {
        return (base, "hant")
    }
    if rest.contains("hans") {
        return (base, "hans")
    }
    if rest.contains(where: { ["tw", "hk", "mo"].contains($0) }) {
        return (base, "hant")
    }
    if rest.contains(where: { ["cn", "sg"].contains($0) }) {
        return (base, "hans")
    }
    return (base, nil)
}

private func newsLanguagesMatch(_ lhs: String, _ rhs: String) -> Bool {
    let lhsKey = newsLanguageKey(lhs)
    let rhsKey = newsLanguageKey(rhs)
    guard lhsKey.base == rhsKey.base else {
        return false
    }
    guard let lhsScript = lhsKey.script, let rhsScript = rhsKey.script else {
        return true
    }
    return lhsScript == rhsScript
}
