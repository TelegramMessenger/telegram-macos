import Foundation
import InputView
import LoomCore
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

    static func temporary(_ fileExtension: String) -> StoryDraftFile {
        StoryDraftFile(FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString).appendingPathExtension(fileExtension), owned: true)
    }

    deinit {
        if owned {
            try? FileManager.default.removeItem(at: url)
        }
    }
}

public struct StoryCreationSubmission {
    let captions: [Updated_ChatTextInputState]
    let render: () -> Signal<[StoryCreationMedia]?, NoError>
}

struct StoryCreationMedia {
    enum Content {
        case photo
        case video(StoryDraftFile, duration: Double, coverTime: Double?)
    }

    let preview: LoomPixelImage
    let dimensions: PixelDimensions
    let content: Content
    var stickers: [TelegramMediaFile] = []
    var mediaAreas: [MediaArea] = []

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
