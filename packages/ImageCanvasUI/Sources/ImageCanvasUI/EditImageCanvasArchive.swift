import Foundation
import ImageDecodeXPC
import ImageIO

public enum EditImageCanvasArchive {
    private struct Painting: Codable {
        let action: EditImageDrawTouch.Action
        let lines: [CGPoint]
        let canvasSize: CGSize
        let color: EditImageCanvasColor
        let width: CGFloat

        init(_ touch: EditImageDrawTouch) {
            action = touch.action
            lines = touch.lines
            canvasSize = touch.canvasSize
            color = EditImageCanvasColor(touch.color)
            width = touch.width
        }

        var touch: EditImageDrawTouch {
            return EditImageDrawTouch(action: action, lines: lines, canvasSize: canvasSize, color: color.platformColor, width: width)
        }
    }

    private struct Snapshot: Codable {
        let paintings: [Painting]
        let entities: [EditImageCanvasEntity]
    }

    public static func encode(paintings: [EditImageDrawTouch], entities: [EditImageCanvasEntity]) throws -> Data {
        let encoder = PropertyListEncoder()
        encoder.outputFormat = .binary
        return try encoder.encode(Snapshot(paintings: paintings.map(Painting.init), entities: entities))
    }

    public static func decode(_ data: Data) throws -> (paintings: [EditImageDrawTouch], entities: [EditImageCanvasEntity]) {
        let snapshot = try PropertyListDecoder().decode(Snapshot.self, from: data)
        return (snapshot.paintings.map(\.touch), snapshot.entities)
    }
}

extension EditImageCanvasEntity.Sticker {
    private enum CodingKeys: String, CodingKey {
        case image, baseSize, fileId, animation, isCameraInset
    }

    public init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        let encodedImage = try values.decode(Data.self, forKey: .image)
        guard let image = isolatedCGImage(data: encodedImage, preservingSourceColorSpace: true) else {
            throw DecodingError.dataCorruptedError(forKey: .image, in: values, debugDescription: "Invalid sticker image")
        }
        self.init(image: image, baseSize: try values.decode(CGSize.self, forKey: .baseSize),
            fileId: try values.decodeIfPresent(Int64.self, forKey: .fileId),
            animation: try values.decodeIfPresent(EditImageCanvasStickerAnimation.self, forKey: .animation),
            isCameraInset: try values.decodeIfPresent(Bool.self, forKey: .isCameraInset) ?? false)
    }

    public func encode(to encoder: Encoder) throws {
        var values = encoder.container(keyedBy: CodingKeys.self)
        let encodedData = NSMutableData()
        let type = (image.bitmapInfo.contains(.floatComponents) ? "public.tiff" : "public.png") as CFString
        guard let destination = CGImageDestinationCreateWithData(encodedData, type, 1, nil) else {
            throw EncodingError.invalidValue(image, .init(codingPath: values.codingPath, debugDescription: "Invalid sticker image"))
        }
        CGImageDestinationAddImage(destination, image, nil)
        guard CGImageDestinationFinalize(destination) else {
            throw EncodingError.invalidValue(image, .init(codingPath: values.codingPath, debugDescription: "Invalid sticker image"))
        }
        let encodedImage = encodedData as Data
        try values.encode(encodedImage, forKey: .image)
        try values.encode(baseSize, forKey: .baseSize)
        try values.encodeIfPresent(fileId, forKey: .fileId)
        try values.encodeIfPresent(animation, forKey: .animation)
        if isCameraInset { try values.encode(true, forKey: .isCameraInset) }
    }
}
