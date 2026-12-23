import Foundation
import LottiePlayer
import MediaDecodeXPC
import Postbox
import TelegramMedia
import TelegramCore
import TelegramContext
import SwiftSignalKit

enum AvatarMediaPreparationError: Error, Equatable {
    case generic
}

final class AvatarVideoFiles {
    let videoPath = NSTemporaryDirectory() + "avatar_\(UUID().uuidString).mp4"
    let thumbnailPath = NSTemporaryDirectory() + "avatar_\(UUID().uuidString).jpg"
    private let transferred = Atomic(value: false)

    func transfer() {
        _ = self.transferred.swap(true)
    }

    func removeUnclaimed() {
        guard !self.transferred.with({ $0 }) else { return }
        try? FileManager.default.removeItem(atPath: self.videoPath)
        try? FileManager.default.removeItem(atPath: self.thumbnailPath)
    }

    deinit {
        self.removeUnclaimed()
    }

    static func prepare(path: String, identity: String, queue: Queue) -> Signal<AvatarVideoFiles, AvatarMediaPreparationError> {
        let files = AvatarVideoFiles()
        do {
            try FileManager.default.copyItem(atPath: path, toPath: files.videoPath)
        } catch {
            return .fail(.generic)
        }
        let checked = Signal<Void, AvatarMediaPreparationError> { subscriber in
            let cancelled = Atomic(value: false)
            var busy = MediaDecodeBackoff(initial: 0.01, maximum: 0.16)
            func request() {
                guard !cancelled.with({ $0 }) else { return }
                MediaDecodeClient.shared.metadata(path: files.videoPath) { result in
                    guard !cancelled.with({ $0 }) else { return }
                    if case .failure(.busy) = result {
                        queue.after(busy.next()) { request() }
                        return
                    }
                    guard case let .success(metadata) = result, metadata.duration.isFinite, metadata.duration > 0, metadata.hasVideo else {
                        subscriber.putError(.generic)
                        return
                    }
                    subscriber.putNext(())
                    subscriber.putCompletion()
                }
            }
            request()
            return ActionDisposable { _ = cancelled.swap(true) }
        }
        return checked |> deliverOn(queue) |> mapToSignal { _ in
            isolatedMediaThumbnail(path: files.videoPath, maximumSize: CGSize(width: 640, height: 640), identity: identity)
                |> deliverOn(queue)
                |> mapToSignalPromotingError { image -> Signal<AvatarVideoFiles, AvatarMediaPreparationError> in
                    guard let image, writeCachedImage(image, to: URL(fileURLWithPath: files.thumbnailPath), quality: 0.6) else { return .fail(.generic) }
                    return .single(files)
                }
        }
    }
}

func avatarMediaResourcePath(context: any AccountContextProtocol, fileReference: FileMediaReference) -> Signal<String, AvatarMediaPreparationError> {
    let mediaBox = context.account.postbox.mediaBox
    let resource = fileReference.media.resource
    let fetch = fetchedMediaResource(mediaBox: mediaBox, userLocation: fileReference.userLocation, userContentType: fileReference.userContentType, reference: fileReference.resourceReference(resource), statsCategory: fileReference.media.isVideo ? .video : .file)
    let completedFetch = Signal<Void, AvatarMediaPreparationError> { subscriber in
        fetch.start(error: { _ in
            subscriber.putError(.generic)
        }, completed: {
            subscriber.putNext(())
            subscriber.putCompletion()
        })
    }
    return completedFetch |> mapToSignal { _ in
        mediaBox.resourceData(resource) |> filter { $0.complete } |> map { data -> String? in
            return MediaBoxContent.temporaryCopy(path: data.storagePath, fileName: fileReference.media.isVideo ? "avatar.mp4" : "avatar.jpg")
        } |> castError(AvatarMediaPreparationError.self) |> mapToSignal { path -> Signal<String, AvatarMediaPreparationError> in
            if let path = path {
                return .single(path)
            } else {
                return .fail(.generic)
            }
        } |> then(.fail(.generic)) |> take(1)
    }
}
