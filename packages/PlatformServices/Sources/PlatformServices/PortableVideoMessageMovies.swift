import Foundation

public final class PortableVideoMessageMovies: PlatformVideoMessageMovies {
    public typealias Join = (_ paths: [String], _ range: Range<Double>?, _ path: String, _ completion: @escaping (Double?) -> Void) -> PlatformObservation

    private let makeLayer: () -> PlatformVideoSurface
    private let devices: PlatformCaptureDevices
    private let permissions: PlatformCapturePermissions
    private let makeSession: (String) -> PlatformCameraSession?
    private let makeWriter: (URL, PlatformMovieFormat) -> PlatformMovieWriter?
    private let join: Join

    public init(makeLayer: @escaping () -> PlatformVideoSurface, devices: PlatformCaptureDevices, permissions: PlatformCapturePermissions,
                makeSession: @escaping (String) -> PlatformCameraSession?, makeWriter: @escaping (URL, PlatformMovieFormat) -> PlatformMovieWriter?, join: @escaping Join) {
        (self.makeLayer, self.devices, self.permissions, self.makeSession, self.makeWriter, self.join) = (makeLayer, devices, permissions, makeSession, makeWriter, join)
    }

    public func capture(videoKilobits: Int, audioKilobits: Int, on queue: DispatchQueue, decoration: @escaping () -> PlatformVideoMessageDecoration?,
                        notify: @escaping (PlatformVideoMessageEvent) -> Void) -> PlatformVideoMessageCapture {
        PortableVideoMessageCapture(.init(layer: makeLayer(), devices: devices, permissions: permissions, makeSession: makeSession, makeWriter: makeWriter),
                                    kilobits: (videoKilobits, audioKilobits), queue: queue, decoration: decoration, notify: notify)
    }

    public func join(_ paths: [String], range: Range<Double>?, to path: String, completion: @escaping (Double?) -> Void) -> PlatformObservation {
        guard !paths.isEmpty, range.map({ $0.lowerBound >= 0 && $0.lowerBound.isFinite && $0.upperBound.isFinite && !$0.isEmpty }) ?? true else {
            completion(nil)
            return PlatformBlockObservation {}
        }
        return join(paths, range, path, completion)
    }
}
