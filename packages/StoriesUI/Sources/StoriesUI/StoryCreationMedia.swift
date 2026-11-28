import AppKit
import AVFoundation
import Postbox
import SwiftSignalKit
import TelegramCore
import TelegramUtils

final class StoryDraftFile {
    let url: URL
    private let owned: Bool

    init(_ url: URL, owned: Bool = false) {
        self.url = url
        self.owned = owned
    }

    deinit {
        if owned {
            try? FileManager.default.removeItem(at: url)
        }
    }
}

public struct StoryCreationSubmission {
    struct VideoCover {
        let file: StoryDraftFile
        let range: ClosedRange<Double>
        let adjustments: StoryCreationDrafts.Adjustments
        var note: StoryCreationVideoNote? = nil
        var canvas: (any StoryCanvasEdits)? = nil
        var collage: StoryVideoCollage? = nil

        var position: Double {
            return (adjustments.coverTime ?? range.lowerBound) - range.lowerBound
        }

        func makePreview() -> (AVComposition, AVVideoComposition)? {
            if let collage {
                return collage.compose(range: range, zoom: adjustments.zoom, offset: adjustments.offset, framing: adjustments.framing, enhance: adjustments.enhance,
                    link: adjustments.link, colors: adjustments.colors, canvas: canvas, note: note).map { ($0.asset, $0.video) }
            }
            let asset = AVURLAsset(url: file.url)
            if let note {
                return note.compose(base: asset, range: range, zoom: adjustments.zoom, offset: adjustments.offset, framing: adjustments.framing,
                    enhance: adjustments.enhance, link: adjustments.link, colors: adjustments.colors, canvas: canvas).map { ($0.asset, $0.video) }
            }
            guard let source = asset.tracks(withMediaType: .video).first else { return nil }
            let composition = AVMutableComposition()
            guard let track = composition.addMutableTrack(withMediaType: .video, preferredTrackID: kCMPersistentTrackID_Invalid) else { return nil }
            let start = CMTime(seconds: range.lowerBound, preferredTimescale: 600)
            let end = CMTime(seconds: range.upperBound, preferredTimescale: 600)
            let timeRange = CMTimeRange(start: start, end: end)
            do {
                try track.insertTimeRange(timeRange, of: source, at: .zero)
                track.preferredTransform = source.preferredTransform
            } catch {
                return nil
            }
            guard let videoComposition = StoryCreationRendering.videoComposition(asset: composition, zoom: adjustments.zoom,
                offset: adjustments.offset, framing: adjustments.framing, enhance: adjustments.enhance, link: adjustments.link, colors: adjustments.colors, canvas: canvas, timeOffset: range.lowerBound) else { return nil }
            return (composition, videoComposition)
        }
    }

    let captions: [String?]
    let render: () -> Signal<[StoryCreationMedia]?, NoError>
}

public struct StoryCreationMedia {
    enum Content {
        case photo
        case video(StoryDraftFile, duration: Double, coverTime: Double?)
    }

    let preview: CGImage
    let dimensions: PixelDimensions
    let content: Content
    var stickers: [TelegramMediaFile] = []
    var mediaAreas: [MediaArea] = []
    var caption: String?

    func prepareUpload(account: Account) -> Signal<EngineStoryInputMedia?, NoError> {
        return Signal { subscriber in
            subscriber.putNext(self.makeUploadMedia(account: account))
            subscriber.putCompletion()
            return EmptyDisposable
        } |> runOn(Queue.concurrentDefaultQueue())
    }

    private func makeUploadMedia(account: Account) -> EngineStoryInputMedia? {
        guard let data = compressImageToJPEG(preview, quality: 0.8) else { return nil }

        switch content {
        case .photo:
            return .image(dimensions: dimensions, data: data, stickers: stickers)
        case let .video(file, duration, coverTime):
            let mediaBox = account.postbox.mediaBox
            let resource = LocalFileMediaResource(fileId: Int64.random(in: .min ... .max))
            if !mediaBox.copyResourceData(resource.id, fromTempPath: file.url.path, synchronous: true) {
                return nil
            }
            let firstFrame = EngineTempBox.shared.tempFile(fileName: "story.jpg")
            do {
                try data.write(to: URL(fileURLWithPath: firstFrame.path))
            } catch {
                EngineTempBox.shared.dispose(firstFrame)
                let _ = mediaBox.removeCachedResources([resource.id], force: true).start()
                return nil
            }
            return .video(dimensions: dimensions, duration: duration, resource: resource, firstFrameFile: firstFrame, stickers: stickers, coverTime: coverTime)
        }
    }
}
