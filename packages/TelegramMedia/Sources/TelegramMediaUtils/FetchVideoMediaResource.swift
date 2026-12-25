import TelegramMediaImages
import Foundation
import Postbox
import SwiftSignalKit
import TelegramHelpers
import TelegramMediaResources
import TelegramUtils

func fetchMovMediaResource(resource: LocalFileVideoMediaResource) -> Signal<MediaResourceDataFetchResult, MediaResourceDataFetchError> {
    if let events = PendingVideoRenders.shared.events(for: resource.path) {
        return Signal { subscriber in
            subscriber.putNext(.reset)
            let queue = Queue()
            var state = VideoRenderUploadState()
            let fallbackDisposable = MetaDisposable()
            let eventsDisposable = (events |> deliverOn(queue)).start(next: { event in
                do {
                    try state.update(event, finalPath: resource.path) { chunk in
                        switch chunk {
                        case let .data(offset, data):
                            subscriber.putNext(.dataPart(resourceOffset: offset, data: data, range: 0 ..< Int64(data.count), complete: false))
                        case let .header(data):
                            subscriber.putNext(.replaceHeader(data: data, range: 0 ..< Int64(data.count)))
                        case let .complete(size):
                            subscriber.putNext(.dataPart(resourceOffset: size, data: Data(), range: 0 ..< 0, complete: true))
                            subscriber.putCompletion()
                        case .completeFile:
                            fallbackDisposable.set(copyMovMediaResource(resource: resource).start(next: { subscriber.putNext($0) }, error: { subscriber.putError($0) }, completed: { subscriber.putCompletion() }))
                        }
                    }
                } catch {
                    subscriber.putError(.generic)
                }
            }, completed: {
                if !state.isComplete {
                    subscriber.putError(.generic)
                }
            })
            return ActionDisposable {
                eventsDisposable.dispose()
                fallbackDisposable.dispose()
            }
        }
    }
    return copyMovMediaResource(resource: resource)
}

private func copyMovMediaResource(resource: LocalFileVideoMediaResource) -> Signal<MediaResourceDataFetchResult, MediaResourceDataFetchError> {
    return Signal { subscriber in
        subscriber.putNext(.reset)
        let exportPath = temporaryMediaFolder + "\(resource.randomId).mp4"
        if FileManager.default.fileExists(atPath: exportPath) {
            removeFile(at: exportPath)
        }
        do {
            try FileManager.default.copyItem(atPath: resource.path, toPath: exportPath)
            subscriber.putNext(.moveLocalFile(path: exportPath))
            subscriber.putCompletion()
        } catch {
            try? FileManager.default.removeItem(atPath: exportPath)
            subscriber.putError(.generic)
        }
        return EmptyDisposable
    }
}

func fetchArchiveMediaResource(resource: LocalFileArchiveMediaResource) -> Signal<MediaResourceDataFetchResult, MediaResourceDataFetchError> {
    return Signal { subscriber in
        subscriber.putNext(.reset)
        let source: ArchiveSource = .resource(resource)
        let disposable = archiver.archive(source, startIfNeeded: true).start(next: { status in
            switch status {
            case let .done(url):
                if resource.path.contains("tg_temp_archive_") {
                    try? FileManager.default.removeItem(atPath: resource.path)
                }
                subscriber.putNext(.moveLocalFile(path: url.path))
                subscriber.putCompletion()
                archiver.remove(source)
            case .fail:
                subscriber.putError(.generic)
                archiver.remove(source)
            default:
                break
            }
        })
        return ActionDisposable {
            disposable.dispose()
        }
    }
}

func fetchLottieSoundData(resource: LottieSoundMediaResource) -> Signal<MediaResourceDataFetchResult, MediaResourceDataFetchError> {
    return Signal { subscriber in
        subscriber.putNext(.reset)
        let remuxedPath = temporaryMediaFolder + "\(UUID().uuidString).mp4"
        do {
            try resource.data.write(to: URL(fileURLWithPath: remuxedPath), options: .atomic)
            subscriber.putNext(.moveLocalFile(path: remuxedPath))
            subscriber.putCompletion()
        } catch {
            try? FileManager.default.removeItem(atPath: remuxedPath)
            subscriber.putError(.generic)
        }
        return EmptyDisposable
    }
}
