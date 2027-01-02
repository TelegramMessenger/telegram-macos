import Foundation

public struct PortableVideoStills {
    private static let longestSkip = 0.25
    private let asset: PortableVideoAsset
    private let composition: PortableMediaComposition

    public init?(asset: AnyObject, composition: AnyObject) {
        guard let asset = asset as? PortableVideoAsset, let composition = composition as? PortableMediaComposition,
              case .placed = composition.rule else { return nil }
        (self.asset, self.composition) = (asset, composition)
    }

    public var length: PlatformVideoTime? { asset.track.span.upperBound.time }

    public func read(ticks: [Int64], timescale: Int32, maximumSize: CGSize, reply: @escaping (_ tick: Int64, _ image: PlatformImage?) -> Void) -> PlatformCancellable {
        let cancellation = MediaCancellation()
        let (asset, composition) = (asset, composition.fitted(within: maximumSize) ?? composition)
        DispatchQueue(label: "PlatformServices.video.stills", qos: .userInitiated).async {
            let pictures = asset.open(composition, longestSkip: Self.longestSkip) { cancellation.isCancelled }
            for tick in ticks {
                guard !cancellation.isCancelled else { return }
                let time = PlatformVideoTime(ticks: tick, timescale: timescale).map(MediaTicks.init)
                let image = time.flatMap { (try? pictures?.frame(at: $0))?.image }
                guard !cancellation.isCancelled else { return }
                reply(tick, image)
            }
        }
        return PlatformBlockObservation { cancellation.cancel() }
    }
}
