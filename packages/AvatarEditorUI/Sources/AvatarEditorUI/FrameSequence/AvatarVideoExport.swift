import Foundation
import MediaDecodeXPC
import PlatformServices

final class AvatarVideoExport {
    private let output = AvatarVideoOutput()
    private let encoder: PlatformVideoEncoder

    init(codec: String) throws {
        let format: PlatformVideoEncoderConfiguration.Codec
        switch codec {
        case "avc1": format = .h264
        case "hvc1": format = .hevc
        default: throw NSError(domain: "AvatarVideoExport", code: 1)
        }
        guard let configuration = PlatformVideoEncoderConfiguration(
            output: URL(fileURLWithPath: output.path), width: 640, height: 640,
            codec: format, bitRate: 1_500_000, keyFrameInterval: 3
        ), let encoder = MediaEncoders.video(configuration) else {
            throw NSError(domain: "AvatarVideoExport", code: 1)
        }
        self.encoder = encoder
    }

    func start(queue: DispatchQueue, isCancelled: @escaping () -> Bool, next: @escaping () -> AvatarVideoFrame<PlatformImage>, completed: @escaping (String?) -> Void) {
        guard output.start(completed) else { return }
        encoder.start(on: queue, cancelled: isCancelled, next: {
            switch next() {
            case let .frame(buffer, time):
                guard let timestamp = PlatformVideoTime(ticks: time.ticks, timescale: time.timescale) else { return .failed }
                return .image(buffer, timestamp)
            case let .finished(time):
                guard let timestamp = PlatformVideoTime(ticks: time.ticks, timescale: time.timescale) else { return .failed }
                return .finished(timestamp)
            case .failed: return .failed
            }
        }, completed: { [weak self] success in
            guard let self else { return }
            self.output.resolve(success: success) {}
        })
    }

    func cancel() {
        output.resolve(success: false) { encoder.cancel() }
    }
}
