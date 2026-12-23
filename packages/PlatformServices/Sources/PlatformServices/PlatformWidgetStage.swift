import Foundation

public protocol PlatformWidgetStage: AnyObject {
    var window: PlatformWindow { get }
    var rootLayer: AnyObject? { get }
    var content: PlatformHost { get }
    var contentFrame: CGRect { get }
    func applyCanvas(size: CGSize, scale: CGFloat)
    func setContentFrame(_ frame: CGRect)
    func windowPoint(_ point: CGPoint) -> CGPoint
    func hit(_ point: CGPoint) -> PlatformHost?
    func close()
}
