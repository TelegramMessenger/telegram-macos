import Foundation
import LoomCompilerXPC
import LoomCore
import LoomStore
import LoomTelegramAPI
import LoomUI
import PlatformMac
import PlatformServices

public struct LoomPluginGalleryPreview {
    public let context: LoomUIContext
    public let images: LoomImageSource
    public fileprivate(set) var initialState: [String: Value]
    public let moduleResolver: LoomModuleResolver
}

public enum LoomPluginGallery {
    private static let fixtureMessage = LoomPluginMessage(peer: LoomPluginPeer(namespace: 2, id: 42), namespace: 0, id: 7)

    public static func preview(manifest: LoomPluginManifest, files: [String: Data], localizations: [String: [String: String]]? = nil,
                               entryID: String?, documentPath: String, storeID: String,
                               theme: LoomTheme, locale: Locale = Locale(identifier: "en"), backend: TelegramReadBackend? = nil,
                               payload: String = "", arguments: String = "", simulatesApproval: Bool = true) -> LoomPluginGalleryPreview {
        let store = LoomStore(backend: LoomStoreMemoryBackend())
        let ns = LoomStoreNamespace.document(id: storeID, publisher: .content(hash: "demo", scope: "gallery"))
        let ready = DispatchSemaphore(value: 0)
        store.prepare(ns) { ready.signal() }
        _ = ready.wait(timeout: .now() + 2)

        let requested = manifest.requestedGrants
        let grants = requested.sorted()
        let libraries = LoomLibraries([LoomPluginLibraries.plugin, LoomPluginLibraries.network, LoomPluginLibraries.bot, LoomPluginLibraries.socket])
            .merged(with: .standard)
            .merged(with: LoomStoreLibrary.make(store.session(ns)))
            .merged(with: TelegramReadLibrary.make(backend: backend ?? TelegramReadMockBackend(mode: .populated),
                                                   grants: Set(grants.map(TelegramReadPermission.init(rawValue:))),
                                                   limits: TelegramReadLimits(concurrent: 4, burst: 8, startsPerSecond: 3)))

        libraries.implementSource("plugin.grants") { _, _, emit in emit(.list(grants.map(Value.string))); return {} }
        libraries.implementSource("plugin.scheduledNotifications") { _, _, emit in emit(.list([])); return {} }
        for name in ["plugin.request", "plugin.confirm", "plugin.openChat", "plugin.openURL", "plugin.share",
                     "plugin.notify", "plugin.scheduleNotification", "plugin.authorizeMuteSchedule"] {
            libraries.implementAsync(name) { _, call in call.reply(.bool(simulatesApproval)) }
        }
        for name in ["plugin.openPanel", "plugin.openPage", "plugin.openModal", "plugin.copyText",
                     "plugin.notify", "plugin.cancelNotification", "plugin.setBadge"] {
            libraries.implementAction(name) { _, _ in }
        }
        libraries.implementAsync("plugin.snapshot") { _, call in call.reply(simulatesApproval ? .string("snapshot-preview") : .null) }
        libraries.implementAsync("plugin.pay") { _, call in call.reply(.string((simulatesApproval ? LoomPluginPaymentStatus.paid : .cancelled).rawValue)) }
        libraries.implementAsync("network.get") { _, call in call.fail(.string("networkDenied")) }

        let table = localizations.map { LoomPluginPackage.localizedTable($0, locale: locale) }
            ?? LoomPluginPackage.localizedTable(files: files, locale: locale)
        let context = LoomPluginSession.makeUIContext(theme: theme, table: table, locale: locale, libraries: libraries)
        let entry = manifest.extensions.first { $0.id == entryID } ?? manifest.extensions[0]
        let pluginContext = LoomPluginContext.fixture(for: entry, message: fixtureMessage, linkPayload: payload, commandArguments: arguments)
        let resolver = LoomPluginPackage.moduleResolver(
            files: files, fallbackImporter: documentPath,
            invalidPath: { LoomCompilation.Failure(message: "Invalid plugin module path") },
            missing: { LoomCompilation.Failure(message: "Missing plugin module \($0)") }
        )
        return LoomPluginGalleryPreview(
            context: context,
            images: LoomPluginImages(files: files, hostProvider: LoomPluginFixtureImages.gallery, canSeePeer: { _ in true }, allows: { requested.contains($0) }),
            initialState: ["context": pluginContext.value { requested.contains($0) }],
            moduleResolver: resolver
        )
    }
}

package final class LoomPluginFixtureImages: LoomPluginHostImageProvider {
    static let gallery = LoomPluginFixtureImages(marked: false)
    private let marked: Bool
    package init(marked: Bool) { self.marked = marked }

    private static let palette: [(Double, Double, Double)] = [
        (0.20, 0.56, 0.96), (0.31, 0.72, 0.45), (0.93, 0.52, 0.22),
        (0.60, 0.38, 0.90), (0.88, 0.34, 0.44), (0.18, 0.68, 0.76)
    ]

    package func loadHostImage(_ handle: LoomPluginImageHandle, maxPixelSize: Int, completion: @escaping (CGImage?) -> Void) -> LoomImageRequest? {
        let key = handle.key, side = min(128, max(32, maxPixelSize))
        let hash = key.utf8.reduce(5381) { (($0 << 5) &+ $0) &+ Int($1) }
        let color = Self.palette[Int(UInt(bitPattern: hash) % UInt(Self.palette.count))]
        let isPeer = key.hasPrefix("peer:")
        let center = Double(side) * 0.5
        let outerSquared = center * center
        let innerRadius = Double(side) * 0.25
        let innerSquared = innerRadius * innerRadius
        let markAlpha = 0.24
        var bytes = [UInt8](repeating: 0, count: side * side * 4)
        for y in 0 ..< side {
            let dy = Double(y) + 0.5 - center
            let dySquared = dy * dy
            let rowOffset = y * side * 4
            for x in 0 ..< side {
                let dx = Double(x) + 0.5 - center
                let distSquared = dx * dx + dySquared
                var red = 0.0
                var green = 0.0
                var blue = 0.0
                var alpha = 0.0
                if !isPeer || distSquared <= outerSquared {
                    red = color.0
                    green = color.1
                    blue = color.2
                    alpha = 1.0
                }
                if marked && distSquared <= innerSquared {
                    let keep = 1.0 - markAlpha
                    red = markAlpha + red * keep
                    green = markAlpha + green * keep
                    blue = markAlpha + blue * keep
                    alpha = markAlpha + alpha * keep
                }
                let offset = rowOffset + x * 4
                bytes[offset] = UInt8(min(255, max(0, Int((red * 255.0).rounded()))))
                bytes[offset + 1] = UInt8(min(255, max(0, Int((green * 255.0).rounded()))))
                bytes[offset + 2] = UInt8(min(255, max(0, Int((blue * 255.0).rounded()))))
                bytes[offset + 3] = UInt8(min(255, max(0, Int((alpha * 255.0).rounded()))))
            }
        }
        completion(PlatformImage(width: side, height: side, pixels: PlatformPixels(premultipliedRGBA: Data(bytes), colorSpace: .sRGB))?.cgImage)
        return nil
    }
}
