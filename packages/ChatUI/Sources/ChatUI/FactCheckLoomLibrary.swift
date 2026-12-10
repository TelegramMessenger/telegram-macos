import Cocoa
import Postbox
import TelegramCore
import InputView
import InputTextView
import TelegramContext
import InputDataUI
import LoomCore
import LoomTelegram

public enum FactCheckLoomLibrary {
    static func state(context: any AccountContextProtocol, message: Message) -> [String: Value] {
        let linkHost = AppActions.perform(.chatPanelsMeUrlHost, context)
        let lengthLimit = (context.appConfiguration.data?["factcheck_length_limit"] as? Double).map { Int(Int32($0)) }
        var state: [String: Value] = [
            "configuration": .record([
                "linkHost": linkHost.map(Value.string) ?? .null,
                "lengthLimit": lengthLimit.map(Value.int) ?? .null,
            ]),
        ]
        if let factCheck = message.factCheckAttribute, case let .Loaded(savedText, savedEntities, _) = factCheck.content {
            let text = Value.string(savedText)
            let entities = LoomRichText.records(savedEntities, associatedMedia: message.associatedMedia)
            state["originalText"] = text
            state["originalEntities"] = entities
            state["text"] = text
            state["entities"] = entities
        }
        return state
    }

    public static func make(context: any AccountContextProtocol, messageId: MessageId) -> LoomLibraries {
        let libraries = LoomLibraries([LoomTelegramLibraries.factCheck])
        libraries.implementAction("factCheck.save") { args, _ in
            guard let text = args.first?.asString, !text.isEmpty else { return }
            _ = context.engine.messages.editMessageFactCheck(messageId: messageId, text: text, entities: LoomRichText.messageEntities(text, args.count > 1 ? args[1] : nil)).startStandalone()
        }
        libraries.implementAction("factCheck.remove") { _, _ in
            _ = context.engine.messages.deleteMessageFactCheck(messageId: messageId).startStandalone()
        }
        return libraries
    }
}
