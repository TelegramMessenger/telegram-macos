import AppKit
import Foundation
import ImageIO
@_spi(LoomTools) import Loom3D
import LoomCore
@_spi(LoomTools) import LoomUI

public struct LoomPluginShareRequest {
    public let pluginName: String
    public let image: Data?
    public let preview: CGImage?
    public let text: String
    public let url: URL?
    public let peer: LoomPluginPeer?

    public var caption: String {
        [text, url?.absoluteString ?? ""].filter { !$0.isEmpty }.joined(separator: "\n")
    }

    static let fields: Set<String> = ["image", "text", "url", "peer"]

    init(pluginName: String, image: Data?, preview: CGImage?, text: String, url: URL?, peer: LoomPluginPeer?) {
        self.pluginName = pluginName
        self.image = image
        self.preview = preview
        self.text = text
        self.url = url
        self.peer = peer
    }

    static func preselection(_ value: Value?, allowed: (LoomPluginPeer) -> Bool) -> LoomPluginPeer? {
        guard let raw = value?.asString, raw.utf8.count <= 32, let peer = LoomPluginPeer(raw), allowed(peer) else { return nil }
        return peer
    }

    init?(_ content: Value, pluginName: String, snapshot: (String) -> LoomPluginSnapshot?, peer allowsPeer: (LoomPluginPeer) -> Bool) {
        guard case let .record(record) = content, record.keys.allSatisfy(Self.fields.contains) else { return nil }
        var found: LoomPluginSnapshot?
        switch record["image"] ?? .null {
        case .null:
            found = nil
        case let value:
            guard let handle = value.asString else { return nil }
            if !handle.isEmpty {
                guard handle.utf8.count <= 64, let item = snapshot(handle) else { return nil }
                found = item
            }
        }
        var text = ""
        switch record["text"] ?? .null {
        case .null:
            break
        case let value:
            guard let raw = value.asString else { return nil }
            let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
            guard trimmed.isEmpty || LoomPluginManifest.multilineDisplay(trimmed, limit: LoomPluginLimits.shareTextBytes) else { return nil }
            text = trimmed
        }
        var link: URL?
        switch record["url"] ?? .null {
        case .null:
            break
        case let value:
            guard let raw = value.asString else { return nil }
            if !raw.isEmpty {
                guard raw.utf8.count <= LoomPluginLimits.shareURLBytes, let url = LoomPluginRuntime.validatedExternalURL(raw),
                      url.scheme?.lowercased() == "https" else { return nil }
                link = url
            }
        }
        guard found != nil || !text.isEmpty || link != nil else { return nil }
        self.init(pluginName: pluginName, image: found?.png, preview: found?.preview, text: text, url: link,
                  peer: Self.preselection(record["peer"], allowed: allowsPeer))
    }
}

struct LoomPluginSnapshot {
    let handle: String
    let pluginID: String
    let digest: String
    let png: Data
    let preview: CGImage
    let created: TimeInterval
}

final class LoomPluginSnapshotStore {
    private(set) var items: [LoomPluginSnapshot] = []
    private var lastCapture: [String: TimeInterval] = [:]
    private var capturing = Set<String>()

    func admits(plugin id: String, now: TimeInterval) -> Bool {
        !capturing.contains(id) && now - (lastCapture[id] ?? -.infinity) >= LoomPluginLimits.snapshotInterval
    }

    func begin(plugin id: String, now: TimeInterval) {
        capturing.insert(id)
        lastCapture[id] = now
    }

    func end(plugin id: String) {
        capturing.remove(id)
    }

    func insert(_ png: Data, preview: CGImage, plugin id: String, digest: String, now: TimeInterval) -> String {
        purge(now: now)
        let handle = "snapshot-" + UUID().uuidString.lowercased()
        items.append(LoomPluginSnapshot(handle: handle, pluginID: id, digest: digest, png: png, preview: preview, created: now))
        while items.lazy.filter({ $0.pluginID == id }).count > LoomPluginLimits.snapshotsPerPlugin,
              let oldest = items.firstIndex(where: { $0.pluginID == id }) {
            items.remove(at: oldest)
        }
        if items.count > LoomPluginLimits.snapshots { items.removeFirst(items.count - LoomPluginLimits.snapshots) }
        return handle
    }

