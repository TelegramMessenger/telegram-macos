import Foundation
import Localization
import Postbox
import SwiftSignalKit
import TelegramCore

public struct LocalAgentProfileMusic: Equatable {
    public let top: String?
    public let count: Int

    public init(top: String?, count: Int) {
        self.top = top
        self.count = count
    }
}

public protocol LocalAgentProfileMusicEnvironment: AnyObject {
    func profileMusic() -> LocalAgentProfileMusic?
    func setProfileMusic(chat: LocalAgentChat, messageId: Int32, remove: Bool) -> Result<String, LocalAgentActionError>
}

public extension LocalAgentProfileMusicEnvironment {
    func profileMusic() -> LocalAgentProfileMusic? {
        return nil
    }

    func setProfileMusic(chat: LocalAgentChat, messageId: Int32, remove: Bool) -> Result<String, LocalAgentActionError> {
        return .failure(.failed("profile music is not supported here"))
    }
}

extension LocalAgentActionDispatcher {
    func performProfileMusic(action: String, params: [String: Any], rule: LocalAgentRule, permissions: LocalAgentPermissions) -> Result<Any, LocalAgentActionError>? {
        guard action == "profile_music" else {
            return nil
        }
        guard params["chat"] != nil || params["message_id"] != nil else {
            guard let music = environment.profileMusic() else {
                return .failure(.failed(L10n.profileMusicActionsMusicLoadFailed))
            }
            var result: [String: Any] = ["count": music.count, "note": "Pass chat and message_id of a music file to add it to the profile (it goes on top), with remove true to take it off."]
            result["top"] = music.top ?? "none"
            return .success(result)
        }
        let remove = params["remove"] as? Bool ?? false
        return chat(params, permissions: permissions).flatMap { chat in
            self.messageId(params).flatMap { id in
                self.confirmIfNeeded(rule, LocalAgentConfirmation(title: remove ? L10n.profileMusicActionsRemoveMusicFromYourProfile : L10n.profileMusicActionsAddMusicToYourProfile, text: remove ? L10n.profileMusicActionsRemoveMusicInfo : L10n.profileMusicActionsAddMusicInfo(chat.title), actionTitle: remove ? L10n.profileMusicActionsRemove : L10n.profileMusicActionsAdd)).flatMap { () -> Result<Any, LocalAgentActionError> in
                    self.environment.setProfileMusic(chat: chat, messageId: id, remove: remove).map { title in
                        remove ? ["removed": title] : ["added": title]
                    }
                }
            }
        }
    }
}

extension TelegramAgentEnvironment {
    func profileMusic() -> LocalAgentProfileMusic? {
        _ = wait(context.engine.peers.fetchAndUpdateCachedPeerData(peerId: context.peerId) |> take(1), timeout: 10)
        let ids = wait(context.engine.peers.savedMusicIds() |> take(1), timeout: 15).flatMap { $0 }
        let top = wait(context.account.postbox.transaction { ($0.getPeerCachedData(peerId: self.context.peerId) as? CachedUserData)?.savedMusic }).flatMap { $0 }
        guard ids != nil || top != nil else {
            return nil
        }
        return LocalAgentProfileMusic(top: top.map(TelegramAgentEnvironment.trackTitle), count: ids?.count ?? (top == nil ? 0 : 1))
    }

    static func trackTitle(_ file: TelegramMediaFile) -> String {
        for attribute in file.attributes {
            if case let .Audio(_, _, title, performer, _) = attribute {
                let parts = [performer, title].compactMap { $0 }.filter { !$0.isEmpty }
                if !parts.isEmpty {
                    return parts.joined(separator: " – ")
                }
            }
        }
        return file.fileName ?? "a track"
    }

    func setProfileMusic(chat: LocalAgentChat, messageId: Int32, remove: Bool) -> Result<String, LocalAgentActionError> {
        guard let message = loadMessage(messageId, in: chat) else {
            return .failure(.invalid("message \(messageId) isn't in “\(chat.title)”"))
        }
        guard let file = message.media.compactMap({ $0 as? TelegramMediaFile }).first, file.isMusic else {
            return .failure(.invalid("message \(messageId) isn't a music file"))
        }
        let reference = FileMediaReference.message(message: MessageReference(message), media: file)
        let title = TelegramAgentEnvironment.trackTitle(file)
        if remove {
            _ = wait(context.engine.peers.removeSavedMusic(file: reference) |> map { _ -> Void in } |> then(.single(())) |> take(1), timeout: 20)
            return .success(title)
        }
        switch finish(context.engine.peers.addSavedMusic(file: reference), timeout: 20) {
        case .some(.none):
            return .success(title)
        case .some(.some):
            return .failure(.failed(L10n.profileMusicActionsAddTrackFailed))
        case .none:
            return .failure(.failed(L10n.profileMusicActionsRequestTimedOut))
        }
    }
}
