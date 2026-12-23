import Foundation

public enum DocumentRecognitionMode: Int32 {
    case text = 1, qr, textAndQR
}

private extension CGRect {
    var corners: [CGFloat] { [origin.x, origin.y, origin.x + size.width, origin.y + size.height] }
}

public struct DocumentRecognition: Codable {
    public enum Kind: String, Codable { case text, qr }
    public let kind: Kind
    public let text: String
    @DocumentCoded public private(set) var topLeft: CGPoint
    @DocumentCoded public private(set) var topRight: CGPoint
    @DocumentCoded public private(set) var bottomLeft: CGPoint
    @DocumentCoded public private(set) var bottomRight: CGPoint
    @DocumentCoded public private(set) var boundingBox: CGRect

    public init(kind: Kind, text: String, topLeft: CGPoint, topRight: CGPoint, bottomLeft: CGPoint, bottomRight: CGPoint, boundingBox: CGRect) {
        self.kind = kind
        self.text = text
        self.topLeft = topLeft
        self.topRight = topRight
        self.bottomLeft = bottomLeft
        self.bottomRight = bottomRight
        self.boundingBox = boundingBox
    }

    public var isValid: Bool {
        let values = [topLeft.x, topLeft.y, topRight.x, topRight.y, bottomLeft.x, bottomLeft.y, bottomRight.x, bottomRight.y] + boundingBox.corners
        return text.utf16.count <= DocumentLimits.maximumTextUnits && values.allSatisfy { $0.isFinite && $0 >= -0.01 && $0 <= 1.01 }
    }
}

public struct DocumentSubject: Codable {
    public let width: Int
    public let height: Int
    @DocumentCoded public private(set) var rect: CGRect

    public init(width: Int, height: Int, rect: CGRect) {
        self.width = width
        self.height = height
        self.rect = rect
    }

    public var isValid: Bool {
        return width > 0 && height > 0 && width <= DocumentLimits.maximumSubjectSide && height <= DocumentLimits.maximumSubjectSide && rect.corners.allSatisfy { $0.isFinite && $0 >= -0.01 && $0 <= 1.01 } && rect.size.width != 0 && rect.size.height != 0
    }
}
