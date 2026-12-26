import Foundation

public final class PortableVideoMessageMovies: PlatformVideoMessageMovies {
    public typealias Join = (_ paths: [String], _ range: Range<Double>?, _ path: String, _ completion: @escaping (Double?) -> Void) -> PlatformObservation

    private let makeSource: () -> PortableVideoMessageCapture.Source
    private let join: Join

    public init(makeLayer: @escaping () -> PlatformVideoSurface, devices: PlatformCaptureDevices, permissions: PlatformCapturePermissions,
                makeSession: @escaping (String) -> PlatformCameraSession?, makeWriter: @escaping (URL, PlatformMovieFormat) -> PlatformMovieWriter?, join: @escaping Join) {
        makeSource = { .init(layer: makeLayer(), devices: devices, permissions: permissions, makeSession: makeSession, makeWriter: makeWriter) }
        self.join = join
    }

    public func capture(videoKilobits: Int, audioKilobits: Int, on queue: DispatchQueue, decoration: @escaping () -> PlatformVideoMessageDecoration?,
                        notify: @escaping (PlatformVideoMessageEvent) -> Void) -> PlatformVideoMessageCapture {
        PortableVideoMessageCapture(makeSource(), kilobits: (videoKilobits, audioKilobits), queue: queue, decoration: decoration, notify: notify)
    }

    public func join(_ paths: [String], range: Range<Double>?, to path: String, completion: @escaping (Double?) -> Void) -> PlatformObservation {
        guard !paths.isEmpty, range.map({ $0.lowerBound >= 0 && $0.lowerBound.isFinite && $0.upperBound.isFinite && !$0.isEmpty }) ?? true else {
            completion(nil)
            return PlatformBlockObservation {}
        }
        return join(paths, range, path, completion)
    }
}
