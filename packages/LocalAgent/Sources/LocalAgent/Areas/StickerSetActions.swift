import Localization
import ImageDecodeXPC
import Foundation
import ImageIO
import Postbox
import SwiftSignalKit
import TelegramCore

public struct LocalAgentOwnStickerSet: Equatable {
    public let title: String
    public let shortName: String
    public let count: Int
    public let emoji: Bool

    public init(title: String, shortName: String, count: Int, emoji: Bool) {
        self.title = title
        self.shortName = shortName
        self.count = count
        self.emoji = emoji
    }

    var json: [String: Any] {
        return ["title": title, "short_name": shortName, "stickers": count, "kind": emoji ? "emoji" : "stickers", "link": "https://t.me/\(emoji ? "addemoji" : "addstickers")/\(shortName)"]
    }
}

public enum LocalAgentStickerSetEdit {
    case create(title: String, shortName: String?, emoji: Bool, sticker: LocalAgentFile, emojis: [String])
    case add(shortName: String, sticker: LocalAgentFile, emojis: [String])
    case rename(shortName: String, title: String)
    case delete(shortName: String)
}

public protocol LocalAgentStickerSetEnvironment: AnyObject {
    func ownStickerSets() -> [LocalAgentOwnStickerSet]?
    func editStickerSet(_ edit: LocalAgentStickerSetEdit) -> Result<LocalAgentOwnStickerSet?, LocalAgentActionError>
}

public extension LocalAgentStickerSetEnvironment {
    func ownStickerSets() -> [LocalAgentOwnStickerSet]? {
        return nil
    }

    func editStickerSet(_ edit: LocalAgentStickerSetEdit) -> Result<LocalAgentOwnStickerSet?, LocalAgentActionError> {
        return .failure(.failed("creating sticker sets is not supported here"))
    }
}

