import AppKit
import InlineStickerLayer
import InputDataUI
import LoomCore
import Postbox
import TelegramCore
import TelegramMediaResources
import TelegramTheme
import TelegramUtils

struct PanelReactionFile {
    let file: TelegramMediaFile
    let isCustom: Bool
}

enum PanelEmojiCatalog {
    private static let document = try? LoomScreenSource.bundled(id: "entertainment.emoji.catalog", bundle: .module).bundledDocument()

    static func makeRuntime() -> LoomRuntime? {
        document.map { LoomRuntime(document: $0, libraries: .standard, trust: .app) }
    }

    static func pickerSurface(popupMaterial: String, glassSurface: Bool) -> [String: Value] {
        guard let runtime = makeRuntime(), runtime.handle("describePickerSurface", [.string(popupMaterial), .bool(glassSurface)]),
              case let .record(surface)? = runtime.value(of: "pickerSurface") else { return [:] }
        return surface.dictionary
    }

    private static func mediaKey(_ id: MediaId) -> String {
        "\(id.namespace):\(id.id)"
    }

    private struct ReactionInputs {
        var files: [TelegramMediaFile.Accessor] = []

        mutating func entry(_ reaction: MessageReaction.Reaction, file: TelegramMediaFile.Accessor? = nil, enabled: Bool = false) -> Value {
            let kind: String
            let id: String
            let namespace: String
            switch reaction {
            case let .builtin(emoji):
                kind = "builtin"
                id = emoji
                namespace = ""
            case let .custom(fileId):
                kind = "custom"
                id = String(fileId)
                namespace = file.map { String($0.fileId.namespace) } ?? ""
            case .stars:
                kind = "stars"
                id = ""
                namespace = ""
            }
            let index = file.map { _ in files.count }
            if let file { files.append(file) }
            return [
                "kind": .string(kind), "id": .string(id), "namespace": .string(namespace),
                "index": index.map(Value.int) ?? .null, "fileId": file.map { .string(PanelEmojiCatalog.mediaKey($0.fileId)) } ?? .null,
                "enabled": .bool(enabled)
            ]
        }

        mutating func entry(_ item: RecentReactionItem) -> Value {
            switch item.content {
            case let .builtin(emoji): return entry(.builtin(emoji))
            case let .custom(file): return entry(.custom(file.fileId.id), file: file)
            case .stars: return entry(.stars)
            }
        }
    }

    static func reactionBuckets(
        top: [RecentReactionItem], recent: [RecentReactionItem], available: AvailableReactions?,
        mode: String, premium: Bool, ignorePremium: Bool = false, runtime: LoomRuntime? = makeRuntime()
    ) -> (popular: [PanelReactionFile], recent: [PanelReactionFile], clearable: Bool, recentTab: Bool) {
        guard let runtime else { return ([], [], false, false) }
        var input = ReactionInputs()
        let topEntries = top.map { input.entry($0) }
        let recentEntries = recent.map { input.entry($0) }
        let availableEntries = (available?.reactions ?? []).map { input.entry($0.value, file: $0.selectAnimation, enabled: $0.isEnabled) }
        guard runtime.handle("reactions", [.list(topEntries), .list(recentEntries), .list(availableEntries), .string(mode), .bool(premium), .bool(ignorePremium)]),
              case let .record(plan)? = runtime.value(of: "reactionPlan") else { return ([], [], false, false) }
        func materialize(_ key: String) -> [PanelReactionFile] {
            (plan[key]?.asList ?? []).compactMap { value in
                guard case let .record(entry) = value, let index = entry["index"]?.asInt, input.files.indices.contains(index) else { return nil }
                return PanelReactionFile(file: input.files[index]._parse(), isCustom: entry["custom"] == .bool(true))
            }
        }
        return (materialize("popular"), materialize("recent"), plan["clearable"] == .bool(true), plan["recentTab"] == .bool(true))
    }

    static func statusItems(
        defaults: [TelegramMediaFile], recent: [RecentMediaItem], featured: [RecentMediaItem], mode: String, runtime: LoomRuntime? = makeRuntime()
    ) -> (entries: [StatusEntry], recentTab: Bool) {
        guard let runtime else { return ([], false) }
        let defaultFiles = defaults.map(TelegramMediaFile.Accessor.init)
        let recentFiles = recent.map { $0.media._parse() }
        let featuredFiles = featured.map(\.media)
        let allFiles = defaultFiles + recentFiles.map(TelegramMediaFile.Accessor.init) + featuredFiles

        func entry(_ index: Int, file: TelegramMediaFile.Accessor, fromDefaultPack: Bool = false) -> Value {
            ["index": .int(index), "fileId": .string(mediaKey(file.fileId)), "fromDefaultPack": .bool(fromDefaultPack)]
        }
        let defaultEntries = defaultFiles.enumerated().map { entry($0.offset, file: $0.element) }
        let recentEntries = recentFiles.enumerated().map { index, file in
            entry(defaultFiles.count + index, file: TelegramMediaFile.Accessor(file), fromDefaultPack: isDefaultStatusesPackId(file.emojiReference))
        }
        let featuredEntries = featuredFiles.enumerated().map { entry(defaultFiles.count + recentFiles.count + $0.offset, file: $0.element) }
        guard runtime.handle("statuses", [.list(defaultEntries), .list(recentEntries), .list(featuredEntries), .string(mode)]),
              case let .record(plan)? = runtime.value(of: "statusPlan") else { return ([], false) }
        let clearIcon = plan["clearIcon"]?.asString ?? ""
        let entries = (plan["slots"]?.asList ?? []).compactMap { value -> StatusEntry? in
            guard let index = value.asInt else { return nil }
            if index < 0 { return .clear(icon: clearIcon) }
            return allFiles.indices.contains(index) ? .file(allFiles[index]._parse()) : nil
        }
        return (entries, plan["recentTab"] == .bool(true))
    }

    enum StatusEntry {
        case clear(icon: String)
        case file(TelegramMediaFile)
    }

    static func clearStatusFile(icon: String, tint: CGColor?) -> TelegramMediaFile {
        clearStatusFile(icon: icon, color: tint.flatMap(NSColor.init(cgColor:)) ?? theme.colors.accent)
    }

    static func clearStatusFile(icon: String, color: NSColor) -> TelegramMediaFile {
        TelegramMediaFile(fileId: .init(namespace: 0, id: 0), partialReference: nil, resource: LocalBundleResource(name: icon, ext: "", color: color),
                          previewRepresentations: [], videoThumbnails: [], immediateThumbnailData: nil, mimeType: "bundle/jpeg", size: nil,
                          attributes: [], alternativeRepresentations: [])
    }
}
