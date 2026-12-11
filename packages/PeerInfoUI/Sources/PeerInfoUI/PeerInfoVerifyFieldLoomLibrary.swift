import Foundation
import AlertsUI
import InputTextView
import LoomCore
import TelegramContext
import TelegramCore

enum PeerInfoVerifyFieldLoomLibrary {
    static let fieldId: AnyHashable = "botVerificationDescription"

    final class Draft {
        private(set) var isSet = false
        private(set) var text = ""
        private(set) var entities: [MessageTextEntity] = []

        func apply(_ text: String, _ entities: Value) {
            isSet = true
            self.text = text
            self.entities = LoomRichText.messageEntities(text, entities)
        }
    }

    static func field(context: any AccountContextProtocol, limit: Int32, draft: Draft) -> ModalAlertData.Field {
        return ModalAlertData.Field(id: fieldId, context: context, placeholder: "", placeholderKey: "BotVerification.Verify.Placeholder", limit: Int(limit), emoji: true, transforms: false, update: draft.apply)
    }

    static func update(draft: Draft) -> UpdateCustomVerificationValue {
        let description = draft.text
        let entities = draft.entities
        return .enabled(description: description.isEmpty ? nil : description, descriptionEntities: description.isEmpty || entities.isEmpty ? nil : entities)
    }
}
