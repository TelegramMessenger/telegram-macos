import Foundation
import InputView
import LoomCore
import SwiftSignalKit
import TelegramCore
import TelegramUtils

package final class StoryDraftFile {
    package let url: URL
    private let owned: Bool

    package init(_ url: URL, owned: Bool = false) {
        self.url = url
        self.owned = owned
    }

    package static func temporary(_ fileExtension: String) -> StoryDraftFile {
        StoryDraftFile(FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString).appendingPathExtension(fileExtension), owned: true)
    }

    deinit {
        if owned {
            try? FileManager.default.removeItem(at: url)
        }
    }
}

public struct StoryCreationSubmission {
    package let captions: [Updated_ChatTextInputState]
    package let render: () -> Signal<[StoryCreationMedia]?, NoError>

    package init(captions: [Updated_ChatTextInputState], render: @escaping () -> Signal<[StoryCreationMedia]?, NoError>) { (self.captions, self.render) = (captions, render) }
}

package struct StoryCreationMedia {
    package enum Content {
        case photo
        case video(StoryDraftFile, duration: Double, coverTime: Double?)
    }

    package let preview: LoomPixelImage
    package let dimensions: PixelDimensions
    package let content: Content
    package var stickers: [TelegramMediaFile] = []
    package var mediaAreas: [MediaArea] = []

    package init(preview: LoomPixelImage, dimensions: PixelDimensions, content: Content, stickers: [TelegramMediaFile] = [], mediaAreas: [MediaArea] = []) {
        (self.preview, self.dimensions, self.content) = (preview, dimensions, content)
        (self.stickers, self.mediaAreas) = (stickers, mediaAreas)
    }

    package func prepareUpload(account: Account) -> Signal<EngineStoryInputMedia?, NoError> {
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
            let resources = TelegramEngine(account: account).resources
            let resource = LocalFileMediaResource(fileId: Int64.random(in: .min ... .max))
            let resourceId = EngineMediaResource(resource).id
            if !resources.copyResourceData(id: resourceId, fromTempPath: file.url.path, synchronous: true) {
                return nil
            }
            let firstFrame = EngineTempBox.shared.tempFile(fileName: "story.jpg")
            do {
                try data.write(to: URL(fileURLWithPath: firstFrame.path))
            } catch {
                EngineTempBox.shared.dispose(firstFrame)
                let _ = resources.removeCachedResources(ids: [resourceId], force: true).start()
                return nil
            }
            return .video(dimensions: dimensions, duration: duration, resource: resource, firstFrameFile: firstFrame, stickers: stickers, coverTime: coverTime)
        }
    }
}
