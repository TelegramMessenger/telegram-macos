import AccountTestSupport
import Foundation
import NetworkPrimitives
import SwiftSignalKit
import TelegramCore

final class UpdatesServer: OfflineServer {
    private enum Wire {
        static let getDifference = int(432207715), differenceEmpty = int(1567990072), updateShortMessage = int(826001400), updateShort = int(2027216577), updateDeleteMessages = int(-1576161051), updateEditMessage = int(-469536605), updateReadMessagesContents = int(-131960447), message = int(-117332866), updateReadChannelDiscussionInbox = int(-693004986), peerUser = int(1498486562)
        static let messageReactions = int(171155211), reactionCount = int(-1546531968), messagePeerReaction = int(-1938180548), reactionEmoji = int(455247544), vector = int(481674261), silent: Int32 = 1 << 13

        static func int(_ value: Int32) -> Data { Data((0 ..< 4).map { UInt8(truncatingIfNeeded: value >> (8 * $0)) }) }
        static func string(_ text: String) -> Data {
            let bytes = [UInt8(text.utf8.count)] + Array(text.utf8)
            return Data(bytes + [UInt8](repeating: 0, count: (4 - bytes.count % 4) % 4))
        }
        static func id(_ peer: EnginePeer.Id) -> Data { [0, 32].map { int(Int32(truncatingIfNeeded: peer.id._internalGetInt64Value() >> $0)) }.reduce(Data(), +) }
    }

    private let sinks = Atomic<[NetworkEngineUpdateSink]>(value: []), lastPts = Atomic<Int32>(value: 1)

    override func addUpdateSink(_ sink: NetworkEngineUpdateSink) { _ = sinks.modify { $0 + [sink] } }

    override func add(_ request: NetworkEngineRequest) -> Disposable {
        guard request.payload.prefix(4) == Wire.getDifference else { return EmptyDisposable }
        Queue.concurrentDefaultQueue().async {
            let result = request.parse(Wire.differenceEmpty + Wire.int(1) + Wire.int(1))!
            request.completed(.success(NetworkEngineResponse(result: result, info: NetworkEngineResponseInfo(timestamp: 0, networkType: 0, duration: 0))))
        }
        return EmptyDisposable
    }

    func send(_ text: String, from user: EnginePeer.Id, id: Int32, silent: Bool = false) {
        let pts = lastPts.modify { $0 + 1 }, now = Int32(Date().timeIntervalSince1970)
        let head = Wire.updateShortMessage + Wire.int(silent ? Wire.silent : 0) + Wire.int(id) + Wire.id(user)
        receive([pts, 1, now].map(Wire.int).reduce(head + Wire.string(text), +))
    }

    func delete(_ ids: [Int32]) { update(Wire.updateDeleteMessages, ids) }

    func readContents(_ ids: [Int32]) { update(Wire.updateReadMessagesContents + Wire.int(0), ids) }

    func react(_ emoji: String, to id: EngineMessage.Id, isUnseen: Bool = true) {
        let one = Wire.vector + Wire.int(1), now = Wire.int(Int32(Date().timeIntervalSince1970)), reaction = Wire.reactionEmoji + Wire.string(emoji), user = Wire.peerUser + Wire.id(id.peerId)
        let count = Wire.messageReactions + Wire.int(1 << 1) + one + Wire.reactionCount + Wire.int(0) + reaction + Wire.int(1)
        let recent = one + Wire.messagePeerReaction + Wire.int(isUnseen ? 1 << 1 : 0) + user + now + reaction
        let message = [1 << 1 | 1 << 20, 0, id.id].map(Wire.int).reduce(Wire.message, +) + user + now + Wire.string("Question")
        update(Wire.updateEditMessage + message + count + recent)
    }

    func readTopic(_ id: Int32, in chat: EnginePeer.Id, upTo max: Int32) {
        let read = Wire.updateReadChannelDiscussionInbox + Wire.int(0) + Wire.id(chat) + Wire.int(id) + Wire.int(max)
        receive(Wire.updateShort + read + Wire.int(Int32(Date().timeIntervalSince1970)))
    }

    private func update(_ body: Data, _ ids: [Int32]? = nil) {
        let count = Int32(ids?.count ?? 1), pts = lastPts.modify { $0 + count }, listed = ids.map { ([count] + $0).map(Wire.int).reduce(Wire.vector, +) } ?? Data()
        receive([pts, count, Int32(Date().timeIntervalSince1970)].map(Wire.int).reduce(Wire.updateShort + body + listed, +))
    }

    private func receive(_ data: Data) {
        let update = Serialization().parseMessage(data)!
        sinks.with { $0 }.forEach { $0.networkSessionDidReceive(message: update) }
    }
}
