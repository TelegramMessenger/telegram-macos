import CallEngine
import Foundation
import TelegramCore

public func makeCallKeyPair() -> TelegramKeyPair? {
    CallConference.makeKey().flatMap { key in TelegramPublicKey(data: key.publicKey).map { TelegramKeyPair(id: key.id, publicKey: $0) } }
}

extension CallConference: ConferenceCallE2EContextState {
    public func getEmojiState() -> Data? { emoji }
    public func getParticipantIds() -> [Int64] { members.map(\.user) }
    public func getParticipants() -> [ConferenceCallE2EContext.BlockchainParticipant] { members.map { .init(userId: $0.user, internalId: String($0.key)) } }
    public func getParticipantLatencies() -> [Int64: Double] { [:] }
    public func applyBlock(block: Data) -> Bool { apply(block) }
    public func applyBroadcastBlock(block: Data) { _ = apply(block, isBroadcast: true) }
    public func generateRemoveParticipantsBlock(participantIds: [Int64]) -> Data? { removalBlock(for: participantIds) }
    public func takeOutgoingBroadcastBlocks() -> [Data] { takeOutgoing() }
    public func encrypt(message: Data, channelId: Int32, plaintextPrefixLength: Int) -> Data? { encrypt(message, channel: channelId, plainPrefix: plaintextPrefixLength) }
    public func decrypt(message: Data, userId: Int64) -> Data? { decrypt(message, from: userId) }
}
