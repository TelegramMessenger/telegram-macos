import Foundation

public protocol DocumentGeometry {
    init(from container: inout UnkeyedDecodingContainer) throws
    func encode(to container: inout UnkeyedEncodingContainer) throws
}

@propertyWrapper
public struct DocumentCoded<Value: DocumentGeometry>: Codable {
    public var wrappedValue: Value

    public init(wrappedValue: Value) {
        self.wrappedValue = wrappedValue
    }

    public init(from decoder: Decoder) throws {
        var container = try decoder.unkeyedContainer()
        wrappedValue = try Value(from: &container)
    }

    public func encode(to encoder: Encoder) throws {
        var container = encoder.unkeyedContainer()
        try wrappedValue.encode(to: &container)
    }
}

extension CGPoint: DocumentGeometry {
    public init(from container: inout UnkeyedDecodingContainer) throws {
        self.init(x: try container.decode(Double.self), y: try container.decode(Double.self))
    }

    public func encode(to container: inout UnkeyedEncodingContainer) throws {
        try container.encode(Double(x))
        try container.encode(Double(y))
    }
}

extension CGSize: DocumentGeometry {
    public init(from container: inout UnkeyedDecodingContainer) throws {
        self.init(width: try container.decode(Double.self), height: try container.decode(Double.self))
    }

    public func encode(to container: inout UnkeyedEncodingContainer) throws {
        try container.encode(Double(width))
        try container.encode(Double(height))
    }
}

extension CGRect: DocumentGeometry {
    public init(from container: inout UnkeyedDecodingContainer) throws {
        self.init(origin: try container.decode(DocumentCoded<CGPoint>.self).wrappedValue, size: try container.decode(DocumentCoded<CGSize>.self).wrappedValue)
    }

    public func encode(to container: inout UnkeyedEncodingContainer) throws {
        try container.encode(DocumentCoded(wrappedValue: origin))
        try container.encode(DocumentCoded(wrappedValue: size))
    }
}
