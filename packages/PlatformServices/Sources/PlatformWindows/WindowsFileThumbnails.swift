import Foundation
import PlatformServices

public struct WindowsThumbnailRequest: Equatable, Sendable {
    public static let biggerSizeOK: Int32 = 0x01
    public static let thumbnailOnly: Int32 = 0x08
    public static let inCacheOnly: Int32 = 0x10

    public let path: String
    public let pixels: Int32
    public let flags: Int32
}

public struct WindowsFileState: Equatable, Sendable {
    public let attributes: UInt32
    public let lastWriteTime: UInt64
    public let size: UInt64

    public init(attributes: UInt32, lastWriteTime: UInt64, size: UInt64) {
        self.attributes = attributes
        self.lastWriteTime = lastWriteTime
        self.size = size
    }

    var isDirectory: Bool { attributes & 0x10 != 0 }
    var isStoredElsewhere: Bool { attributes & (0x1000 | 0x4_0000 | 0x40_0000) != 0 }
    func isSameFile(as other: WindowsFileState) -> Bool { !isDirectory && !other.isDirectory && lastWriteTime == other.lastWriteTime && size == other.size }
}

public protocol WindowsThumbnailShell: AnyObject {
    func fileState(at path: String) -> WindowsFileState?
    func thumbnail(_ request: WindowsThumbnailRequest, reply: @escaping (PlatformImage?) -> Void) -> PlatformObservation
}

public final class WindowsFileThumbnails {
    public typealias Schedule = (_ delay: TimeInterval, _ action: @escaping () -> Void) -> PlatformObservation

    public static let timeout: TimeInterval = 10
    public static let maximumPixels: CGFloat = 1024

    private let shell: WindowsThumbnailShell
    private let work: (@escaping () -> Void) -> Void
    private let schedule: Schedule

    public init(shell: WindowsThumbnailShell,
                work: @escaping (@escaping () -> Void) -> Void = { DispatchQueue.global(qos: .userInitiated).async(execute: $0) },
                schedule: @escaping Schedule = WindowsLocation.scheduleOnBackgroundQueue) {
        self.shell = shell
        self.work = work
        self.schedule = schedule
    }

    func thumbnail(forPath path: String?, size: CGSize, scale: CGFloat, completion: @escaping (PlatformImage?) -> Void) {
        let side = max(size.width, size.height)
        guard let path = path, size.width > 0, size.height > 0, side.isFinite, scale > 0, scale.isFinite else { return completion(nil) }
        let pixels = min(side * scale, Self.maximumPixels).rounded(.up)
        let answer = WindowsThumbnailAnswer { image in completion(image.flatMap { Self.fitted($0, side: side, scale: scale) }) }
        work { [shell, work, schedule] in
            guard let state = shell.fileState(at: path), !state.isDirectory else { return answer.finish(nil) }
            answer.keep(schedule(Self.timeout) { answer.finish(nil) })
            let finish = { (image: PlatformImage?) in
                guard image != nil else { return answer.finish(nil) }
                work { answer.finish(shell.fileState(at: path)?.isSameFile(as: state) == true ? image : nil) }
            }
            let request = { (flags: Int32, reply: @escaping (PlatformImage?) -> Void) in
                guard !answer.isFinished else { return }
                answer.keep(shell.thumbnail(WindowsThumbnailRequest(path: path, pixels: Int32(pixels), flags: flags), reply: reply))
            }
            request(WindowsThumbnailRequest.thumbnailOnly | WindowsThumbnailRequest.inCacheOnly) { cached in
                guard cached == nil, !state.isStoredElsewhere else { return finish(cached) }
                work {
                    guard !answer.isFinished else { return }
                    guard let current = shell.fileState(at: path), !current.isStoredElsewhere, current.isSameFile(as: state) else { return answer.finish(nil) }
                    request(WindowsThumbnailRequest.thumbnailOnly | WindowsThumbnailRequest.biggerSizeOK, finish)
                }
            }
        }
    }

    private static func fitted(_ image: PlatformImage, side: CGFloat, scale: CGFloat) -> PlatformImage? {
        let longest = CGFloat(max(image.width, image.height))
        guard longest > 0 else { return nil }
        return PlatformImage(width: image.width, height: image.height, scale: max(scale, longest / side), storage: image.storage)
    }
}

private final class WindowsThumbnailAnswer {
    private let lock = NSLock()
    private var completion: ((PlatformImage?) -> Void)?
    private var observations: [PlatformObservation] = []

    init(_ completion: @escaping (PlatformImage?) -> Void) { self.completion = completion }

    var isFinished: Bool { lock.withLock { completion == nil } }

    func keep(_ observation: PlatformObservation) {
        let isOpen: Bool = lock.withLock {
            if completion != nil { observations.append(observation) }
            return completion != nil
        }
        if !isOpen { observation.cancel() }
    }

    func finish(_ image: PlatformImage?) {
        let last: (completion: ((PlatformImage?) -> Void)?, observations: [PlatformObservation]) = lock.withLock {
            defer { (completion, observations) = (nil, []) }
            return (completion, observations)
        }
        last.observations.forEach { $0.cancel() }
        last.completion?(image)
    }
}
