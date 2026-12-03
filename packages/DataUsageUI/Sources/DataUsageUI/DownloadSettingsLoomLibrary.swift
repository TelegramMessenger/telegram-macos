import Cocoa
import InAppSettings
import LoomCore
import LoomTelegram
import Postbox
import SwiftSignalKit
import TelegramContext
import TelegramCore
import TGUIKit

enum DownloadSettingsLoomLibrary {
    static let sizes: [Int32] = [1, 5, 10, 50, 100, 300, 500, 2000].map { Int32($0 * 1024 * 1024) }

    static func make(context: any AccountContextProtocol, category: AutomaticMediaDownloadCategoryPeers, isVideo: Bool, updateCategory: @escaping (AutomaticMediaDownloadCategoryPeers) -> Void) -> LoomLibraries {
        let libraries = LoomLibraries([LoomTelegramLibraries.autoDownload])
        let postbox = context.account.postbox
        let value = ValuePromise(category, ignoreRepeated: true)
        var current = category
        let set: (AutomaticMediaDownloadCategoryPeers) -> Void = { updated in
            current = updated
            updateCategory(updated)
            value.set(updated)
        }
        libraries.implementSource("autoDownload.state") { _, _, update in
            let disposable = (combineLatest(value.get(), autoplayMediaSettings(postbox: postbox)) |> deliverOnMainQueue).start(next: { category, autoplay in
                update(record(category, isVideo: isVideo, preload: autoplay.preloadVideos))
            })
            return { disposable.dispose() }
        }
        libraries.implementAction("autoDownload.toggle") { args, _ in
            switch args.first?.text {
            case "privateChats": set(current.withUpdatedPrivateChats(!current.privateChats))
            case "groupChats": set(current.withUpdatedGroupChats(!current.groupChats))
            case "channels": set(current.withUpdatedChannels(!current.channels))
            default: break
            }
        }
        libraries.implementAction("autoDownload.setSize") { args, _ in
            guard let index = args.first?.asInt, index >= 0, index < sizes.count else { return }
            set(current.withUpdatedSizeLimit(sizes[index]))
        }
        libraries.implementAction("autoDownload.setPreload") { args, _ in
            let enabled = args.first?.isTruthy ?? false
            _ = updateAutoplayMediaSettingsInteractively(postbox: postbox, {
                $0.withUpdatedAutoplayPreloadVideos(enabled)
            }).start()
        }
        return libraries
    }

    static func record(_ category: AutomaticMediaDownloadCategoryPeers, isVideo: Bool, preload: Bool) -> Value {
        var fields: [String: Value] = [
            "ready": .bool(true),
            "privateChats": .bool(category.privateChats),
            "groupChats": .bool(category.groupChats),
            "channels": .bool(category.channels),
            "isVideo": .bool(isVideo),
            "preload": .bool(preload),
            "steps": .list(sizes.map { .string(String.prettySized(with: Int($0))) }),
        ]
        if let limit = category.fileSize {
            fields["hasLimit"] = .bool(true)
            fields["sizeIndex"] = .int(sizes.firstIndex(of: limit) ?? 0)
            fields["sizeLabel"] = .string(String.prettySized(with: Int(limit)))
            fields["limitMB"] = .string("\(limit / 1024 / 1024)")
            fields["preloadEnabled"] = .bool(limit >= 5 * 1024 * 1024)
        } else {
            fields["hasLimit"] = .bool(false)
            fields["sizeIndex"] = .int(0)
            fields["sizeLabel"] = .string("")
            fields["limitMB"] = .string("")
            fields["preloadEnabled"] = .bool(false)
        }
        return .record(fields)
    }
}
