import Postbox
import AIAssistantUI

private var telegramUIDeclaredEncodables: Void = {
    declareEncodable(AIAssistantMediaResource.self, f: { AIAssistantMediaResource(decoder: $0) })
}()

func telegramUIDeclareEncodables() {
    let _ = telegramUIDeclaredEncodables
}
