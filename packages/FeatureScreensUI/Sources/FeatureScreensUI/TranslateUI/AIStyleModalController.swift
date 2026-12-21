import AppAnalytics
import LoomCore
import TelegramContext
import TelegramCore
import InputDataUI

extension FeatureLoomScreens {
    static func styleEditor(_ environment: LoomUIEnvironment, _ args: LoomScreenArguments) -> LoomScreenConfiguration? {
        guard let context = args.context else { return nil }
        let editing: TelegramComposeAIMessageMode.CloudStyle? = args.native("style")
        let origin = TranslateAnalytics.capture(context, inherited: args.native("analyticsContext"))
        var state: [String: Value] = ["isEditing": .bool(editing != nil)]
        if case let .custom(custom)? = editing?.content {
            state["styleId"] = .string(String(custom.id))
            state["accessHash"] = .string(String(custom.accessHash))
            state["name"] = .string(custom.title)
            state["instructions"] = .string(custom.prompt ?? "")
            state["displayAuthor"] = .bool(custom.authorId != nil)
            state["fileId"] = .string(custom.emojiFileId.map(String.init) ?? "")
        }
        return LoomScreenConfiguration(state: state, modal: origin.makeFeatureModal)
    }
}
