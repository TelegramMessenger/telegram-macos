import Foundation
import LoomCore
import Postbox
import SwiftSignalKit
import TelegramCore

struct ClientSendTime: Equatable {
    static let now = ClientSendTime(), silent = ClientSendTime(isSilent: true), online = ClientSendTime(time: scheduleWhenOnlineTimestamp)

    var isSilent = false
    var time: Int32?
    var period: Int32?

    init(isSilent: Bool = false, time: Int32? = nil, period: Int32? = nil) { (self.isSilent, self.time, self.period) = (isSilent, time, period) }

    init?(_ answer: Value) {
        guard let fields = answer.fields else { return nil }
        let last = Double(scheduleWhenOnlineTimestamp), date = fields["online"]?.isTruthy == true ? last : fields["date"]?.asDouble.map { $0 < last ? $0 : 0 } ?? 0
        guard date > 0 else { return nil }
        self.init(time: Int32(date), period: fields["period"]?.asInt.flatMap(Int32.init(exactly:)))
    }

    var attributes: [MessageAttribute] {
        (isSilent ? [NotificationInfoMessageAttribute(flags: .muted)] : []) + (time.map { [OutgoingScheduleInfoMessageAttribute(scheduleTime: $0, repeatPeriod: period)] } ?? [])
    }

    func silenced(_ isSilent: Bool) -> ClientSendTime { ClientSendTime(isSilent: isSilent, time: time, period: period) }
}

protocol ClientSchedule: AnyObject {
    func sendNow(_ id: MessageId) -> Signal<Never, ClientFailure>
    func move(_ id: MessageId, to time: Int32, period: Int32?) -> Signal<Never, ClientFailure>
}

final class ClientEngineSchedule: ClientSchedule {
    private let engine: TelegramEngine

    init(_ engine: TelegramEngine) { self.engine = engine }

    func sendNow(_ id: MessageId) -> Signal<Never, ClientFailure> { engine.messages.sendScheduledMessageNowInteractively(messageId: id) |> castError(ClientFailure.self) }

    func move(_ id: MessageId, to time: Int32, period: Int32?) -> Signal<Never, ClientFailure> {
        engine.data.get(TelegramEngine.EngineData.Item.Messages.Message(id: id)) |> castError(ClientFailure.self) |> mapToSignal { [engine] found in
            guard let message = found?._asMessage() else { return .fail(.text("UnknownError")) }
            return Self.edit(message, engine, OutgoingScheduleInfoMessageAttribute(scheduleTime: time, repeatPeriod: period))
        }
    }

    private static func edit(_ message: Message, _ engine: TelegramEngine, _ schedule: OutgoingScheduleInfoMessageAttribute) -> Signal<Never, ClientFailure> {
        let attributes = message.attributes
        return engine.messages.requestEditMessage(messageId: message.id, text: message.text, media: .keep, entities: message.textEntitiesAttribute, richText: nil, inlineStickers: message.associatedMedia,
                                                  webpagePreviewAttribute: attributes.compactMap { $0 as? WebpagePreviewMessageAttribute }.first, invertMediaAttribute: attributes.compactMap { $0 as? InvertMediaMessageAttribute }.first,
                                                  disableUrlPreview: !message.media.contains { $0 is TelegramMediaWebpage }, scheduleInfoAttribute: schedule)
            |> mapError { _ in .text("UnknownError") } |> ignoreValues
    }
}

final class ClientSampleSchedule: ClientSchedule {
    private let postbox: Postbox

    init(_ postbox: Postbox) { self.postbox = postbox }

    func sendNow(_ id: MessageId) -> Signal<Never, ClientFailure> {
        change(id) { transaction, message in
            transaction.deleteMessages([id], forEachMedia: nil)
            let last = transaction.getTopPeerMessageId(peerId: id.peerId, namespace: Namespaces.Message.Cloud)?.id ?? 0
            let sent = MessageId(peerId: id.peerId, namespace: Namespaces.Message.Cloud, id: last + 1)
            _ = transaction.addMessages([message.stored(as: sent, at: Int32(Date().timeIntervalSince1970), message.attributes.filter { !($0 is OutgoingScheduleInfoMessageAttribute) })], location: .UpperHistoryBlock)
        }
    }

