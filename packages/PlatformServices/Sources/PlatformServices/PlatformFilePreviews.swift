import Foundation

public struct PlatformFilePreview {
    public let file: URL
    public let title: String
    public let sourceFrame: () -> CGRect
    public let sourceImage: () -> PlatformImage?
    public let closed: () -> Void

    public init(file: URL, title: String, sourceFrame: @escaping () -> CGRect = { CGRect() }, sourceImage: @escaping () -> PlatformImage? = { nil },
                closed: @escaping () -> Void = {}) {
        (self.file, self.title) = (file, title)
        (self.sourceFrame, self.sourceImage, self.closed) = (sourceFrame, sourceImage, closed)
    }
}

public protocol PlatformFilePreviews: AnyObject {
    func show(_ preview: @escaping () -> PlatformFilePreview?)
    func hide()
}
