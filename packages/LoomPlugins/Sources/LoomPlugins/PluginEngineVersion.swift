import Foundation
import LoomCore

struct LoomPluginEngineNeed: Equatable {
    let version: LoomPluginVersion
    let feature: String
}

extension LoomPluginEngine {
    static func needs(_ package: LoomPluginPackage) -> [LoomPluginEngineNeed] {
        let manifest = package.manifest
        let grants = manifest.requestedGrants
        let manifestChecks: [(Bool, LoomPluginVersion, String)] = [
            (manifest.emptyChatEntry != nil, pageExtras, "an emptyChat entry"),
            (manifest.extensions.contains { $0.keepInNavigation != nil }, pageExtras, "keepInNavigation"),
            (manifest.bot != nil || grants.contains(LoomPluginManifest.botPermission), bot, "the manifest's bot and bot.call"),
            (grants.contains(LoomPluginManifest.sharePermission), characters, "the share permission"),
            (grants.contains(LoomPluginManifest.paymentsPermission), payments, "the payments permission"),
            (!manifest.socketAllowlist.isEmpty, realtime, "socket permissions"),
            (manifest.bot?.longPoll != nil, realtime, "bot.longPoll")
        ]
        var needs = manifestChecks.compactMap { used, version, feature in
            used ? LoomPluginEngineNeed(version: version, feature: feature) : nil
        }
        needs += package.overruns(.initial).map { .init(version: characters, feature: $0) }

        let messages = LoomPluginPackage.messageDocuments(manifest)
        for id in manifest.documents.keys.sorted() where !messages.contains(id) {
            guard let document = package.document(id) else { continue }
            let isForeground = manifest.extensions.contains { $0.document == id && !$0.point.background && $0.point != .overlay }
            for feature in document.engineFeatures where isForeground || feature.name != "Particles" {
                needs.append(.init(version: try! LoomPluginVersion(feature.version), feature: "\(feature.name) in \(id)"))
            }
        }
        return needs
    }

    package static func check(_ package: LoomPluginPackage) throws {
        let declared = package.manifest.minimumEngineVersion
        let missing = needs(package).filter { $0.version > declared }
        guard let highest = missing.map(\.version).max() else { return }
        let features = missing.sorted { $0.version > $1.version }.map { "\($0.feature) (\($0.version))" }.joined(separator: ", ")
        throw LoomPluginError.invalid("minimumEngineVersion is \(declared), but the plugin uses \(features). Set \"minimumEngineVersion\": \"\(highest)\" so older Telegram versions refuse it with \"Update Telegram\" instead of breaking.")
    }
}
