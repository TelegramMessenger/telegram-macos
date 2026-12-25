import Foundation

public enum PlatformCallSoundError: Error, Equatable {
    case unsupported
    case coreAudio(String, Int32)
}

public struct PlatformCallStream: Equatable {
    public let samples: [Float]
    public let channels: Int
    public let isRemote: Bool

    public init(samples: [Float], channels: Int, isRemote: Bool) {
        (self.samples, self.channels, self.isRemote) = (samples, channels, isRemote)
    }

    public var frameCount: Int { channels > 0 ? samples.count / channels : 0 }
}

public protocol PlatformCallTap: AnyObject {
    var sampleRate: Double { get }
    func start() throws
    func stop()
}

public protocol PlatformCallSound: AnyObject {
    var isSupported: Bool { get }
    func makeTap(queue: DispatchQueue, includesMicrophone: @escaping () -> Bool, handler: @escaping ([PlatformCallStream]) -> Void) throws -> PlatformCallTap
}

final class UnavailableCallSound: PlatformCallSound {
    let isSupported = false

    func makeTap(queue: DispatchQueue, includesMicrophone: @escaping () -> Bool, handler: @escaping ([PlatformCallStream]) -> Void) throws -> PlatformCallTap {
        throw PlatformCallSoundError.unsupported
    }
}