    func item(_ handle: String, plugin id: String, digest: String, now: TimeInterval) -> LoomPluginSnapshot? {
        purge(now: now)
        return items.first { $0.handle == handle && $0.pluginID == id && $0.digest == digest }
    }

    func purge(now: TimeInterval) {
        items.removeAll { now - $0.created > LoomPluginLimits.snapshotLifetime }
    }

    func remove(plugin id: String) {
        items.removeAll { $0.pluginID == id }
        capturing.remove(id)
    }
}

enum LoomPluginSnapshotCapture {
    static func region(of view: LoomView, elementID: String?) -> CGRect? {
        let bounds = view.bounds
        var region = bounds
        if let elementID, !elementID.isEmpty {
            guard elementID.utf8.count <= 128, let element = view.element(withId: elementID), view.automationVisible(element) else { return nil }
            region = view.rect(of: element).intersection(bounds)
        }
        let minimum = LoomPluginLimits.snapshotMinimumSide
        guard !region.isNull, region.width.isFinite, region.height.isFinite, region.width >= minimum, region.height >= minimum else { return nil }
        return region
    }

    static func scale(region: CGRect, bounds: CGRect, requested: Double?, screen: Double) -> CGFloat? {
        let allowed = LoomPluginLimits.snapshotScale
        let wanted = requested.flatMap { $0.isFinite ? $0 : nil } ?? screen
        let clamped = min(max(wanted, allowed.lowerBound), allowed.upperBound)
        let longest = Double(max(region.width, region.height))
        let area = Double(bounds.width * bounds.height)
        guard longest > 0, area > 0 else { return nil }
        let scale = min(clamped, Double(LoomPluginLimits.snapshotPixelDimension) / longest,
                        (Double(LoomPluginLimits.snapshotRenderPixels) / area).squareRoot())
        guard scale.isFinite, scale > 0 else { return nil }
        return CGFloat(scale)
    }

    static func image(of view: LoomView, elementID: String?, scale requested: Double?) -> CGImage? {
        let bounds = view.bounds
        let screen = Double(view.window?.backingScaleFactor ?? NSScreen.main?.backingScaleFactor ?? 2)
        guard let region = region(of: view, elementID: elementID),
              let scale = scale(region: region, bounds: bounds, requested: requested, screen: screen) else { return nil }
        let render = { view.snapshotImage(scale: scale) }
        let rendered: CGImage?
        if let scene = view.plugin(LoomScenePlugin.self), scene.stats.metal {
            rendered = scene.withSnapshot(render) ?? nil
        } else {
            rendered = render()
        }
        guard let image = rendered, image.width > 0, image.height > 0 else { return nil }
        guard region != bounds else { return image }
        let effective = CGFloat(image.width) / bounds.width
        let top = view.isFlipped ? region.minY - bounds.minY : bounds.maxY - region.maxY
        let crop = CGRect(x: (region.minX - bounds.minX) * effective, y: top * effective,
                          width: region.width * effective, height: region.height * effective)
            .integral.intersection(CGRect(x: 0, y: 0, width: image.width, height: image.height))
        guard !crop.isNull, crop.width >= 1, crop.height >= 1 else { return nil }
        return image.cropping(to: crop)
    }

    static func preview(_ image: CGImage) -> CGImage? {
        let longest = CGFloat(max(image.width, image.height))
        let factor = min(1, CGFloat(LoomPluginLimits.snapshotPreviewDimension) / longest)
        let width = max(1, Int((CGFloat(image.width) * factor).rounded()))
        let height = max(1, Int((CGFloat(image.height) * factor).rounded()))
        guard let context = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
                                      space: CGColorSpace(name: CGColorSpace.sRGB) ?? CGColorSpaceCreateDeviceRGB(),
                                      bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
        context.interpolationQuality = .high
        context.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
        return context.makeImage()
    }

    static func png(_ image: CGImage) -> Data? {
        let data = NSMutableData()
        guard let destination = CGImageDestinationCreateWithData(data, "public.png" as CFString, 1, nil) else { return nil }
        CGImageDestinationAddImage(destination, image, nil)
        guard CGImageDestinationFinalize(destination) else { return nil }
        return data as Data
    }
}
