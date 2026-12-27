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
    let name = fileReference.media.isVideo ? "avatar.mp4" : "avatar.jpg"
    return MediaExport(fileReference, from: context.account.postbox, for: context.window).download()
        |> deliverOn(Queue())
        |> mapError { _ in .generic }
        |> mapToSignal { MediaBoxContent.temporaryCopy(path: $0.storagePath, fileName: name).map { .single($0) } ?? .complete() }
        |> then(.fail(.generic))
        |> take(1)
}
