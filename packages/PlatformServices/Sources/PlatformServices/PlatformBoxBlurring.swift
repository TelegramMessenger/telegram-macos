public protocol PlatformBoxBlurring: AnyObject {
    func boxBlurredImage<Image: AnyObject>(_ image: Image, boxSize: UInt32, iterations: Int) -> Image?
}
