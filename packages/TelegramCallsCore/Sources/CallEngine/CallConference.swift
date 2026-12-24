import CCallEngine
import Foundation

public final class CallConference {
    public struct Member: Equatable {
        public let user, key: Int64
    }

    let id: CallEngineID

    public static func makeKey() -> (id: Int64, publicKey: Data)? {
        let key = call_engine_make_key()
        var bytes = [UInt8](repeating: 0, count: 32)
        guard key != 0, call_engine_public_key(key, &bytes, 32) == 32 else { return nil }
        return (key, Data(bytes))
    }

    public init(key: Int64, user: Int64) { id = call_engine_conference(key, user) }
    deinit { call_engine_close(id) }

    public var members: [Member] {
        var members: [CallEngineMember] = []
        while true {
            let count = call_engine_conference_members(id, &members, members.count)
            if count <= members.count { return members.prefix(count).map { Member(user: $0.user, key: $0.key) } }
            members = .init(repeating: .init(), count: count)
        }
    }

    public var emoji: Data? { make(.emoji) }
    public func takeOutgoing() -> [Data] { Array(sequence(state: ()) { [self] _ in make(.outgoing) }) }
    public func apply(_ block: Data, isBroadcast: Bool = false) -> Bool { call_engine_conference_apply(id, [UInt8](block), block.count, isBroadcast) }
    public func joinBlock(after previous: Data?) -> Data? { make(previous == nil ? .firstBlock : .joinBlock, previous ?? Data()) }
    public func removalBlock(for users: [Int64]) -> Data? { made(call_engine_conference_make_removal(id, users, users.count)) }
    public func encrypt(_ message: Data, channel: Int32, plainPrefix: Int = 0) -> Data? { made(call_engine_conference_encrypt(id, channel, [UInt8](message), message.count, max(0, plainPrefix))) }
    public func decrypt(_ message: Data, from user: Int64) -> Data? { made(call_engine_conference_decrypt(id, user, [UInt8](message), message.count)) }

    private func make(_ kind: CallEngineConferenceData, _ block: Data = Data()) -> Data? {
        made(call_engine_conference_make(id, kind, [UInt8](block), block.count))
    }

    private func made(_ count: Int) -> Data? {
        guard count > 0 else { return nil }
        var bytes = [UInt8](repeating: 0, count: count)
        return call_engine_copy_made(&bytes, count) == count ? Data(bytes) : nil
    }
}
