import Localization
import Foundation
import Postbox
import SwiftSignalKit
import TelegramCore

public protocol LocalAgentStoryArchiveEnvironment: AnyObject {
    func myStories(archive: Bool, limit: Int) -> (stories: [[String: Any]], total: Int)?
    func setStoriesOnProfile(_ ids: [Int32], onProfile: Bool) -> String?
    func storyAlbums() -> [(id: Int64, title: String, stories: [Int32])]?
    func editStoryAlbum(_ operation: LocalAgentStoryAlbumEdit) -> Result<Int64, LocalAgentActionError>
}

public enum LocalAgentStoryAlbumEdit: Equatable {
    case create(title: String, stories: [Int32])
    case rename(id: Int64, title: String)
    case delete(id: Int64)
    case add(id: Int64, stories: [Int32])
    case remove(id: Int64, stories: [Int32])
}

public extension LocalAgentStoryArchiveEnvironment {
    func myStories(archive: Bool, limit: Int) -> (stories: [[String: Any]], total: Int)? {
        return nil
    }

    func setStoriesOnProfile(_ ids: [Int32], onProfile: Bool) -> String? {
        return "the story archive is not supported here"
    }

    func storyAlbums() -> [(id: Int64, title: String, stories: [Int32])]? {
        return nil
    }

    func editStoryAlbum(_ operation: LocalAgentStoryAlbumEdit) -> Result<Int64, LocalAgentActionError> {
        return .failure(.failed("story albums are not supported here"))
    }
}

extension LocalAgentActionDispatcher {
    func performStoryArchive(action: String, params: [String: Any], rule: LocalAgentRule, permissions: LocalAgentPermissions) -> Result<Any, LocalAgentActionError>? {
        switch action {
        case "story_archive":
            let list = LocalAgentActionDispatcher.string(params["list"])?.lowercased() ?? "archive"
            guard list == "archive" || list == "profile" else {
                return .failure(.invalid("list is archive (all your past stories) or profile (the ones shown on your profile)"))
            }
            let limit = LocalAgentActionDispatcher.int(params["limit"], default: 30, range: 1...100)
            return confirmIfNeeded(rule, request(L10n.storyArchiveActionsSeeStories(list == "archive" ? L10n.storyArchiveActionsStoryArchive : L10n.storyArchiveActionsProfileStories))).flatMap { () -> Result<Any, LocalAgentActionError> in
                guard let found = self.environment.myStories(archive: list == "archive", limit: limit) else {
                    return .failure(.failed(L10n.storyArchiveActionsYourStoriesDidnTLoadTryAgain))
                }
                return .success(["list": list, "total": found.total, "stories": found.stories, "note": "show_story_on_profile pins archived stories to your profile or takes them off."])
            }
        case "show_story_on_profile":
            var ids = (params["story_ids"] as? [Any] ?? []).compactMap { LocalAgentActionDispatcher.optionalInt($0) }
            if let id = LocalAgentActionDispatcher.optionalInt(params["story_id"]) {
                ids.append(id)
            }
            ids = Array(Set(ids.filter { $0 > 0 && $0 <= Int(Int32.max) })).sorted()
            guard !ids.isEmpty, ids.count <= 50 else {
                return .failure(.invalid("give story_id or story_ids (up to 50) from story_archive"))
            }
            guard let onProfile = params["on_profile"] as? Bool else {
                return .failure(.invalid("on_profile is true (show on your profile) or false (archive only)"))
            }
            let which = ids.count == 1 ? "story #\(ids[0])" : "\(ids.count) stories"
            let text = onProfile ? L10n.storyArchiveActionsShowOnProfile(which) : L10n.storyArchiveActionsRemoveFromProfile(which)
            return confirmIfNeeded(rule, LocalAgentConfirmation(title: onProfile ? L10n.storyArchiveActionsShowOnProfileTitle : L10n.storyArchiveActionsRemoveFromProfileTitle, text: text, actionTitle: onProfile ? L10n.storyArchiveActionsShow : L10n.storyArchiveActionsRemove)).flatMap { () -> Result<Any, LocalAgentActionError> in
                if let error = self.environment.setStoriesOnProfile(ids.map(Int32.init), onProfile: onProfile) {
                    return .failure(.failed(error))
                }
                return .success(["stories": ids, "on_profile": onProfile])
            }
        case "story_albums":
            let operation = LocalAgentActionDispatcher.string(params["action"])?.lowercased() ?? "list"
            guard ["list", "create", "rename", "delete", "add", "remove"].contains(operation) else {
                return .failure(.invalid("action is list, create, rename, delete, add or remove"))
            }
            guard let albums = environment.storyAlbums() else {
                return .failure(.failed(L10n.storyArchiveActionsYourStoryAlbumsDidnTLoadTryAgain))
            }
            let listed: [[String: Any]] = albums.map { ["id": "\($0.id)", "title": $0.title, "stories": $0.stories.map(Int.init)] }
            if operation == "list" {
                return confirmIfNeeded(rule, request(L10n.storyArchiveActionsSeeStoryAlbums)).flatMap { () -> Result<Any, LocalAgentActionError> in
                    .success(["albums": listed, "note": "Albums group stories on your profile. story_archive lists story ids."])
                }
            }
            var ids = (params["story_ids"] as? [Any] ?? []).compactMap { LocalAgentActionDispatcher.optionalInt($0) }
            if let id = LocalAgentActionDispatcher.optionalInt(params["story_id"]) {
                ids.append(id)
            }
            let stories = Array(Set(ids.filter { $0 > 0 && $0 <= Int(Int32.max) })).sorted().map(Int32.init)
            let title = LocalAgentActionDispatcher.string(params["title"])?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            let edit: LocalAgentStoryAlbumEdit
            let text: String
            if operation == "create" {
                guard !title.isEmpty else {
                    return .failure(.invalid("title is the album's name"))
                }
                edit = .create(title: title, stories: stories)
                text = L10n.storyArchiveActionsCreateAlbum(title, stories.isEmpty ? "." : L10n.storyArchiveActionsAlbumStoriesOther(stories.count))
            } else {
                let wanted = LocalAgentActionDispatcher.string(params["album"]).map { "\($0)".lowercased() } ?? ""
                guard let album = albums.first(where: { "\($0.id)" == wanted || $0.title.lowercased() == wanted }) else {
                    return .failure(.invalid("album is an id or title of: " + albums.map(\.title).joined(separator: ", ")))
                }
                switch operation {
                case "rename":
                    guard !title.isEmpty else {
                        return .failure(.invalid("title is the album's new name"))
                    }
                    edit = .rename(id: album.id, title: title)
                    text = L10n.storyArchiveActionsRenameAlbum(album.title, title)
                case "delete":
                    edit = .delete(id: album.id)
                    text = L10n.storyArchiveActionsDeleteAlbum(album.title)
                default:
                    guard !stories.isEmpty, stories.count <= 50 else {
                        return .failure(.invalid("give story_id or story_ids (up to 50) from story_archive"))
                    }
                    edit = operation == "add" ? .add(id: album.id, stories: stories) : .remove(id: album.id, stories: stories)
                    text = L10n.storyArchiveActionsEditAlbum(operation == "add" ? L10n.storyArchiveActionsAdd : L10n.storyArchiveActionsRemoveOperation, stories.count == 1 ? L10n.storyArchiveActionsStoryIdentifier(Int(stories[0])) : L10n.storyArchiveActionsStoriesOther(stories.count), operation == "add" ? L10n.storyArchiveActionsTo : L10n.storyArchiveActionsFrom, album.title)
                }
            }
            return confirmIfNeeded(rule, LocalAgentConfirmation(title: operation == "delete" ? L10n.storyArchiveActionsDeleteAlbumTitle : L10n.storyArchiveActionsChangeAlbumsTitle, text: text, actionTitle: operation == "delete" ? L10n.storyArchiveActionsDelete : L10n.storyArchiveActionsSave)).flatMap { () -> Result<Any, LocalAgentActionError> in
                self.environment.editStoryAlbum(edit).map { id -> Any in
                    ["done": operation, "album": "\(id)"]
                }
            }
        default:
            return nil
        }
    }
}

