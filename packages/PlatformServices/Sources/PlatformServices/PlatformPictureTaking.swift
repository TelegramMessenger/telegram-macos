import Foundation

public protocol PlatformPictureTaking: AnyObject {
    func takePicture(maximumSize: CGSize, for window: AnyObject, appearance: PlatformAppearance, willPresent: (AnyObject) -> Void,
                     completion: @escaping (AnyObject, PlatformImage?) -> Void)
}
