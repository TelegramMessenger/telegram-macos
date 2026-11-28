import Foundation

public struct DocumentMarkdownLockdown: Equatable {
    public let imageWithAlt: String
    public let image: String

    public init(imageWithAlt: String, image: String) {
        self.imageWithAlt = imageWithAlt
        self.image = image
    }

    public var isValid: Bool {
        imageWithAlt.utf8.count <= 4096 && image.utf8.count <= 4096
    }
}
