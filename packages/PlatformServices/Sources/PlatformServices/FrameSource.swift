import Foundation

public enum FrameSourceKind: UInt8, Hashable, Sendable {
    case lottie = 0
    case videoWebm = 1
    case stillImage = 2
    case auto = 3
}

public struct FrameSourceColor: Hashable, Sendable {
    public let red: Double
    public let green: Double
    public let blue: Double

    public init(red: Double, green: Double, blue: Double) {
        self.red = red
        self.green = green
        self.blue = blue
    }
}

public struct FrameSourceKeyPathColor: Hashable, Sendable {
    public let keyPath: String
    public let color: FrameSourceColor

    public init(keyPath: String, color: FrameSourceColor) {
        self.keyPath = keyPath
        self.color = color
    }
}

public struct FrameSourceDescriptor: Hashable, Sendable {
    public let kind: FrameSourceKind
    public let contentId: String
    public let tintable: Bool
    public let fitzModifier: Int32?
    public let baseColor: FrameSourceColor?
    public let keyPathColors: [FrameSourceKeyPathColor]
    public let mirror: Bool

    public init(kind: FrameSourceKind = .lottie, contentId: String, tintable: Bool = false, fitzModifier: Int32? = nil,
                baseColor: FrameSourceColor? = nil, keyPathColors: [FrameSourceKeyPathColor] = [], mirror: Bool = false) {
        self.kind = kind
        self.contentId = contentId
        self.tintable = tintable
        self.fitzModifier = fitzModifier
        self.baseColor = baseColor
        self.keyPathColors = keyPathColors
        self.mirror = mirror
    }
}

public struct FrameSourceInfo: Equatable, Sendable {
    public let width: Int32
    public let height: Int32
    public let frames: Int?
    public let rate: Int32
    public let tintable: Bool

    public init(width: Int32, height: Int32, frames: Int?, rate: Int32, tintable: Bool) {
        self.width = width
        self.height = height
        self.frames = frames
        self.rate = rate
        self.tintable = tintable
    }
}

public struct FrameSourcePixels: Equatable, Sendable {
    public let rowBytes: Int
    public let bytes: Data
    public let isLast: Bool

    public init(rowBytes: Int, bytes: Data, isLast: Bool = false) {
        self.rowBytes = rowBytes
        self.bytes = bytes
        self.isLast = isLast
    }
}

public enum FrameSourceFailure: UInt8, Error, Equatable, Sendable {
    case unknownKey = 1
    case invalidRequest = 2
    case loadFailed = 3
    case helperLost = 4
    case invalidReply = 5
    case unsupportedVideo = 6
}

public final class FrameSourceRegistration {
    public let key: String
    private let lock = NSLock()
    private var onRelease: (() -> Void)?

    public init(key: String, onRelease: @escaping () -> Void) {
        self.key = key
        self.onRelease = onRelease
    }

    deinit { cancel() }

    public func cancel() {
        let release = lock.withLock { () -> (() -> Void)? in
            defer { onRelease = nil }
            return onRelease
        }
        release?()
    }
}

public struct FrameSourceLoaded: Equatable, Sendable {
    public let data: Data
    public let tintable: Bool?
    public let kind: FrameSourceKind?
    public let path: String?

    public init(data: Data, tintable: Bool? = nil, kind: FrameSourceKind? = nil, path: String? = nil) {
        self.data = data
        self.tintable = tintable
        self.kind = kind
        self.path = path
    }
}

public typealias FrameSourceLoader = (@escaping (FrameSourceLoaded?) -> Void) -> (() -> Void)?

public typealias FrameSourceOutline = (@escaping (Data?, CGSize) -> Void) -> (() -> Void)?

public struct FrameSourceResolved {
    public let outline: FrameSourceOutline?
    public let descriptor: FrameSourceDescriptor
    public let load: FrameSourceLoader

    public init(descriptor: FrameSourceDescriptor, outline: FrameSourceOutline? = nil, load: @escaping FrameSourceLoader) {
        self.outline = outline
        self.descriptor = descriptor
        self.load = load
    }
}

public protocol FrameSourceSink: AnyObject {
    func opened(_ key: String, info: FrameSourceInfo)
    func openFailed(_ key: String, reason: FrameSourceFailure)
    func frames(_ request: UInt64, pixels: FrameSourcePixels)
    func framesFailed(_ request: UInt64, reason: FrameSourceFailure)
}

public protocol FrameSourceProviding: AnyObject {
    func register(_ source: FrameSourceResolved) -> FrameSourceRegistration?
    func outline(_ key: String) -> FrameSourceOutline?
    func register(_ descriptor: FrameSourceDescriptor, load: @escaping FrameSourceLoader) -> FrameSourceRegistration?
    func resolve(_ prefix: String, _ resolver: @escaping (String) -> FrameSourceResolved?)
    func open(_ key: String)
    func frames(_ request: UInt64, key: String, first: Int, count: Int, step: Int, width: Int32, height: Int32)
    func frames(_ request: UInt64, key: String, first: Int, count: Int, step: Int, width: Int32, height: Int32, cache: Bool)
    func close(_ key: String)
    func park(_ key: String)
    func attach(_ sink: FrameSourceSink?)
    func detach(_ sink: FrameSourceSink)
}

public extension FrameSourceProviding {
    func register(_ source: FrameSourceResolved) -> FrameSourceRegistration? { register(source.descriptor, load: source.load) }
    func outline(_ key: String) -> FrameSourceOutline? { nil }
    func frames(_ request: UInt64, key: String, first: Int, count: Int, step: Int, width: Int32, height: Int32, cache: Bool) {
        frames(request, key: key, first: first, count: count, step: step, width: width, height: height)
    }

    func park(_ key: String) {}
    func detach(_ sink: FrameSourceSink) {}
}

public enum FrameSource {
    private static let lock = NSLock()
    private static var installed: FrameSourceProviding?
    public static var shared: FrameSourceProviding? { lock.withLock { installed } }
    public static func install(_ source: FrameSourceProviding?) { lock.withLock { installed = source } }
}
