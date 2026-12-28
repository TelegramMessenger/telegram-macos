import AIAssistantUI
import TelegramCore

private var telegramUIDeclaredEncodables: Void = {
    engineDeclareEncodable(AIAssistantMediaResource.self, f: { AIAssistantMediaResource(decoder: $0) })
}()

func telegramUIDeclareEncodables() {
    let _ = telegramUIDeclaredEncodables
}
