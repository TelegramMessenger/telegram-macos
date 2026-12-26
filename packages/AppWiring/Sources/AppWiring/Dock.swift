import Foundation
import ImageDecodeXPC
import PlatformServices
import Postbox

final class Dock {
    private final class Icon: PlatformApplicationIcon {
        let image: PlatformImage
        var size: CGSize { CGSize(width: image.width, height: image.height) }

        init(_ image: PlatformImage) { self.image = image }

        func bitmap(pixelSize: CGSize) -> PlatformImage? {
            pixelSize == size ? image : image.resized(width: Int(pixelSize.width), height: Int(pixelSize.height))
        }
    }

    private static let iconQueue = DispatchQueue(label: "org.telegram.custom-app-icon", qos: .utility)
    private static weak var iconUpdate: DispatchWorkItem?
    private static var appliedPath: String?
    private static var hasAppliedIcon = false
    private static let requestLock = NSLock()
    private static var pendingIcon: (path: String, name: String?)?
    private static var readScheduled = false
    private static var generation: UInt64 = 0

    static func cancelPendingIcon(unlessNamed name: String) {
        assert(Thread.isMainThread)
        requestLock.withLock {
            guard let pendingIcon, pendingIcon.name != name else { return }
            generation &+= 1
            self.pendingIcon = nil
        }
    }

    static func setCustomAppIcon(path: String?, name: String? = nil) {
        assert(Thread.isMainThread)

        let alreadyApplied = hasAppliedIcon && appliedPath == path
        let shouldSchedule = requestLock.withLock {
            if let path, pendingIcon?.path == path { return false }
            generation &+= 1
            pendingIcon = alreadyApplied ? nil : path.map { ($0, name) }
            guard pendingIcon != nil, !readScheduled else { return false }
            readScheduled = true
            return true
        }
        if shouldSchedule {
            iconQueue.async { readPendingIcon() }
        } else if path == nil && !alreadyApplied {
            apply(image: nil, path: nil)
        }
    }

    private static func readPendingIcon() {
        let (path, currentGeneration) = requestLock.withLock {
            readScheduled = false
            return (pendingIcon?.path, generation)
        }
        guard let path else { return }
        let image = MediaBoxContent.read(path: path).flatMap { isolatedRaster(data: $0) }
        DispatchQueue.main.async {
            guard currentGeneration == generation else { return }
            requestLock.withLock { pendingIcon = nil }
            guard let image else { return }
            apply(image: image, path: path)
        }
    }

    private static func apply(image: PlatformImage?, path: String?) {
        let icon = image.map(Icon.init)
        Platform.current.application.icon = icon
        appliedPath = path
        hasAppliedIcon = true

        iconUpdate?.cancel()
        let bundlePath = Bundle.main.bundlePath
        let update = DispatchWorkItem {
            if bundlePath.hasSuffix(".app"), !Platform.current.workspace.setIcon(icon, forFile: bundlePath) {
                NSLog("Failed to persist the custom application icon at %@", bundlePath)
            }
        }
        iconUpdate = update
        iconQueue.async {
            guard !update.isCancelled else { return }
            DispatchQueue.main.async {
                update.perform()
            }
        }
    }
}
