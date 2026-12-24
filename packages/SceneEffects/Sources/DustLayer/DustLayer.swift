import Foundation
import InputDataUI
import LoomCore
import LoomUI
import PlatformServices

public final class DustLayer {
    public static let isAvailable = AppleChip.generation >= 2 && LoomShaders.isAvailable
    private static let documentID = "scene.dust"
    private static var running: [ObjectIdentifier: DustLayer] = [:]

    let host: LoomLayerHost
    private let images = SceneSnapshots()
    private weak var content: PlatformHost?
    private var counter = 0
    public var layer: LoomLayerHostRootLayer { host.layer }
    public var becameEmpty: (() -> Void)?

    init?(content: PlatformHost, scale: CGFloat) {
        let size = content.bounds.size
        let state: [String: Value] = ["width": .double(Double(size.width)), "height": .double(Double(size.height))]
        guard let host = SceneOverlay.host(Self.documentID, state: state, in: content, scale: scale, images: images) else { return nil }
        self.host = host
        self.content = content
        host.onEmit = { [weak self] name, arguments in
            guard let self else { return }
            switch name {
            case "gone":
                if let key = arguments.first?.asString { self.images[key] = nil }
            case "empty":
                Self.running[ObjectIdentifier(self)] = nil
                self.becameEmpty?()
            default:
                break
            }
        }
    }

    @discardableResult
    public func addItem(frame: CGRect, image: LoomPixelImage) -> Bool {
        guard Self.isAvailable, !Platform.current.accessibility.reduceMotion, frame.width >= 1, frame.height >= 1, frame.width.isFinite, frame.height.isFinite else { return false }
        counter += 1
        let key = "dust.\(counter)"
        images[key] = image
        let y = content?.isFlipped != false ? frame.minY : host.size.height - frame.maxY
        let arguments: [Value] = [.string(key), .double(Double(frame.minX)), .double(Double(y)), .double(Double(frame.width)), .double(Double(frame.height)),
                                  .double(ProcessInfo.processInfo.systemUptime)]
        guard host.handle("add", arguments) else {
            images[key] = nil
            return false
        }
        Self.running[ObjectIdentifier(self)] = self
        host.updateNow()
        return true
    }

    func covers(_ host: PlatformHost) -> Bool { content === host && layer.superlayer != nil }
}

public func ApplyDustAnimation(in window: PlatformWindow, frame: CGRect, image: LoomPixelImage, superview: DustLayer? = nil) -> DustLayer? {
    applyDustAnimations(in: window, superview: superview) { dust in
        guard let content = window.contentHost else { return false }
        return dust.addItem(frame: content.rect(frame, fromHost: nil), image: image)
    }
}

public func ApplyDustAnimations(for views: [LoomView], superview: DustLayer? = nil) -> DustLayer? {
    guard let window = views.first?.hostWindow else { return nil }
    return applyDustAnimations(in: window, superview: superview) { dust in
        var started = false
        for source in views where source.hostWindow === window {
            if let image = source.snapshotPicture(in: source.bounds), dust.addItem(frame: source.rect(source.bounds, toHost: window.contentHost), image: image) {
                started = true
            }
        }
        return started
    }
}

private func applyDustAnimations(in window: PlatformWindow, superview: DustLayer?, add: (DustLayer) -> Bool) -> DustLayer? {
    guard DustLayer.isAvailable, let content = window.contentHost else { return nil }
    let existing = superview.flatMap { $0.covers(content) ? $0 : nil }
    guard let dust = existing ?? DustLayer(content: content, scale: window.backingScaleFactor) else { return nil }
    if existing == nil {
        guard Hosts.current.overlay(dust.layer, on: content) else { return nil }
        dust.becameEmpty = { [weak dust] in dust?.layer.removeFromSuperlayer() }
    }
    guard add(dust) else {
        if existing == nil { dust.layer.removeFromSuperlayer() }
        return nil
    }
    return dust
}
