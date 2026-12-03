import Cocoa
import InputDataUI
import Localization
import LoomCore
import TelegramContext
import TelegramTheme
import TGUIKit

enum StoryAlbumNamePrompt {
    struct Texts {
        let title: String
        let info: String
        let ok: String
        let placeholder: String
    }

    static let create = Texts(title: L.storyMedia.albumNewTitle, info: L.storyMedia.albumNewInfo, ok: L.storyMedia.albumNewOk, placeholder: L.storyMedia.albumNewPlaceholder)
    static let rename = Texts(title: L.storyMedia.albumUpdateTitle, info: L.storyMedia.albumUpdateInfo, ok: L.storyMedia.albumUpdateOk, placeholder: L.storyMedia.albumUpdatePlaceholder)

    static func state(_ texts: Texts, text: String, background: String) -> [String: Value] {
        [
            "bgColor": .string(background),
            "info": .string(texts.info),
            "ok": .string(texts.ok),
            "cancel": .string(L.modal.cancel),
            "placeholder": .string(texts.placeholder),
            "infoColor": .string(StoryMediaLoomLibrary.hex(theme.colors.darkGrayText)),
            "cancelColor": .string(StoryMediaLoomLibrary.hex(theme.colors.darkGrayText)),
            "name": .string(text),
        ]
    }

    static func controller(_ texts: Texts, text: String, environment: LoomUIEnvironment, account: AnyObject?, completion: @escaping (String) -> Void) -> ModalViewController? {
        let monochrome = theme.colors.parent.isMonochrome
        let background = monochrome ? (theme.colors.isDark ? "surface" : "card") : "background"
        return LoomScreens.make(
            .bundled(id: "stories.media.albumname", bundle: .module),
            environment: environment,
            account: account,
            title: texts.title,
            state: state(texts, text: text, background: background),
            meta: [
                "width": .double(280),
                "height": .double(300),
                "header": .bool(true),
                "closeButton": .bool(false),
                "border": .bool(monochrome),
                "modalBackground": .string(background),
            ],
            onResult: { value in
                guard let name = value.asString, !name.isEmpty else { return }
                completion(name)
            }
        ) as? ModalViewController
    }
}
