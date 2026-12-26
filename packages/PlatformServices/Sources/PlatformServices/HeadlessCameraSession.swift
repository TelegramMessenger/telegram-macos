import Foundation

public final class HeadlessCameraSession: PlatformCameraSession {
    private final class Source {
        let lock = NSLock()
        var send: ((PlatformCameraEvent) -> Void)?
        var connection: UInt64 = 0
    }

    private let source = Source()
    private let stream: PlatformCameraStream
    private let width: Int
    private let height: Int
    public var look: PlatformVideoFrame.Look

    public init?(width: Int, height: Int, look: PlatformVideoFrame.Look = .init(), permissions: PlatformCapturePermissions = HeadlessCapturePermissions(statuses: [.video: .granted])) {
        guard PlatformVideoFrame.bytes(width: width, height: height) > 0 else { return nil }
        (self.width, self.height, self.look) = (width, height, look)
        stream = PlatformCameraStream(permissions: permissions) { [source] receive in
            let id = source.lock.withLock {
                source.connection &+= 1
                source.send = receive
                return source.connection
            }
            return PlatformBlockObservation {
                source.lock.withLock {
                    if source.connection == id { source.send = nil }
                }
            }
        }
    }

    public func start(preview: PlatformVideoSurface?, receive: @escaping (PlatformCameraEvent) -> Void) {
        stream.start(preview: preview, receive: receive)
    }

    public func stop() { stream.stop() }

    public func tick(timestampNanoseconds time: Int64) {
        guard time >= 0, let send = source.lock.withLock({ source.send }) else { return }
        var planes = [UInt8](repeating: 128, count: PlatformVideoFrame.bytes(width: width, height: height))
        let frameDuration: Int64 = 1_000_000_000 / 30
        let column = Int(time / frameDuration % Int64(width))
        for row in 0 ..< height {
            planes[row * width + column] = 235
        }
        if let frame = PlatformVideoFrame(width: width, height: height, look: look, planes: planes) {
            send(.frame(frame, timestampNanoseconds: time))
        }
    }

    public func removeDevice(_ failure: PlatformCameraFailure = .deviceRemoved) { source.lock.withLock { source.send }?(.failed(failure)) }
}
