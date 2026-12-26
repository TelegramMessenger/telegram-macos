import Foundation
import PlatformServices

public struct WindowsRect: MonitorRect {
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

    package func intersection(_ other: WindowsRect) -> WindowsRect {
        WindowsRect(left: max(left, other.left), top: max(top, other.top), right: min(right, other.right), bottom: min(bottom, other.bottom))
    }

    func contains(x: Int, y: Int) -> Bool {
        x >= left && x < right && y >= top && y < bottom
    }

    func nearestPixel(x: Int, y: Int) -> (x: Int, y: Int) {
        (min(max(x, left), right - 1), min(max(y, top), bottom - 1))
    }
}

public typealias WindowsMonitor = PlatformMonitor<WindowsRect>

public extension PlatformMonitor where Rect == WindowsRect {
    var devicePath: String { identifier }

    init(devicePath: String, bounds: WindowsRect, workArea: WindowsRect, dpi: Int, refreshRate: Double, isPrimary: Bool, color: DesktopDisplayColor = .unknown) {
        self.init(identifier: devicePath, bounds: bounds, workArea: workArea, scale: CGFloat(dpi) / 96, refreshRate: refreshRate, isPrimary: isPrimary, color: color)
    }
}

public extension DesktopDisplayColor {
    static func composited(peakLuminance: Double, sdrWhiteLevel: UInt32) -> DesktopDisplayColor {
        composited(peakLuminance: peakLuminance, whiteLuminance: Double(sdrWhiteLevel) * 80 / 1000)
    }
}