    func move(_ id: MessageId, to time: Int32, period: Int32?) -> Signal<Never, ClientFailure> {
        change(id) { transaction, message in
            let attributes = message.attributes.filter { !($0 is OutgoingScheduleInfoMessageAttribute) } + [OutgoingScheduleInfoMessageAttribute(scheduleTime: time, repeatPeriod: period)]
            transaction.updateMessage(message.id) { _ in .update(message.stored(as: message.id, at: time, attributes)) }
        }
    }

    private func change(_ id: MessageId, _ body: @escaping (Transaction, Message) -> Void) -> Signal<Never, ClientFailure> {
        postbox.transaction { transaction in if let message = transaction.getMessage(id) { body(transaction, message) } } |> castError(ClientFailure.self) |> ignoreValues
    }
}

extension ClientSample {
    static let planned: [(hours: Int32, text: String)] = [(20, "Happy birthday! See you at seven"), (44, "Did the parcel arrive?")]

    static func plan(_ transaction: Transaction, now: Int32, own: PeerId) {
        let peer = people[0].peer.id
        _ = transaction.addMessages(planned.enumerated().map { index, line in
            StoreMessage(id: MessageId(peerId: peer, namespace: Namespaces.Message.ScheduledCloud, id: Int32(index + 1)), customStableId: nil, globallyUniqueId: nil, groupingKey: nil, threadId: nil, timestamp: now + line.hours * 3600,
                         flags: [], tags: [], globalTags: [], localTags: [], forwardInfo: nil, authorId: own, text: line.text, attributes: [], media: [])
        }, location: .Random)
    }
}

private extension Message {
    func stored(as id: MessageId, at time: Int32, _ attributes: [MessageAttribute]) -> StoreMessage {
        StoreMessage(id: id, customStableId: nil, globallyUniqueId: nil, groupingKey: groupingKey, threadId: threadId, timestamp: time, flags: StoreMessageFlags(flags), tags: tags, globalTags: globalTags, localTags: localTags,
                     forwardInfo: forwardInfo.map(StoreMessageForwardInfo.init), authorId: author?.id, text: text, attributes: attributes, media: media)
    }
}

extension ClientPages {
    func schedule(_ id: PeerId, isSeen: Bool, at time: Int32? = nil, period: Int32? = nil, _ done: @escaping (ClientSendTime) -> Void) {
        let start = time.flatMap { $0 == scheduleWhenOnlineTimestamp ? nil : Value.int(Int($0)) } ?? .null
        let state: [String: Value] = ["mode": "schedule", "peerId": .string(String(id.toInt64())), "start": start, "period": period.map { .int(Int($0)) } ?? .null]
        let made = make("app.date_picker", state) { [weak self] libraries in
            libraries.implementAction("ui.pickDay") { arguments, call in
                self?.pickDay(arguments.count > 2 ? arguments[2].asDouble : nil) { call.send(arguments.first?.asString ?? "", [$0]) }
            }
            libraries.implementAction("ui.menu") { arguments, call in
                self?.choose(arguments.count > 1 ? arguments[1].asList ?? [] : []) { call.send(arguments.first?.asString ?? "", [$0]) }
            }
            libraries.implementAction("navigate.premium") { _, _ in self?.unavailable() }
        }
        guard let made else { return }
        show(made, title: labels.text("ScheduleController.Title"), size: CGSize(width: 330, height: isSeen ? 270 : 240)) { if let time = ClientSendTime($0) { done(time) } }
    }

    private func pickDay(_ day: Double?, _ done: @escaping (Value) -> Void) {
        let now = Date().timeIntervalSince1970
        guard let made = make("calendar.picker", ["initialDate": .double(day ?? now), "now": .double(now), "onlyFuture": true], background: "card") else { return }
        show(made, title: labels.text("VoiceOver.Common.Date"), size: CGSize(width: 300, height: 350), isAbove: true) { if $0.asDouble != nil { done($0) } }
    }
}
