import Foundation

public struct PlatformTextMask {
    public let x: Int
    public let y: Int
    public let width: Int
    public let height: Int
    public let isRGBA: Bool
    public let bytes: [UInt8]

    public init(x: Int, y: Int, width: Int, height: Int, bytes: [UInt8], isRGBA: Bool = false) {
        self.isRGBA = isRGBA
        (self.x, self.y, self.width, self.height, self.bytes) = (x, y, width, height, bytes)
    }
}

public protocol PlatformFormulaText: AnyObject {
    func width(of text: String, size: CGFloat) -> CGFloat
    func mask(of text: String, size: CGFloat, scale: CGFloat, x: CGFloat, color: PlatformColor) -> PlatformTextMask?
    func readsRightToLeft(_ text: String) -> Bool
}

public extension Platform {
    private static let formulaTextLock = NSLock()
    private static var installedFormulaText: PlatformFormulaText?

    static var formulaText: PlatformFormulaText? {
        get { formulaTextLock.withLock { installedFormulaText } }
        set { formulaTextLock.withLock { installedFormulaText = newValue } }
    }
}
