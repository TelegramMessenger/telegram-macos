public struct DeltaFailure: Error, Equatable {
    public let message: [UInt8]

    public init(_ text: String) {
        message = Array(text.utf8)
    }

    init(_ message: [UInt8]) {
        self.message = message
    }

    public init(_ before: String, _ path: [UInt8], _ after: String) {
        message = Array(before.utf8) + path + Array(after.utf8)
    }

    public var text: String { String(decoding: message, as: UTF8.self) }
}

public struct DeltaLimits {
    public var entries = 100_000
    public var tableBytes = 64 << 20
    public var fileBytes = 1 << 30
    public var pathBytes = 1024
    public var nameBytes = 255

    public init() {}
}
