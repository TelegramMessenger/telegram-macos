import AppKit
import ImageDecodeXPC
import Postbox

public final class Dock {
    private static let iconQueue = DispatchQueue(label: "org.telegram.custom-app-icon", qos: .utility)
    private static var iconUpdate: DispatchWorkItem?
    private static var appliedPath: String?
    private static var hasAppliedIcon = false
    private static var generation: UInt64 = 0

    public static func setCustomAppIcon(path: String?) {
        assert(Thread.isMainThread)

        generation &+= 1
        let currentGeneration = generation
        if hasAppliedIcon && appliedPath == path {
            return
        }
        if let path {
            iconQueue.async {
                let image = MediaBoxContent.read(path: path).flatMap { NSImage(isolatedData: $0) }
                DispatchQueue.main.async {
                    guard currentGeneration == generation, let image else { return }
                    apply(image: image, path: path)
                }
            }
        } else {
            apply(image: nil, path: nil)
        }
    }

    private static func apply(image: NSImage?, path: String?) {
        NSApplication.shared.applicationIconImage = image
        appliedPath = path
        hasAppliedIcon = true

        iconUpdate?.cancel()
        let bundlePath = Bundle.main.bundlePath
        let persistentImage = image?.copy() as? NSImage
        let update = DispatchWorkItem {
            if !NSWorkspace.shared.setIcon(persistentImage, forFile: bundlePath, options: []) {
                NSLog("Failed to persist the custom application icon at %@", bundlePath)
            }
        }
        iconUpdate = update
        iconQueue.async(execute: update)
    }
}
