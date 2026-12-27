import Foundation

public struct BlockID: Codable, Hashable {
    public var value: Int
    static var made = 1_000_000
    public static func generate() -> BlockID {
        made += 1
        return BlockID(value: made)
    }
}

public struct ParagraphBlock: Codable, Equatable {
    public var id: BlockID
    public var text: String = ""
    public var list: Int? = nil
}

public struct MediaBlock: Codable, Equatable {
    public var id: BlockID
}

public enum Block: Codable, Equatable {
    case paragraph(ParagraphBlock)
    case media(MediaBlock)
}

public struct RGBAColor: Codable, Equatable {
    public var value: Int
}

public enum TextAlignment: Codable, Equatable { case left, center, right }
public enum VerticalAlignment: Codable, Equatable { case top, middle, bottom }
