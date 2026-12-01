import AppKit
public typealias UIImage = NSImage
public extension NSImage {
    enum Orientation { case up, down }
    convenience init(cgImage: CGImage, scale: CGFloat, orientation: Orientation) {
        self.init(cgImage: cgImage, size: CGSize(width: cgImage.width, height: cgImage.height))
    }
}
