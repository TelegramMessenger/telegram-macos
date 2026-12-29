import Foundation
import TelegramCore

package struct PeerAvatarName {
    package static let prefix = "peer:"
    package let peerId: EnginePeer.Id, letters: CGFloat?, forceForum: Bool

    package init?(_ name: String) {
        guard name.hasPrefix(Self.prefix) else { return nil }
        forceForum = name.hasSuffix(":forum")
        let parts = name.dropFirst(Self.prefix.count).dropLast(forceForum ? 6 : 0).split(separator: ":", omittingEmptySubsequences: false)
        guard let value = Int64(parts[0]) else { return nil }
        peerId = EnginePeer.Id(value)
        guard parts.count > 1 else { letters = nil; return }
        guard parts.count == 3, parts[1] == "letters", let points = Double(parts[2]), points >= 1, points <= 200 else { return nil }
        letters = CGFloat(points)
    }
}

package struct PeerAvatarRules {
    let roundsForumAvatars: Bool, isSynthetic: (EngineRawPeer) -> Bool, letters: (EngineRawPeer) -> [String]

    package init(roundsForumAvatars: Bool, isSynthetic: @escaping (EngineRawPeer) -> Bool, letters: @escaping (EngineRawPeer) -> [String]) {
        (self.roundsForumAvatars, self.isSynthetic, self.letters) = (roundsForumAvatars, isSynthetic, letters)
    }

    package func looksSame(_ lhs: EngineRawPeer, _ rhs: EngineRawPeer, knows: (EnginePeer.Id) -> Bool) -> Bool {
        if lhs === rhs { return true }
        let lu = lhs as? TelegramUser, ru = rhs as? TelegramUser
        let ld = lu.map { $0.firstName == nil && $0.lastName == nil } ?? false
        let rd = ru.map { $0.firstName == nil && $0.lastName == nil } ?? false
        if ld || rd { return ld && rd }
        if lu == nil || ru == nil {
            if isSynthetic(lhs) || isSynthetic(rhs) { return lhs.isEqual(rhs) }
            guard lhs.isMonoForum == rhs.isMonoForum, (lhs is TelegramCommunity) == (rhs is TelegramCommunity) else { return false }
            let linked = (lhs as? TelegramChannel)?.linkedMonoforumId
            if linked != (rhs as? TelegramChannel)?.linkedMonoforumId { return false }
            if let linked, !roundsForumAvatars, lhs.isMonoForum, linked != lhs.id, knows(linked) { return true }
        }
        if !roundsForumAvatars && lhs.isForumOrMonoForum != rhs.isForumOrMonoForum { return false }
        if let photo = lhs.smallProfileImage { return photo == rhs.smallProfileImage }
        guard rhs.smallProfileImage == nil, presetColor(lhs) == presetColor(rhs) else { return false }
        if let lu, let ru, lu.firstName == ru.firstName, lu.lastName == ru.lastName { return true }
        if let lc = lhs as? TelegramChannel, let rc = rhs as? TelegramChannel, lc.title == rc.title { return true }
        if let lg = lhs as? TelegramGroup, let rg = rhs as? TelegramGroup, lg.title == rg.title { return true }
        return letters(lhs) == letters(rhs)
    }

    private func presetColor(_ peer: EngineRawPeer) -> PeerNameColor? {
        if case let .preset(color)? = peer.nameColor { return color }
        return nil
    }
}
