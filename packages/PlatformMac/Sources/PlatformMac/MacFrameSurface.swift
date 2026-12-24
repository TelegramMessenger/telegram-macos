import AppKit
import BoundedMemory
import IOSurface
import PlatformServices

private let widgetColorSpace = NSColorSpace.sRGB.cgColorSpace
private let widgetColorProfile = widgetColorSpace?.copyPropertyList()

extension IOSurface: @retroactive PlatformFrameSurface {
    public func setWidgetSRGB() {
        if let widgetColorProfile { setAttachment(widgetColorProfile, forKey: kIOSurfaceColorSpace as String) }
    }

    public func copyBytes(offset: Int, count: Int) -> Data? {
        guard lock(options: .readOnly, seed: nil) == KERN_SUCCESS else { return nil }
        defer { unlock(options: .readOnly, seed: nil) }
        return SurfaceBytes.copy(self, offset: offset, count: count)
    }

    public func zeroBytes() -> Bool {
        guard lock(options: [], seed: nil) == KERN_SUCCESS else { return false }
        let cleared = SurfaceBytes.zero(self)
        return unlock(options: [], seed: nil) == KERN_SUCCESS && cleared
    }

    public func synchronize() -> Bool {
        guard lock(options: .readOnly, seed: nil) == KERN_SUCCESS else { return false }
        return unlock(options: .readOnly, seed: nil) == KERN_SUCCESS
    }
}

extension MacCompositor {
    func makeFrameSurface(width: Int, height: Int, pixelFormat: UInt32) -> PlatformFrameSurface? {
        IOSurface(properties: [.width: width, .height: height, .bytesPerElement: 4, .pixelFormat: pixelFormat])
    }
}
