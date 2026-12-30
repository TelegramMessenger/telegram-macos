import TelegramMediaImages
import Foundation
import TelegramCore
import SwiftSignalKit
import TelegramHelpers
import TelegramMediaResources
import TelegramUtils

func fetchMovMediaResource(resource: LocalFileVideoMediaResource) -> Signal<EngineMediaResourceDataFetchResult, EngineMediaResourceDataFetchError> {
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

private func copyMovMediaResource(resource: LocalFileVideoMediaResource) -> Signal<EngineMediaResourceDataFetchResult, EngineMediaResourceDataFetchError> {
    return writeTemporaryFilm(named: "\(resource.randomId)") { path in
        removeFile(at: path)
        try FileManager.default.copyItem(atPath: resource.path, toPath: path)
    }
}

private func writeTemporaryFilm(named name: @autoclosure @escaping () -> String, write: @escaping (String) throws -> Void) -> Signal<EngineMediaResourceDataFetchResult, EngineMediaResourceDataFetchError> {
    return Signal { subscriber in
        subscriber.putNext(.reset)
        let path = temporaryMediaFolder + "\(name()).mp4"
        do {
            try write(path)
            subscriber.putNext(.moveLocalFile(path: path))
            subscriber.putCompletion()
        } catch {
            removeFile(at: path)
            subscriber.putError(.generic)
        }
        return EmptyDisposable
    }
}

func fetchArchiveMediaResource(resource: LocalFileArchiveMediaResource, moved: @escaping () -> Void) -> Signal<EngineMediaResourceDataFetchResult, EngineMediaResourceDataFetchError> {
    return Signal { subscriber in
        subscriber.putNext(.reset)
        let source: ArchiveSource = .resource(resource)
        return archiver.fetch(source, moved: moved).start(next: { status in
            switch status {
            case let .done(url):
                subscriber.putNext(.moveLocalFile(path: url.path))
                subscriber.putCompletion()
            case .fail:
                subscriber.putError(.generic)
                archiver.remove(source)
            default:
                break
            }
        })
    }
}

func fetchLottieSoundData(resource: LottieSoundMediaResource) -> Signal<EngineMediaResourceDataFetchResult, EngineMediaResourceDataFetchError> {
    return writeTemporaryFilm(named: UUID().uuidString) { path in
        try resource.data.write(to: URL(fileURLWithPath: path), options: .atomic)
    }
}
