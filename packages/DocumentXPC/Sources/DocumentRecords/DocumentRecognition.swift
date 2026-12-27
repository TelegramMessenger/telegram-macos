import Foundation
import TelegramRust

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

public extension DocumentSubject {
    static func instances(_ all: IndexSet, at point: CGPoint?, width: Int, height: Int, label: (Int, Int) -> Int) -> IndexSet {
        guard let point, (0 ... 1).contains(point.x), (0 ... 1).contains(point.y),
              DocumentLimits.validDimensions(width: width, height: height) else { return all }
        let x = min(width - 1, Int(point.x * CGFloat(width)))
        let y = min(height - 1, Int((1 - point.y) * CGFloat(height)))
        let selected = label(x, y)
        return selected > 0 && all.contains(selected) ? IndexSet(integer: selected) : all
    }

    static func crop(bgra: Data, width: Int, height: Int, bytesPerRow: Int) -> (subject: DocumentSubject, rgba: Data)? {
        guard DocumentLimits.validPixels(width: width, height: height, bytesPerRow: bytesPerRow),
              bgra.count >= height * bytesPerRow,
              width <= 0xFFFF, height <= 0xFFFF, bytesPerRow <= Int(UInt32.max) else { return nil }
        let header = UInt64(width) | (UInt64(height) << 16) | (UInt64(bytesPerRow) << 32)
        let pixels = [UInt8](bgra.prefix(height * bytesPerRow))
        guard let raw = telegram_document_records_crop(header, pixels, pixels.count).bytes, raw.count >= 40 else { return nil }
        func u32(_ at: Int) -> Int {
            Int(UInt32(raw[at]) | UInt32(raw[at + 1]) << 8 | UInt32(raw[at + 2]) << 16 | UInt32(raw[at + 3]) << 24)
        }
        func f64(_ at: Int) -> CGFloat {
            var bits: UInt64 = 0
            for i in 0 ..< 8 { bits |= UInt64(raw[at + i]) << (i * 8) }
            return CGFloat(Double(bitPattern: bits))
        }
        let rect = CGRect(origin: CGPoint(x: f64(8), y: f64(16)), size: CGSize(width: f64(24), height: f64(32)))
        let subject = DocumentSubject(width: u32(0), height: u32(4), rect: rect)
        return (subject, Data(raw[40...]))
    }
}