extension LocalAgentActionDispatcher {
    func performStickerSet(action: String, params: [String: Any], rule: LocalAgentRule, permissions: LocalAgentPermissions) -> Result<Any, LocalAgentActionError>? {
        guard action == "my_sticker_sets" else {
            return nil
        }
        let operation = LocalAgentActionDispatcher.string(params["action"])?.lowercased() ?? "list"
        guard ["list", "create", "add", "rename", "delete"].contains(operation) else {
            return .failure(.invalid("action is list, create, add, rename or delete"))
        }
        guard let sets = environment.ownStickerSets() else {
            return .failure(.failed(L.stickerSetActions.loadFailed))
        }
        if operation == "list" {
            return confirmIfNeeded(rule, request(L.stickerSetActions.viewOwnSets)).flatMap { () -> Result<Any, LocalAgentActionError> in
                .success(["sets": sets.map(\.json), "note": "create makes a set from one image, add puts more in; images are 512×512 PNG or WEBP for stickers, 100×100 for emoji."])
            }
        }
        let emojis = Array((LocalAgentActionDispatcher.string(params["emoji"]) ?? "🙂").map(String.init).filter { !$0.trimmingCharacters(in: .whitespaces).isEmpty }.prefix(20))
        func sticker() -> Result<LocalAgentFile, LocalAgentActionError> {
            guard let data = LocalAgentFileTransfer.bytes(params["data"]), !data.isEmpty else {
                return .failure(.invalid("pass path to a PNG or WEBP image in your VM"))
            }
            let name = LocalAgentActionDispatcher.fileName(params["name"] ?? params["path"])
            let ext = (name as NSString).pathExtension.lowercased()
            guard ext == "png" || ext == "webp" else {
                return .failure(.invalid("stickers are PNG or WEBP images"))
            }
            guard data.count <= 512 * 1024 else {
                return .failure(.invalid("a sticker image is at most 512 KB"))
            }
            return .success(LocalAgentFile(name: name, data: data, kind: .photo))
        }
        func existing() -> Result<LocalAgentOwnStickerSet, LocalAgentActionError> {
            let wanted = LocalAgentActionDispatcher.string(params["set"]).map { "\($0)".lowercased() } ?? ""
            guard let found = sets.first(where: { $0.shortName.lowercased() == wanted || $0.title.lowercased() == wanted }) else {
                return .failure(.invalid("set is the short name or title of one of your sets: " + (sets.isEmpty ? "you have none yet" : sets.map(\.title).joined(separator: ", "))))
            }
            return .success(found)
        }
        let edit: Result<(LocalAgentStickerSetEdit, LocalAgentConfirmation), LocalAgentActionError>
        switch operation {
        case "create":
            let title = LocalAgentActionDispatcher.string(params["title"])?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            guard !title.isEmpty, title.count <= 64 else {
                return .failure(.invalid("title is 1 to 64 characters"))
            }
            let shortName = LocalAgentActionDispatcher.string(params["short_name"])
            if let shortName, shortName.range(of: "^[A-Za-z][A-Za-z0-9_]{0,63}$", options: .regularExpression) == nil {
                return .failure(.invalid("short_name is letters, digits and underscores, starting with a letter"))
            }
            let emoji = LocalAgentActionDispatcher.string(params["kind"])?.lowercased() == "emoji"
            edit = sticker().map { file in
                (.create(title: title, shortName: shortName, emoji: emoji, sticker: file, emojis: emojis), LocalAgentConfirmation(title: L.stickerSetActions.createSetTitle(emoji ? L.stickerSetActions.emoji : L.stickerSetActions.sticker), text: L.stickerSetActions.createSetConfirmation(emoji ? L.stickerSetActions.emoji : L.stickerSetActions.sticker, title, file.name), actionTitle: L.stickerSetActions.create))
            }
        case "add":
            edit = existing().flatMap { set in
                sticker().map { file in
                    (.add(shortName: set.shortName, sticker: file, emojis: emojis), LocalAgentConfirmation(title: L.stickerSetActions.addStickerTitle, text: L.stickerSetActions.addStickerConfirmation(file.name, set.title), actionTitle: L.stickerSetActions.add))
                }
            }
        case "rename":
            let title = LocalAgentActionDispatcher.string(params["title"])?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            guard !title.isEmpty, title.count <= 64 else {
                return .failure(.invalid("title is 1 to 64 characters"))
            }
            edit = existing().map { set in
                (.rename(shortName: set.shortName, title: title), LocalAgentConfirmation(title: L.stickerSetActions.renameSetTitle, text: L.stickerSetActions.renameSetConfirmation(set.title, title), actionTitle: L.stickerSetActions.rename))
            }
        default:
            edit = existing().map { set in
                (.delete(shortName: set.shortName), LocalAgentConfirmation(title: L.stickerSetActions.deleteSetTitle, text: L.stickerSetActions.deleteSetConfirmation(set.title), actionTitle: L.stickerSetActions.delete))
            }
        }
        return edit.flatMap { edit, confirmation in
            self.confirmIfNeeded(rule, confirmation).flatMap { () -> Result<Any, LocalAgentActionError> in
                self.environment.editStickerSet(edit).map { set -> Any in
                    var result: [String: Any] = ["done": operation]
                    if let set {
                        result["set"] = set.json
                    }
                    return result
                }
            }
        }
    }
}

extension TelegramAgentEnvironment {
    func ownStickerSets() -> [LocalAgentOwnStickerSet]? {
        return wait(context.engine.stickers.getMyStickerSets() |> take(1), timeout: 20).map { sets in
            sets.map { info, _ in
                LocalAgentOwnStickerSet(title: info.title, shortName: info.shortName, count: Int(info.count), emoji: info.id.namespace == Namespaces.ItemCollection.CloudEmojiPacks)
            }
        }
    }

