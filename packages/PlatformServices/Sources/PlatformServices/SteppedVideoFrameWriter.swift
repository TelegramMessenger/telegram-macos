import Foundation

public struct PlatformVideoFrameFile {
    public let prepare: (PlatformImage, PlatformVideoTime) -> (() -> PlatformMovieAnswer)?
    public let finish: (PlatformVideoTime, @escaping (Bool) -> Void) -> Void
    public let cancel: () -> Void

    public init(prepare: @escaping (PlatformImage, PlatformVideoTime) -> (() -> PlatformMovieAnswer)?, finish: @escaping (PlatformVideoTime, @escaping (Bool) -> Void) -> Void, cancel: @escaping () -> Void) {
        (self.prepare, self.finish, self.cancel) = (prepare, finish, cancel)
    }
}

public final class SteppedVideoFrameWriter: PlatformVideoFrameWriter {
    private static let tries = 3000
    private let url: URL
    private let fps: Int32
    private let file: PlatformVideoFrameFile
    private let pause: () -> Void
    private var lastIndex = -1
    private var isOpen = true

    public convenience init?(url: URL, size: CGSize, fps: Int, bitRate: Int? = nil, open: (_ width: Int, _ height: Int, _ bitRate: Int) -> PlatformVideoFrameFile?) {
        self.init(url: url, size: size, fps: fps, bitRate: bitRate, pause: { Thread.sleep(forTimeInterval: 0.005) }, open: open)
    }

    public convenience init?(url: URL, size: CGSize, fps: Int, bitRate: Int? = nil, keyFrameInterval: Int? = nil, openMovie: PlatformMovieOpener) {
        self.init(url: url, size: size, fps: fps, bitRate: bitRate) { width, height, bitRate in
            let look = PlatformVideoFrame.Look()
            guard let movie = openMovie(url, PlatformMovieFormat(width: width, height: height, look: look, videoKilobits: bitRate / 1000, keyFrameInterval: keyFrameInterval ?? 60)) else { return nil }
            return PlatformVideoFrameFile(prepare: { image, time in
                let fitted = image.width == width && image.height == height ? image : image.resized(width: width, height: height)
                return fitted.flatMap { PlatformVideoFrame($0, look: look) }.map { frame in { movie.append(frame, at: time) } }
            }, finish: movie.finish, cancel: movie.cancel)
        }
    }

    init?(url: URL, size: CGSize, fps: Int, bitRate: Int? = nil, pause: @escaping () -> Void, open: (_ width: Int, _ height: Int, _ bitRate: Int) -> PlatformVideoFrameFile?) {
        guard let width = Int(exactly: size.width.rounded(.down)), let height = Int(exactly: size.height.rounded(.down)), width > 0, height > 0,
              fps > 0, let rate = Int32(exactly: fps), let file = open(width, height, bitRate ?? max(2_000_000, width * height * 4)) else { return nil }
        (self.url, self.fps, self.file, self.pause) = (url, rate, file, pause)
    }

    deinit { cancel() }

    public func append(_ image: PlatformImage, atFrame index: Int) -> Bool {
        guard isOpen, index > lastIndex, let time = PlatformVideoTime(ticks: Int64(index), timescale: fps), let write = file.prepare(image, time) else { return false }
        for _ in 0 ..< Self.tries {
            switch write() {
            case .written:
                lastIndex = index
                return true
            case .skipped: pause()
            case .failed: return false
            }
        }
        return false
    }

    public func finish(frameCount: Int) -> Bool {
        guard isOpen, lastIndex >= 0, frameCount > lastIndex, let end = PlatformVideoTime(ticks: Int64(frameCount), timescale: fps) else {
            cancel()
            return false
        }
        isOpen = false
        let done = DispatchSemaphore(value: 0)
        var isWritten = false
        file.finish(end) {
            isWritten = $0
            done.signal()
        }
        done.wait()
        if !isWritten { remove() }
        return isWritten
    }

    public func cancel() {
        guard isOpen else { return }
        isOpen = false
        file.cancel()
        remove()
    }

    private func remove() { try? FileManager.default.removeItem(at: url) }
}
