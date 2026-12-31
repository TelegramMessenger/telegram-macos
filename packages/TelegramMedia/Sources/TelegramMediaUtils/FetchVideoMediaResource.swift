import TelegramMediaImages
import Foundation
import TelegramCore
import SwiftSignalKit
import TelegramHelpers
import TelegramMediaResources
import TelegramUtils

func fetchMovMediaResource(resource: LocalFileVideoMediaResource) -> Signal<EngineMediaResourceDataFetchResult, EngineMediaResourceDataFetchError> {
    if let upload = PendingVideoRenders.shared.upload(for: resource.path) {
        return Signal { subscriber in
            subscriber.putNext(.reset)
            let stopped = Atomic(value: false)
            var state = VideoRenderUploadState()
            let events = (upload.events |> deliverOn(Queue())).start(next: { event in
                do {
                    try state.update(event, finalPath: resource.path, accepts: { identity, complete in
                        !stopped.with { $0 } && upload.accepts(identity, complete)
                    }) { chunk in
                        switch chunk {
                        case let .data(offset, data, complete):
                            subscriber.putNext(.dataPart(resourceOffset: offset, data: data, range: 0 ..< Int64(data.count), complete: complete))
                            if complete {
                                subscriber.putCompletion()
                            }
                        case let .header(data):
                            subscriber.putNext(.replaceHeader(data: data, range: 0 ..< Int64(data.count)))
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
                _ = stopped.swap(true)
                events.dispose()
            }
        }
    }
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
