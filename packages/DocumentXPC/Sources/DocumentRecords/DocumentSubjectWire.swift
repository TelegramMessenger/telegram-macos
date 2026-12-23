import Foundation

public enum DocumentColorSpaceRecord: Equatable {
    case device
    case named(String)
    case profile(Data)

    public static let maximumBytes = 1024 * 1024
    private static let deviceTag: UInt8 = 0
    private static let nameTag: UInt8 = 1
    private static let profileTag: UInt8 = 2

    public init?(data: Data) {
        guard let tag = data.first, data.count <= Self.maximumBytes else { return nil }
        let payload = data.dropFirst()
        switch tag {
        case Self.deviceTag:
            guard payload.isEmpty else { return nil }
            self = .device
        case Self.nameTag:
            guard let name = String(data: payload, encoding: .utf8) else { return nil }
            self = .named(name)
        case Self.profileTag:
            guard !payload.isEmpty else { return nil }
            self = .profile(Data(payload))
        default:
            return nil
        }
    }

    public var data: Data? {
        switch self {
        case .device:
            return Data([Self.deviceTag])
        case let .named(name):
            return Data([Self.nameTag]) + Data(name.utf8)
        case let .profile(bytes):
            return bytes.isEmpty || bytes.count >= Self.maximumBytes ? nil : Data([Self.profileTag]) + bytes
        }
    }
}

public enum DocumentSubjectWire {
    public static let maximumSide = DocumentLimits.maximumSubjectSide
    static let pixelFormat: UInt32 = 0x52474241

    public static func validInput(width: Int, height: Int) -> Bool {
        width > 0 && height > 0 && width <= maximumSide && height <= maximumSide
    }

    public static func validReply(_ subject: DocumentSubject, width: Int, height: Int, bytesPerRow: Int, maximumBytesPerRow: Int, format: UInt32) -> Bool {
        subject.isValid && format == pixelFormat && width == subject.width && height == subject.height && bytesPerRow <= maximumBytesPerRow
    }
}