extension TelegramAgentEnvironment {
    private func loadedStories(archive: Bool, folderId: Int64? = nil, until enough: (StoryListContextState) -> Bool) -> StoryListContextState? {
        let account = context.account
        let peerId = context.peerId
        guard let list = makeOnMain({ PeerStoryListContext(account: account, peerId: peerId, isArchived: archive, folderId: folderId) }) else {
            return nil
        }
        guard var state = wait(list.state |> filter { !$0.isLoading && ($0.loadMoreToken == nil || !$0.items.isEmpty || !$0.isCached) }, timeout: 20) else {
            return nil
        }
        var pages = 0
        while !enough(state) && state.loadMoreToken != nil && pages < 10 {
            pages += 1
            let count = state.items.count
            onMain { list.loadMore(completion: nil) }
            guard let next = wait(list.state |> filter { !$0.isLoading && ($0.items.count > count || $0.loadMoreToken == nil) }, timeout: 20) else {
                break
            }
            state = next
        }
        withExtendedLifetime(list) {}
        return state
    }

    func myStories(archive: Bool, limit: Int) -> (stories: [[String: Any]], total: Int)? {
        guard let state = loadedStories(archive: archive, until: { $0.items.count >= limit }) else {
            return nil
        }
        let formatter = ISO8601DateFormatter()
        let stories = state.items.prefix(limit).map { item -> [String: Any] in
            let story = item.storyItem
            var object: [String: Any] = ["id": Int(story.id), "date": formatter.string(from: Date(timeIntervalSince1970: TimeInterval(story.timestamp))), "on_profile": story.isPinned, "active": !story.isExpired]
            switch story.media {
            case .image:
                object["media"] = "photo"
            case .file:
                object["media"] = "video"
            default:
                object["media"] = "other"
            }
            if !story.text.isEmpty {
                object["caption"] = String(story.text.prefix(200))
            }
            if let views = story.views {
                object["views"] = views.seenCount
            }
            return object
        }
        return (Array(stories), max(state.totalCount, stories.count))
    }

