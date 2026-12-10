import Postbox
import TelegramMediaResources
import AIAssistantUI

private var telegramUIDeclaredEncodables: Void = {
    declareEncodable(AIAssistantMediaResource.self, f: { AIAssistantMediaResource(decoder: $0) })
    registerTelegramMediaResources()
}()

public func telegramUIDeclareEncodables() {
    let _ = telegramUIDeclaredEncodables
}
