import Foundation
import LocalAgent

enum AIAssistantLoopWidget {
    struct Card {
        let id: Int
        let ended: Bool
        let object: [String: Any]
    }

    static func isLoop(_ html: String) -> Bool {
        return html == self.html
    }

    static func card(_ record: AIAssistantRecord) -> Card? {
        guard let widget = record.widget, isLoop(widget.html), let data = widget.data?.data(using: .utf8), let object = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any], let id = (object["id"] as? NSNumber)?.intValue else {
            return nil
        }
        return Card(id: id, ended: object["ended"] as? Bool == true, object: object)
    }

    static func widget(_ loop: LocalAgentLoop) -> AIAssistantRecord.Widget {
        return AIAssistantRecord.Widget(html: html, width: 0, height: 0, data: AIAssistantWidgetData.sortedJSON(loop.cardData))
    }
}
