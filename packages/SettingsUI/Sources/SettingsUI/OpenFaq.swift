import Localization
import SwiftSignalKit
import InputDataUI
import Foundation; import LoomCore; import LoomUI; import PlatformServices
import TelegramContext
import TelegramUtils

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
    cachedFaqInstantPage(context: context) |> take(1) |> deliverOnMainQueue |> map { webPage in
        let url = localizedFaqUrl()
        if let webPage {
            AppActions.perform(.featureOpenInstantView, context, (url, webPage, extractAnchor(string: url).1))
        } else {
            LinkHooks.openExternalLink(url, false)
        }
    }
}
