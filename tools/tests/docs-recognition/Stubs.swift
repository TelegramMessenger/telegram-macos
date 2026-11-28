import AppKit
import DocumentXPC
import SwiftSignalKit

public final class Postbox {}

public struct MediaId: Equatable, Codable {
    public let id: Int64
}

enum Translate {
    static let beforeDetection = Atomic<(() -> Void)?>(value: nil)

    static func detectLanguage(for text: String) -> String? {
        beforeDetection.with { $0 }?()
        return text == "bonjour" ? "fr" : "en"
    }
}

final class DocumentClient {
    static let shared = DocumentClient()

    final class Request {
        let cancelled = Atomic(value: false)
        func cancel() { _ = cancelled.swap(true) }
    }

    struct Pending {
        let mode: DocumentRecognitionMode
        let progress: (Double) -> Void
        let completion: ([DocumentRecognition]?) -> Void
        let request: Request
    }

    let count = Atomic(value: 0)
    var onRequest: ((Pending) -> Void)?

    func prewarmRecognition(completion: ((Bool) -> Void)? = nil) {}

    func recognize(image: CGImage, mode: DocumentRecognitionMode, progress: @escaping (Double) -> Void, completion: @escaping ([DocumentRecognition]?) -> Void) -> Request {
        _ = count.modify { $0 + 1 }
        let request = Request()
        onRequest?(Pending(mode: mode, progress: progress, completion: completion, request: request))
        return request
    }
}

extension TextRecognizing {
    final class Cache {
        struct Data {
            let texts: [Result.Detected]
            let barcodes: [Result.Barcode]?
        }

        static let cached = Atomic<Data?>(value: nil)
        static let writes = Atomic(value: 0)
        static let deferWrites = Atomic(value: false)
        static let pendingWrites = Atomic<[() -> Void]>(value: [])

        static func get(postbox: Postbox?, stableId: MediaId?) -> Signal<Data?, NoError> {
            .single(cached.with { $0 })
        }

        static func set(postbox: Postbox, texts: [Result.Detected], barcodes: [Result.Barcode], stableId: MediaId) -> Signal<Void, NoError> {
            Signal { subscriber in
                let write = {
                    _ = writes.modify { $0 + 1 }
                    _ = cached.swap(Data(texts: texts, barcodes: barcodes))
                    subscriber.putNext(())
                    subscriber.putCompletion()
                }
                if deferWrites.with({ $0 }) {
                    _ = pendingWrites.modify { $0 + [write] }
                } else {
                    write()
                }
                return EmptyDisposable
            }
        }
    }
}
