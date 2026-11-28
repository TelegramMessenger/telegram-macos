import Foundation
import FlatBuffers
import FlatSerialization

public struct ItemCollectionItemIndex: Equatable {
    public let index: Int32
    public let id: Int64
}

public protocol ItemCollectionItem {}

public final class MemoryBuffer: Equatable {
    let data: Data
    init(data: Data) { self.data = data }
    public func withDataNoCopy(_ f: (Data) -> Void) { f(data) }
    public static func == (lhs: MemoryBuffer, rhs: MemoryBuffer) -> Bool { lhs.data == rhs.data }
}

public final class PostboxDecoder {
    let data: Data
    init(data: Data) { self.data = data }
    public func decodeInt32ForKey(_ key: String, orElse: Int32) -> Int32 { orElse }
    public func decodeInt64ForKey(_ key: String, orElse: Int64) -> Int64 { orElse }
    public func decodeDataForKey(_ key: String) -> Data? { data }
    public func decodeObjectForKey(_ key: String) -> Any? { nil }
    public func decodeBytesArrayForKey(_ key: String) -> [MemoryBuffer] { [] }
}

public final class PostboxEncoder {
    var data: Data?
    public func encodeInt32(_ value: Int32, forKey: String) {}
    public func encodeInt64(_ value: Int64, forKey: String) {}
    public func encodeData(_ value: Data, forKey: String) { data = value }
    public func encodeBytesArray(_ value: [MemoryBuffer], forKey: String) {}
}

public final class TelegramMediaFile: Equatable {
    let id: Int64
    let mimeType: String
    init(id: Int64 = 42, mimeType: String = "application/x-tgsticker") {
        self.id = id
        self.mimeType = mimeType
    }
    public init(flatBuffersObject: TelegramCore_TelegramMediaFile) throws {
        id = flatBuffersObject.fileId.id
        mimeType = flatBuffersObject.mimeType
    }
    public func encodeToFlatBuffers(builder: inout FlatBufferBuilder) -> Offset {
        let mimeType = builder.create(string: mimeType)
        let local = TelegramCore_TelegramMediaResource_LocalFileMediaResource.createTelegramMediaResource_LocalFileMediaResource(&builder, fileId: id)
        let resource = TelegramCore_TelegramMediaResource.createTelegramMediaResource(&builder, valueType: .telegrammediaresourceLocalfilemediaresource, valueOffset: local)
        return TelegramCore_TelegramMediaFile.createTelegramMediaFile(&builder, fileId: TelegramCore_MediaId(namespace: 1, id: id), resourceOffset: resource, mimeTypeOffset: mimeType, size: 4096)
    }
    public static func == (lhs: TelegramMediaFile, rhs: TelegramMediaFile) -> Bool { lhs.id == rhs.id && lhs.mimeType == rhs.mimeType }
}

public func FlatBuffers_getRoot<T: FlatBufferObject & Verifiable>(byteBuffer: inout ByteBuffer) -> T {
    return try! getCheckedRoot(byteBuffer: &byteBuffer)
}
