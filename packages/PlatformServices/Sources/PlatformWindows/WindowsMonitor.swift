import Foundation
import PlatformServices

public struct WindowsRect: Equatable {
    public let left: Int
    public let top: Int
    public let right: Int
    public let bottom: Int

    public init(left: Int, top: Int, right: Int, bottom: Int) {
        self.left = left
        self.top = top
        self.right = right
        self.bottom = bottom
    }

    public var width: Int { max(0, right - left) }
    public var height: Int { max(0, bottom - top) }
    public var isEmpty: Bool { width == 0 || height == 0 }

    func intersection(_ other: WindowsRect) -> WindowsRect {
        WindowsRect(left: max(left, other.left), top: max(top, other.top), right: min(right, other.right), bottom: min(bottom, other.bottom))
    }

    func contains(x: Int, y: Int) -> Bool {
        x >= left && x < right && y >= top && y < bottom
    }

    func nearestPixel(x: Int, y: Int) -> (x: Int, y: Int) {
        (min(max(x, left), right - 1), min(max(y, top), bottom - 1))
    }
}

public struct WindowsMonitor: Equatable {
    public let devicePath: String
    public let bounds: WindowsRect
    public let workArea: WindowsRect
    public let scale: CGFloat
    public let framesPerSecond: Int
    public let isPrimary: Bool
    public let color: DesktopDisplayColor

    public init(devicePath: String, bounds: WindowsRect, workArea: WindowsRect, dpi: Int, refreshRate: Double, isPrimary: Bool, color: DesktopDisplayColor = .unknown) {
        let visible = workArea.intersection(bounds)
        self.devicePath = devicePath
        self.bounds = bounds
        self.workArea = visible.isEmpty ? bounds : visible
        self.scale = dpi > 0 ? CGFloat(dpi) / 96 : 1
        // Windows reports 0 or 1 for the default rate of the display hardware.
        self.framesPerSecond = refreshRate > 1 && refreshRate.isFinite ? Int(min(refreshRate, 1000).rounded()) : 60
        self.isPrimary = isPrimary
        self.color = color
    }
}

public extension DesktopDisplayColor {
    static func composited(peakLuminance: Double, sdrWhiteLevel: UInt32) -> DesktopDisplayColor {
        composited(peakLuminance: peakLuminance, whiteLuminance: Double(sdrWhiteLevel) * 80 / 1000)
    }
}
