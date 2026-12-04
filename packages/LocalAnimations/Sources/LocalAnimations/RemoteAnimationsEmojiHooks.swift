import Foundation

public struct RemoteAnimationsEmojiHooks {
    public struct BundledOrdering {
        public let version: Int
        public let payload: Data
        public let validate: () throws -> Void

        public init(version: Int, payload: Data, validate: @escaping () throws -> Void) {
            self.version = version
            self.payload = payload
            self.validate = validate
        }
    }

    public var installedVersion: () -> Int
    public var maximumSize: () -> Int
    public var installRemoteOrdering: (Data, Data) throws -> Void
    public var bundledOrdering: () -> BundledOrdering?
    public var sign: (Data, Data) -> Data?
    public var verify: (Data, Data) -> Bool

    public init(
        installedVersion: @escaping () -> Int = { 0 },
        maximumSize: @escaping () -> Int = { 0 },
        installRemoteOrdering: @escaping (Data, Data) throws -> Void = { _, _ in },
        bundledOrdering: @escaping () -> BundledOrdering? = { nil },
        sign: @escaping (Data, Data) -> Data? = { _, _ in nil },
        verify: @escaping (Data, Data) -> Bool = { _, _ in false }
    ) {
        self.installedVersion = installedVersion
        self.maximumSize = maximumSize
        self.installRemoteOrdering = installRemoteOrdering
        self.bundledOrdering = bundledOrdering
        self.sign = sign
        self.verify = verify
    }

    private static var installed: RemoteAnimationsEmojiHooks?

    public static var shared: RemoteAnimationsEmojiHooks {
        installed ?? RemoteAnimationsEmojiHooks()
    }

    public static func install(_ hooks: RemoteAnimationsEmojiHooks) {
        installed = hooks
    }
}
