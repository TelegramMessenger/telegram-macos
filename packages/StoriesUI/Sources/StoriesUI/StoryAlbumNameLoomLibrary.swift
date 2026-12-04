import Cocoa
import InputDataUI
import Localization
import LoomCore
import TelegramContext
import TelegramTheme
import TGUIKit

enum StoryAlbumNamePrompt {
    case create
    case rename

    var title: String {
        self == .rename ? L.storyMedia.albumUpdateTitle : L.storyMedia.albumNewTitle
    }

    static func state(_ prompt: Self, text: String, background: String) -> [String: Value] {
        [
            "bgColor": .string(background),
            "renaming": .bool(prompt == .rename),
            "infoColor": .string(StoryMediaLoomLibrary.hex(theme.colors.darkGrayText)),
            "cancelColor": .string(StoryMediaLoomLibrary.hex(theme.colors.darkGrayText)),
            "name": .string(text),
        ]
    }

    static func controller(_ prompt: Self, text: String, environment: LoomUIEnvironment, account: AnyObject?, completion: @escaping (String) -> Void) -> ModalViewController? {
        let monochrome = theme.colors.parent.isMonochrome
        let background = monochrome ? (theme.colors.isDark ? "surface" : "card") : "background"
        return LoomScreens.make(
            .bundled(id: "stories.media.albumname", bundle: .module),
            environment: environment,
            account: account,
            title: prompt.title,
            state: state(prompt, text: text, background: background),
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
