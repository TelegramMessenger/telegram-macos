import Localization
import TelegramCore

enum MessageTextTestFixtures {
    static func user(id: Int64, firstName: String) -> TelegramUser {
        user(peerId: EnginePeer.Id(namespace: Namespaces.Peer.CloudUser, id: ._internalFromInt64Value(id)), firstName: firstName)
    }

    static func user(peerId: EnginePeer.Id, firstName: String) -> TelegramUser {
        TelegramUser(id: peerId, accessHash: nil, firstName: firstName, lastName: nil, username: nil, phone: nil, photo: [], botInfo: nil, restrictionInfo: nil, flags: [], emojiStatus: nil, usernames: [], storiesHidden: nil, nameColor: nil, backgroundEmojiId: nil, profileColor: nil, profileBackgroundEmojiId: nil, subscriberCount: nil, verificationIconFileId: nil)
    }

    static func message(peerId: EnginePeer.Id, id: Int32 = 1, timestamp: Int32 = 1_700_000_000, flags: EngineMessage.Flags = [], author: EngineRawPeer? = nil, text: String = "", attributes: [EngineMessage.Attribute] = [], media: [EngineRawMedia] = [], peers: EngineSimpleDictionary<EnginePeer.Id, EngineRawPeer> = EngineSimpleDictionary(), associated: [EngineRawMessage] = []) -> EngineRawMessage {
        EngineRawMessage(stableId: UInt32(id), stableVersion: 0, id: EngineMessage.Id(peerId: peerId, namespace: Namespaces.Message.Cloud, id: id), globallyUniqueId: nil, groupingKey: nil, groupInfo: nil, threadId: nil, timestamp: timestamp, flags: flags, tags: [], globalTags: [], localTags: [], customTags: [], forwardInfo: nil, author: author, text: text, attributes: attributes, media: media, peers: peers, associatedMessages: EngineSimpleDictionary(Dictionary(uniqueKeysWithValues: associated.map { ($0.id, $0) })), associatedMessageIds: [], associatedMedia: [:], associatedThreadInfo: nil, associatedStories: [:])
    }

    static func applyStrings(_ entries: [LocalizationEntry]) {
        applyUILocalization(.init(primaryComponent: .init(languageCode: "en", localizedName: "English", localization: .init(version: 0, entries: entries), customPluralizationCode: nil), secondaryComponent: nil))
    }
}
