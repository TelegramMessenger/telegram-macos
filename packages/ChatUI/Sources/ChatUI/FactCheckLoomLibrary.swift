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
        var text = ""
        var entities: Value = .list([])
        if let factCheck = message.factCheckAttribute, case let .Loaded(savedText, savedEntities, _) = factCheck.content {
            text = savedText
            entities = LoomRichText.records(savedEntities, associatedMedia: message.associatedMedia)
        }
        return [
            "originalText": .string(text),
            "originalEntities": entities,
            "text": .string(text),
            "entities": entities,
            "linkHosts": .list([.string(AppActions.perform(.chatPanelsMeUrlHost, context) ?? "")]),
            "limit": .int(Int(context.appConfiguration.getGeneralValue("factcheck_length_limit", orElse: 1024))),
        ]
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
