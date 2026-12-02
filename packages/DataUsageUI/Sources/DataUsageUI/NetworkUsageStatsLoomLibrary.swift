import Cocoa
import ColorPalette
import LoomCore
import LoomTelegram
import SwiftSignalKit
import TelegramContext
import TelegramCore
import TelegramTheme
import TGUIKit

enum NetworkUsageCategory: String, CaseIterable {
    case messages, photos, videos, audio, files

    func directions(in stats: NetworkUsageStats) -> NetworkUsageStatsDirectionsEntry {
        switch self {
        case .messages: return stats.generic.wifi
        case .photos: return stats.image.wifi
        case .videos: return stats.video.wifi
        case .audio: return stats.audio.wifi
        case .files: return stats.file.wifi
        }
    }

    var icon: CGImage {
        let asset: TelegramThemeImage
        switch self {
        case .messages: asset = .iconDataUsageMessages
        case .photos: asset = .iconDataUsagePhotos
        case .videos: asset = .iconDataUsageVideos
        case .audio: asset = .iconDataUsageAudio
        case .files: asset = .iconDataUsageFiles
        }
        return generateSettingsIcon(TelegramThemeHooks.shared.image(asset).precomposed(flipVertical: true))
    }

    var particle: CGImage {
        let category: StorageUsageCategory
        switch self {
        case .messages: category = .other
        case .photos: category = .photos
        case .videos: category = .videos
        case .audio: category = .music
        case .files: category = .files
        }
        return StorageUsageResources.particle(for: category)
    }
}

public extension NetworkUsageStats {
    var totalCount: Int64 {
        NetworkUsageCategory.allCases.reduce(Int64(0)) { total, category in
            let directions = category.directions(in: self)
            return total + (directions.incoming + directions.outgoing)
        }
    }
}

enum NetworkUsageStatsLoomLibrary {
    static func make(context: any AccountContextProtocol) -> LoomLibraries {
        let libraries = LoomLibraries([LoomTelegramLibraries.networkUsage])
        let account = context.account
        let stats = Promise<NetworkUsageStats>(initializeOnFirstAccess: accountNetworkUsageStats(account: account, reset: []))
        libraries.implementSource("networkUsage.stats") { _, _, update in
            let disposable = (stats.get() |> deliverOnMainQueue).start(next: { value in
                update(record(resetTimestamp: value.resetWifiTimestamp, directions: { $0.directions(in: value) }))
            })
            return { disposable.dispose() }
        }
        libraries.implementAction("networkUsage.reset") { _, _ in
            stats.set(accountNetworkUsageStats(account: account, reset: [.wifi, .cellular]))
        }
        return libraries
    }

    static func resetDate(_ timestamp: Int32) -> String {
        guard timestamp != 0 else { return "" }
        let formatter = DateFormatter()
        formatter.dateFormat = "E, d MMM yyyy HH:mm"
        return formatter.string(from: Date(timeIntervalSince1970: Double(timestamp)))
    }

    static func record(resetTimestamp: Int32, directions: (NetworkUsageCategory) -> NetworkUsageStatsDirectionsEntry) -> Value {
        let entries = NetworkUsageCategory.allCases.map { ($0, directions($0)) }
        let total = entries.reduce(Int64(0)) { total, entry in
            total + (entry.1.incoming + entry.1.outgoing)
        }
        let items = entries.map { (category, directions) -> Value in
            let bytes = directions.incoming + directions.outgoing
            return .record([
                "id": .string(category.rawValue),
                "count": .int(Int(bytes)),
                "size": .string(String.prettySized(with: bytes, round: true)),
                "sentSize": .string(String.prettySized(with: directions.outgoing, round: true)),
                "receivedSize": .string(String.prettySized(with: directions.incoming, round: true)),
            ])
        }
        return .record([
            "ready": .bool(true),
            "total": .int(Int(total)),
            "totalSize": .string(String.prettySized(with: total, round: true)),
            "since": .string(resetDate(resetTimestamp)),
            "items": .list(items),
        ])
    }
}

public enum NetworkUsageLoomImages {
    public static func named(_ presentation: TelegramPresentationTheme, flipRows: @escaping (CGImage) -> CGImage?) -> [String: () -> CGImage?] {
        let colors = presentation.colors
        let icons = presentation.icons
        var images: [String: () -> CGImage?] = [:]
        for category in NetworkUsageCategory.allCases {
            images["icon.networkUsage." + category.rawValue] = { flipRows(category.icon) }
            images["icon.networkUsage.particle." + category.rawValue] = { category.particle }
        }
        images["icon.networkUsage.sent"] = { bytes("Icon_Bytes_Sent", color: colors.text).flatMap(flipRows) }
        images["icon.networkUsage.received"] = { bytes("Icon_Bytes_Received", color: colors.text).flatMap(flipRows) }
        images["icon.networkUsage.chevronUp"] = { icons.general_chevron_up }
        images["icon.networkUsage.chevronDown"] = { icons.general_chevron_down }
        images["icon.networkUsage.clearedCheck"] = { TelegramThemeHooks.shared.image(.iconStorageClearedCheck).precomposed(colors.greenUI) }
        images["icon.networkUsage.clearedCircle"] = { clearedCircle(colors.greenUI) }
        return images.mapValues { make in
            var image: CGImage?
            return {
                if image == nil { image = make() }
                return image
            }
        }
    }

    static func bytes(_ name: String, color: NSColor) -> CGImage? {
        guard let image = NSImage(named: name)?.precomposed(color) else { return nil }
        return generateImage(NSMakeSize(52, 24), rotatedContext: { size, context in
            context.clear(size.bounds)
            var rect = size.bounds.focus(NSMakeSize(18, 18))
            rect.origin.x = size.width - 18
            context.draw(image, in: rect)
        })
    }

    private static func clearedCircle(_ color: NSColor) -> CGImage? {
        generateImage(NSMakeSize(200, 200), contextGenerator: { size, context in
            context.clear(size.bounds)
            context.addArc(center: CGPoint(x: size.width / 2, y: size.height / 2), radius: size.height / 2 - 10, startAngle: 3 * .pi / 2, endAngle: -.pi / 2, clockwise: true)
            context.setStrokeColor(color.cgColor)
            context.setLineWidth(10)
            context.setLineCap(.round)
            context.strokePath()
        })
    }
}