    private func uploadedSticker(_ file: LocalAgentFile, emojis: [String]) -> Result<ImportSticker, LocalAgentActionError> {
        guard let source = remoteImageSourceCreateWithData(file.data as CFData, nil), let properties = remoteImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any], let width = properties[kCGImagePropertyPixelWidth] as? Int, let height = properties[kCGImagePropertyPixelHeight] as? Int else {
            return .failure(.invalid(L.stickerSetActions.invalidImage(file.name)))
        }
        guard max(width, height) <= 512 else {
            return .failure(.invalid(L.stickerSetActions.imageDimensions(file.name, width, height)))
        }
        guard let me = wait(context.account.postbox.transaction { $0.getPeer(self.context.peerId) }).flatMap({ $0 }) else {
            return .failure(.failed(L.stickerSetActions.accountLoadFailed))
        }
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("agent-files/\(UUID().uuidString)", isDirectory: true)
        let url = folder.appendingPathComponent(file.name)
        do {
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            try file.data.write(to: url)
        } catch {
            return .failure(.failed(L.stickerSetActions.stageImageFailed))
        }
        DispatchQueue.global().asyncAfter(deadline: .now() + 600) {
            try? FileManager.default.removeItem(at: folder)
        }
        let mimeType = (file.name as NSString).pathExtension.lowercased() == "webp" ? "image/webp" : "image/png"
        let resource = LocalFileReferenceMediaResource(localFilePath: url.path, randomId: Int64.random(in: Int64.min ... Int64.max), size: Int64(file.data.count))
        let dimensions = PixelDimensions(width: Int32(width), height: Int32(height))
        let upload = context.engine.stickers.uploadSticker(peer: EnginePeer(me), resource: EngineMediaResource(resource), thumbnail: nil, alt: emojis.first ?? "🙂", dimensions: dimensions, duration: nil, mimeType: mimeType)
            |> map { status -> (EngineMediaResource, String)? in
                if case let .complete(resource, mimeType) = status {
                    return (resource, mimeType)
                }
                return nil
            }
            |> filter { $0 != nil }
            |> take(1)
            |> map { Optional($0!) }
            |> `catch` { _ -> Signal<(EngineMediaResource, String)?, NoError> in .single(nil) }
        switch wait(upload, timeout: 60) {
        case let .some(.some((uploaded, uploadedMime))):
            return .success(ImportSticker(resource: .standalone(resource: uploaded._asResource()), emojis: emojis, dimensions: dimensions, duration: nil, mimeType: uploadedMime, keywords: ""))
        case .some(.none):
            return .failure(.failed(L.stickerSetActions.stickerRejected(file.name)))
        case .none:
            return .failure(.failed(L.stickerSetActions.uploadTimeout(file.name)))
        }
    }

    func editStickerSet(_ edit: LocalAgentStickerSetEdit) -> Result<LocalAgentOwnStickerSet?, LocalAgentActionError> {
        let stickers = context.engine.stickers
        switch edit {
        case let .create(title, shortName, emoji, file, emojis):
            return uploadedSticker(file, emojis: emojis).flatMap { sticker in
                let name = shortName ?? wait(stickers.getStickerSetShortNameSuggestion(title: title) |> take(1), timeout: 15).flatMap { $0 }
                guard let name else {
                    return .failure(.invalid(L.stickerSetActions.shortNameRequired))
                }
                let type: CreateStickerSetType = emoji ? .emoji(content: .image, textColored: false) : .stickers(content: .image)
                let created = stickers.createStickerSet(title: title, shortName: name, stickers: [sticker], thumbnail: nil, type: type, software: nil)
                    |> map { status -> LocalAgentOwnStickerSet? in
                        if case let .complete(info, items) = status {
                            return LocalAgentOwnStickerSet(title: info.title, shortName: info.shortName, count: items.count, emoji: emoji)
                        }
                        return nil
                    }
                    |> filter { $0 != nil }
                    |> take(1)
                    |> map { Optional($0!) }
                    |> `catch` { _ -> Signal<LocalAgentOwnStickerSet?, NoError> in .single(nil) }
                switch wait(created, timeout: 60) {
                case let .some(.some(set)):
                    return .success(set)
                case .some(.none):
                    return .failure(.failed(L.stickerSetActions.createFailed))
                case .none:
                    return .failure(.failed(L.stickerSetActions.createTimeout))
                }
            }
        case let .add(shortName, file, emojis):
            return uploadedSticker(file, emojis: emojis).flatMap { sticker in
                switch wait(stickers.addStickerToStickerSet(packReference: .name(shortName), sticker: sticker) |> take(1) |> `catch` { _ in .single(false) }, timeout: 30) {
                case .some(true):
                    return .success(ownStickerSets()?.first { $0.shortName == shortName })
                case .some(false):
                    return .failure(.failed(L.stickerSetActions.addFailed))
                case .none:
                    return .failure(.failed(L.stickerSetActions.responseTimeout))
                }
            }
        case let .rename(shortName, title):
            switch finish(stickers.renameStickerSet(packReference: .name(shortName), title: title), timeout: 20) {
            case .some(.none):
                return .success(ownStickerSets()?.first { $0.shortName == shortName })
            case .some(.some):
                return .failure(.failed(L.stickerSetActions.renameFailed))
            case .none:
                return .failure(.failed(L.stickerSetActions.responseTimeout))
            }
        case let .delete(shortName):
            switch finish(stickers.deleteStickerSet(packReference: .name(shortName)), timeout: 20) {
            case .some(.none):
                return .success(nil)
            case .some(.some):
                return .failure(.failed(L.stickerSetActions.deleteFailed))
            case .none:
                return .failure(.failed(L.stickerSetActions.responseTimeout))
            }
        }
    }
}
