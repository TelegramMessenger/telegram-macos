import Accelerate
import AppKit
import BoundedMemory
import IOSurface
import PlatformServices

let widgetSRGBColorSpace = NSColorSpace.sRGB.cgColorSpace
private let widgetSRGBProfile = widgetSRGBColorSpace?.copyPropertyList()

extension IOSurface: @retroactive PlatformWidgetFrameSurface {
    public func setWidgetSRGB() {
        if let widgetSRGBProfile {
            setAttachment(widgetSRGBProfile, forKey: kIOSurfaceColorSpace as String)
        }
    }

    public func synchronize() -> Bool {
        guard lock(options: .readOnly, seed: nil) == KERN_SUCCESS else { return false }
        return unlock(options: .readOnly, seed: nil) == KERN_SUCCESS
    }

    public func copyBytes(count: Int) -> Data? {
        guard lock(options: .readOnly, seed: nil) == KERN_SUCCESS else { return nil }
        defer { unlock(options: .readOnly, seed: nil) }
        return SurfaceBytes.copy(self, offset: 0, count: count)
    }

    public func zeroBytes() -> Bool {
        guard lock(options: [], seed: nil) == KERN_SUCCESS else { return false }
        let cleared = SurfaceBytes.zero(self)
        return unlock(options: [], seed: nil) == KERN_SUCCESS && cleared
    }

    public func applyColorMatrix(coefficients: [Int16], divisor: Int32) -> Bool {
        guard coefficients.count == 16, divisor != 0, planeCount == 0, bytesPerElement == 4 else { return false }
        let width = self.width
        let height = self.height
        let bytesPerRow = self.bytesPerRow
        guard width > 0, height > 0, bytesPerRow > 0, width <= bytesPerRow / 4 else { return false }
        let (length, overflow) = bytesPerRow.multipliedReportingOverflow(by: height)
        guard !overflow, length <= allocationSize else { return false }
        guard lock(options: [], seed: nil) == KERN_SUCCESS else { return false }
        var pixels = vImage_Buffer(data: baseAddress, height: vImagePixelCount(height), width: vImagePixelCount(width), rowBytes: bytesPerRow)
        let applied = vImageMatrixMultiply_ARGB8888(&pixels, &pixels, coefficients, divisor, nil, nil, vImage_Flags(kvImageNoFlags)) == kvImageNoError
        return unlock(options: [], seed: nil) == KERN_SUCCESS && applied
    }
}
