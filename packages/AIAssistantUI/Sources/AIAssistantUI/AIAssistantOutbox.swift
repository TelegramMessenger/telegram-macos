import Foundation
import LocalAgent

typealias AIAssistantOutbox = AssistantOutbox<AIAssistantHistory>

extension AIAssistantHistory: AssistantQueueStore {}
extension AIAssistantRecord: AssistantQueueRecord, AssistantFailureRecord {}
extension AIAssistantRecord.Delivery: AssistantQueueDelivery {}
extension AIAssistantRecord.Delivery.NativeQueue: AssistantQueueOffer {}
extension AIAssistantRecord.Delivery.Change: AssistantQueueChange {}
extension LocalAgentTurnInfo: AssistantQueueTurn {}
extension LocalAgentTurnFailure: AssistantFailure {}

extension AssistantOutbox where Store == AIAssistantHistory {
    func enqueue(_ items: [(text: String, file: AIAssistantRecord.ComposerFile?)], typed: String?, plan: Bool, replyTo: Int32?, quote: AIAssistantRecord.Quote?, composerRevision: UUID? = nil) -> [AIAssistantRecord] {
        enqueue(items, typed: typed, plan: plan) { text, delivery, isFirst in
            history.append(outgoing: true, text: text, replyTo: isFirst ? replyTo : nil, quote: isFirst ? quote : nil, composerRevision: composerRevision, delivery: delivery)
        }
    }
}
