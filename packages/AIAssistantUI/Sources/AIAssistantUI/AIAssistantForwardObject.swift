import Foundation
import SwiftSignalKit
import TelegramCore
import Postbox
import ChatModeTypes
import ChatHistoryModel
import TelegramContext
import InputView
import LocalAgent

struct AIAssistantForwardSending {
    let silent: Bool
    let atDate: Date?
    let paidStars: StarsAmount?

    init(_ attributes: [MessageAttribute]) {
        silent = attributes.contains { ($0 as? NotificationInfoMessageAttribute)?.flags.contains(.muted) == true }
        atDate = attributes.compactMap { $0 as? OutgoingScheduleInfoMessageAttribute }.first.map { Date(timeIntervalSince1970: TimeInterval($0.scheduleTime)) }
        paidStars = attributes.compactMap { $0 as? PaidStarsMessageAttribute }.first?.stars
    }
}

final class AIAssistantForwardObject: ShareObject {
    private let steps: [AIAssistantForwardStep]
    private let records: [AIAssistantRecord]
    private let files: [Int32: (URL, LocalAgentFile.Kind)]

    init(_ context: any AccountContextProtocol, records: [AIAssistantRecord], files: [Int32: (URL, LocalAgentFile.Kind)]) {
        self.records = records
        self.files = files
        self.steps = AIAssistantForwardPlan.steps(records, file: { files[$0.id] })
        super.init(context)
    }

    override var messagesCount: Int {
        return steps.count
    }

    override func perform(to peerIds: [PeerId], threadId: Int64?, comment: ChatTextInputState? = nil, sendPaidMessageStars: [PeerId: StarsAmount] = [:]) -> Signal<Never, String> {
        return AIAssistantForwardPlan.preparedSteps(records, files: files) |> deliverOnMainQueue |> castError(String.self) |> mapToSignal { [self] prepared -> Signal<Never, String> in
            guard let prepared else { return .fail("could not format the forwarded messages") }
            return self.perform(prepared, to: peerIds, threadId: threadId, comment: comment, sendPaidMessageStars: sendPaidMessageStars)
        }
    }

    private func perform(_ prepared: [AIAssistantForwardStep], to peerIds: [PeerId], threadId: Int64?, comment: ChatTextInputState?, sendPaidMessageStars: [PeerId: StarsAmount]) -> Signal<Never, String> {
        let comment = comment.flatMap { $0.inputText.isEmpty ? nil : $0 }
        let signals = peerIds.map { peerId -> Signal<Void, NoError> in
            let threadId = self.threadIds[peerId] ?? threadId
            var steps = prepared.map { (content: $0.content, replyTo: $0.replyTo.map { $0 + (comment == nil ? 0 : 1) }) }
            if let comment {
                steps.insert((.text(comment.inputText, comment.messageTextEntities()), nil), at: 0)
            }
            return self.send(steps, to: peerId, threadId: threadId, attributes: self.attributes(peerId, sendPaidMessageStars: sendPaidMessageStars[peerId]))
        }
        return combineLatest(signals) |> take(1) |> ignoreValues |> castError(String.self)
    }

    private func send(_ steps: [(content: AIAssistantForwardStep.Content, replyTo: Int?)], to peerId: PeerId, threadId: Int64?, attributes: [MessageAttribute]) -> Signal<Void, NoError> {
        let context = self.context
        let referenced = Set(steps.compactMap(\.replyTo))
        let repliesCanDeliver = AIAssistantForwardSending(attributes).atDate.map { $0 == scheduleWhenOnlineDate } ?? true
        var signal: Signal<[Int: MessageId], NoError> = .single([:])
        for (index, step) in steps.enumerated() {
            signal = signal |> mapToSignal { sent -> Signal<[Int: MessageId], NoError> in
                let replyTo = step.replyTo.flatMap { sent[$0] }
                return AIAssistantForwardObject.enqueue(step.content, context: context, peerId: peerId, threadId: threadId, replyTo: replyTo, attributes: attributes)
                |> mapToSignal { local -> Signal<[Int: MessageId], NoError> in
                    guard let local, repliesCanDeliver, referenced.contains(index) else {
                        return .single(sent)
                    }
                    return AIAssistantForwardObject.delivered(local, context: context) |> map { id in
                        var sent = sent
                        sent[index] = id
                        return sent
                    }
                }
            }
        }
        return signal |> map { _ in }
    }