    func setStoriesOnProfile(_ ids: [Int32], onProfile: Bool) -> String? {
        let wanted = Set(ids)
        guard let state = loadedStories(archive: true, until: { state in wanted.isSubset(of: Set(state.items.map { $0.storyItem.id })) }) else {
            return L10n.storyArchiveActionsYourStoriesDidnTLoad
        }
        var items: [Int32: EngineStoryItem] = [:]
        for item in state.items where wanted.contains(item.storyItem.id) {
            items[item.storyItem.id] = item.storyItem
        }
        let missing = wanted.subtracting(items.keys)
        guard missing.isEmpty else {
            return L10n.storyArchiveActionsNoStoryInYourArchive(missing.sorted().map { "#\($0)" }.joined(separator: ", "))
        }
        switch finish(context.engine.messages.updateStoriesArePinned(peerId: context.peerId, ids: items, isPinned: onProfile), timeout: 20) {
        case .some(.none):
            return nil
        case .some(.some):
            return L10n.storyArchiveActionsTelegramDidnTChangeIt
        case .none:
            return L10n.storyArchiveActionsItTimedOut
        }
    }

    func storyAlbums() -> [(id: Int64, title: String, stories: [Int32])]? {
        guard let state = loadedStories(archive: false, until: { _ in true }) else {
            return nil
        }
        return state.availableFolders.map { folder in
            let stories = loadedStories(archive: false, folderId: folder.id, until: { _ in false })?.items.map { $0.storyItem.id } ?? []
            return (folder.id, folder.title, stories)
        }
    }

    func editStoryAlbum(_ operation: LocalAgentStoryAlbumEdit) -> Result<Int64, LocalAgentActionError> {
        let account = context.account
        let peerId = context.peerId
        func items(_ ids: [Int32]) -> Result<[EngineStoryItem], LocalAgentActionError> {
            let wanted = Set(ids)
            guard !wanted.isEmpty else {
                return .success([])
            }
            guard let state = loadedStories(archive: true, until: { state in wanted.isSubset(of: Set(state.items.map { $0.storyItem.id })) }) else {
                return .failure(.failed(L10n.storyArchiveActionsYourStoriesDidnTLoad))
            }
            let found = state.items.map(\.storyItem).filter { wanted.contains($0.id) }
            let missing = wanted.subtracting(found.map(\.id))
            guard missing.isEmpty else {
                return .failure(.invalid(L10n.storyArchiveActionsNoStoryInYourArchive(missing.sorted().map { "#\($0)" }.joined(separator: ", "))))
            }
            return .success(found)
        }
        guard let list = makeOnMain({ PeerStoryListContext(account: account, peerId: peerId, isArchived: false, folderId: nil) }) else {
            return .failure(.passcodeLocked)
        }
        _ = wait(list.state |> filter { !$0.isLoading } |> take(1), timeout: 20)
        let done = Promise<Int64?>()
        var disposable: Disposable?
        switch operation {
        case let .create(title, stories):
            switch items(stories) {
            case let .failure(error):
                return .failure(error)
            case let .success(found):
                disposable = onMain { list.addFolder(title: title, items: found, completion: { done.set(.single($0)) }) }
            }
        case let .rename(id, title):
            disposable = onMain { list.renameFolder(id: id, title: title, completion: { done.set(.single($0 ? id : nil)) }) }
        case let .delete(id):
            disposable = onMain { list.removeFolder(id: id, completion: { done.set(.single($0 ? id : nil)) }) }
        case let .add(id, stories):
            switch items(stories) {
            case let .failure(error):
                return .failure(error)
            case let .success(found):
                disposable = onMain { list.addToFolder(id: id, items: found, completion: { done.set(.single($0 ? id : nil)) }) }
            }
        case let .remove(id, stories):
            disposable = onMain { list.removeFromFolder(id: id, itemIds: stories, completion: { done.set(.single($0 ? id : nil)) }) }
        }
        let result = wait(done.get() |> take(1), timeout: 20)
        withExtendedLifetime((list, disposable)) {}
        switch result {
        case let .some(.some(id)):
            return .success(id)
        case .some(.none):
            return .failure(.failed(L10n.storyArchiveActionsTelegramDidnTChangeTheAlbum))
        case .none:
            return .failure(.failed(L10n.storyArchiveActionsTelegramDidnTAnswerInTime))
        }
    }
}
