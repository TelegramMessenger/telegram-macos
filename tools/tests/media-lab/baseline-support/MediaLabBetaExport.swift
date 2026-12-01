import Foundation
import AVFoundation

public final class MediaLabBetaExportReader {
    private let reader: AVAssetReader
    private let output: AVAssetReaderOutput

    public init?(path: String, audio: Bool, start: Double, end: Double) {
        let spec = EditVideoRenderSpec(url: URL(fileURLWithPath: path), trimStart: start, trimEnd: end, isMuted: false)
        guard let composition = EditVideoExport.trimmedComposition(spec), let reader = try? AVAssetReader(asset: composition) else { return nil }
        self.reader = reader
        if audio {
            self.output = AVAssetReaderAudioMixOutput(audioTracks: composition.tracks(withMediaType: .audio), audioSettings: EditVideoExport.linearPCMAudioSettings(channelCount: 2))
        } else {
            let output = AVAssetReaderVideoCompositionOutput(videoTracks: composition.tracks(withMediaType: .video), videoSettings: [kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA])
            output.videoComposition = EditVideoRenderer.videoComposition(for: composition, spec: spec, outputSize: nil)
            self.output = output
        }
        output.alwaysCopiesSampleData = false
        guard reader.canAdd(output) else { return nil }
        reader.add(output)
        guard reader.startReading() else { return nil }
    }

    public func next() -> CMSampleBuffer? { output.copyNextSampleBuffer() }
    public var completed: Bool { reader.status == .completed }
    deinit { reader.cancelReading() }
}
