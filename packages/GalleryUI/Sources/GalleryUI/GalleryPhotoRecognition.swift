import GalleryRecognition
import InputDataUI
import OnDeviceSpeech
import SwiftSignalKit
import TelegramContext
import TelegramCore
import TelegramTheme

func galleryTranslationAvailability(for text: String, context: any AccountContextProtocol) -> (language: String?, isAllowed: Bool) {
    let language = Translate.detectLanguage(for: text)
    let excluded = context.sharedContext.baseSettings.doNotTranslate.union([appAppearance.languageCode]).map(Translate.canonicalLanguageCode)
    return (language, language.map { !excluded.contains(Translate.canonicalLanguageCode($0)) } ?? true)
}

extension GalleryRecognition {
    convenience init?(_ item: MGalleryItem, isProtected: Bool? = nil) {
        let protected = isProtected ?? item.entry.isProtected(cachedData: item.cachedPeerData)
        guard let item = item as? MGalleryPhotoItem, !protected,
              let environment = (item.context as? LoomUIContextProviding)?.loomUI else { return nil }
        let mediaId = item.entry.mediaId
        self.init(environment: environment, postbox: item.context.account.postbox, photo: item.image.get() |> map { ($0.image, $0.recognitionCacheId(for: mediaId)) },
                  magnify: item.magnify.get(), isVisible: item.appearValue, loaded: item.path.get() |> map { _ in },
                  allowsTranslation: { galleryTranslationAvailability(for: $0, context: item.context).isAllowed },
                  translate: { item.context.engine.messages.translate(text: $0, toLang: $1, entities: $2) |> deliverOnMainQueue |> `catch` { error in
                      LoomAppUI.toast(error == .limitExceeded ? L.login.floodWait : L.unscoped.unknownError, for: item.context.window)
                      return .fail(error) } })
    }
}