    private static func enqueue(_ content: AIAssistantForwardStep.Content, context: any AccountContextProtocol, peerId: PeerId, threadId: Int64?, replyTo: MessageId?, attributes: [MessageAttribute]) -> Signal<MessageId?, NoError> {
        let reply = replyTo.map { EngineMessageReplySubject(messageId: $0, quote: nil, innerSubject: nil) }
        let message: EnqueueMessage
        switch content {
        case let .original(peer, namespace, id):
            message = .forward(source: MessageId(peerId: PeerId(peer), namespace: namespace, id: id), threadId: threadId, grouping: .none, attributes: attributes, correlationId: nil)
        case let .text(text, entities):
            message = .message(text: text, attributes: attributes + (entities.isEmpty ? [] : [TextEntitiesMessageAttribute(entities: entities)]), inlineStickers: [:], mediaReference: nil, threadId: threadId, replyToMessageId: reply, replyToStoryId: nil, localGroupingKey: nil, correlationId: nil, bubbleUpEmojiOrStickersets: [])
        case let .file(url, kind, caption, entities):
            return enqueueFile(context, peerId: peerId, path: url.path, kind: kind, caption: caption, entities: entities, threadId: threadId, replyTo: replyTo, attributes: attributes) |> map { $0.compactMap { $0 }.first }
        }
        return enqueueMessages(account: context.account, peerId: peerId, messages: [message]) |> map { $0.compactMap { $0 }.first }
    }

    static func enqueueFile(_ context: any AccountContextProtocol, peerId: PeerId, path: String, kind: LocalAgentFile.Kind, caption: String, entities: [MessageTextEntity], threadId: Int64?, replyTo: MessageId? = nil, attributes: [MessageAttribute] = []) -> Signal<[MessageId?], NoError> {
        let replyId = replyTo.map { EngineMessageReplySubject(messageId: $0, quote: nil, innerSubject: nil) } ?? threadId.flatMap { $0 > 1 ? EngineMessageReplySubject(messageId: makeThreadIdMessageId(peerId: peerId, threadId: $0), quote: nil, innerSubject: nil) : nil }
        if kind == .voice, let data = try? Data(contentsOf: URL(fileURLWithPath: path)) {
            let resource = LocalFileMediaResource(fileId: Int64.random(in: 1 ... Int64.max))
            context.engine.resources.storeResourceData(id: EngineMediaResource.Id(resource.id), data: data, synchronous: true)
            let file = TelegramMediaFile(fileId: MediaId(namespace: Namespaces.Media.LocalFile, id: resource.fileId), partialReference: nil, resource: resource, previewRepresentations: [], videoThumbnails: [], immediateThumbnailData: nil, mimeType: "audio/ogg", size: Int64(data.count), attributes: [.Audio(isVoice: true, duration: 0, title: nil, performer: nil, waveform: nil)], alternativeRepresentations: [])
            let messageAttributes = attributes + (entities.isEmpty ? [] : [TextEntitiesMessageAttribute(entities: entities)])
            let message = EnqueueMessage.message(text: caption, attributes: messageAttributes, inlineStickers: [:], mediaReference: .standalone(media: file), threadId: threadId, replyToMessageId: replyId, replyToStoryId: nil, localGroupingKey: nil, correlationId: nil, bubbleUpEmojiOrStickersets: [])
            return enqueueMessages(account: context.account, peerId: peerId, messages: [message])
        }
        let container = MediaSenderContainer(path: path, caption: caption, isFile: kind == .document || kind == .audio)
        let sending = AIAssistantForwardSending(attributes)
        return Sender.enqueue(media: [container], context: context, peerId: peerId, replyId: replyId, threadId: threadId, silent: sending.silent, atDate: sending.atDate, sendPaidMessageStars: sending.paidStars)
    }

    private static func delivered(_ local: MessageId, context: any AccountContextProtocol) -> Signal<MessageId?, NoError> {
        let postbox = context.account.postbox
        return postbox.transaction { $0.getMessage(local)?.globallyUniqueId } |> mapToSignal { unique -> Signal<MessageId?, NoError> in
            guard let unique else {
                return .single(nil)
            }
            let lookup = postbox.transaction { $0.messageIdForGloballyUniqueMessageId(peerId: local.peerId, id: unique) }
            let poll = (lookup |> then(.complete() |> delay(0.5, queue: Queue.concurrentDefaultQueue()))) |> restart
            return poll |> filter { $0?.namespace == Namespaces.Message.Cloud } |> take(1) |> timeout(60, queue: Queue.concurrentDefaultQueue(), alternate: .single(nil))
        }
    }
}
