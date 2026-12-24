import Localization
import SwiftSignalKit
import InputDataUI
import Foundation; import LoomCore; import LoomUI; import PlatformServices
import TelegramContext

private let localizedFaqLanguages: Set<String> = ["ar", "de", "es", "fa", "fr", "he", "id", "it", "kk", "ko", "ms", "nl", "pl", "pt-br", "tr", "uk"]

func localizedFaqUrl() -> String {
    let language = appCurrentLanguage.languageCode
    if localizedFaqLanguages.contains(language) {
        return "https://telegram.org/faq/" + language
    } else {
        return "https://telegram.org/faq#general-questions"
    }
}

public func openFaq(context: any AccountContextProtocol) {
    _ = pendingToast(resolveFaq(context: context), for: context.window).start()
}

public func resolveFaq(context: any AccountContextProtocol) -> Signal<Void, NoError> {
    cachedFaqInstantPage(context: context) |> take(1) |> deliverOnMainQueue |> map { resolvedUrl in
        if case let .instantView(link, webPage, anchor) = resolvedUrl.settingsSearchInAppLink {
            AppActions.perform(.settingsOpenInstantView, context, (link, webPage, anchor))
        } else {
            SettingsHooks.shared.executeInAppLink(resolvedUrl)
        }
    }
}
