import Foundation
import SwiftSignalKit

final class PayloadTracker {
    private let lock = NSLock()
    private var byteCount = 0

    var bytes: Int {
        lock.lock()
        defer { lock.unlock() }
        return byteCount
    }

    func data(count: Int, byte: UInt8) -> Data {
        let pointer = UnsafeMutableRawPointer.allocate(byteCount: count, alignment: 16)
        pointer.initializeMemory(as: UInt8.self, repeating: byte, count: count)
        lock.lock()
        byteCount += count
        lock.unlock()
        return Data(bytesNoCopy: pointer, count: count, deallocator: .custom { [self] pointer, count in
            pointer.deallocate()
            lock.lock()
            byteCount -= count
            lock.unlock()
        })
    }
}

public struct MediaResourceId: Hashable {
    public let stringRepresentation: String
}

public final class MediaResource {
    public let id: MediaResourceId

    init(_ id: String) {
        self.id = MediaResourceId(stringRepresentation: id)
    }
}

public final class TelegramMediaFile {
    public let resource: MediaResource
    public let stickerReference: String?

    init(id: String, stickerReference: String? = nil) {
        self.resource = MediaResource(id)
        self.stickerReference = stickerReference
    }
}

final class ResourceFixture {
    let count: Int
    let byte: UInt8
    let tracker: PayloadTracker
    var available: Bool
    var reads = 0
    var fetches = 0
    var activeFetches = 0
    let subscribers = Bag<(MediaResourceData) -> Void>()

    init(count: Int, byte: UInt8, available: Bool, tracker: PayloadTracker) {
        self.count = count
        self.byte = byte
        self.available = available
        self.tracker = tracker
    }

    func read() -> Data? {
        reads += 1
        return available ? tracker.data(count: count, byte: byte) : nil
    }
}

public struct MediaResourceData {
    private let fixture: ResourceFixture
    public let complete: Bool

    init(_ fixture: ResourceFixture) {
        self.fixture = fixture
        self.complete = fixture.available
    }

    public func read() -> Data? {
        return fixture.read()
    }
}

public final class MediaBox {
    var resources: [String: ResourceFixture] = [:]
    var completeFetches = false
    var references: [MediaResourceReference] = []

    public func resourceData(_ resource: MediaResource) -> Signal<MediaResourceData, NoError> {
        return Signal { subscriber in
            let fixture = self.resources[resource.id.stringRepresentation]!
            subscriber.putNext(MediaResourceData(fixture))
            if fixture.available {
                subscriber.putCompletion()
                return EmptyDisposable
            }
            let index = fixture.subscribers.add { value in
                subscriber.putNext(value)
                if value.complete {
                    subscriber.putCompletion()
                }
            }
            return ActionDisposable {
                fixture.subscribers.remove(index)
            }
        }
    }

    func complete(_ id: String) {
        let fixture = resources[id]!
        fixture.available = true
        for subscriber in fixture.subscribers.copyItems() {
            subscriber(MediaResourceData(fixture))
        }
    }
}

public struct MediaResourceReference {
    let resource: MediaResource
    let stickerPack: String?
}

public enum FileMediaReference {
    case stickerPack(stickerPack: String, media: TelegramMediaFile)
    case standalone(media: TelegramMediaFile)

    public func resourceReference(_ resource: MediaResource) -> MediaResourceReference {
        switch self {
        case let .stickerPack(stickerPack, _):
            return MediaResourceReference(resource: resource, stickerPack: stickerPack)
        case .standalone:
            return MediaResourceReference(resource: resource, stickerPack: nil)
        }
    }
}

public enum MediaResourceUserLocation {
    case other
}

public enum MediaResourceUserContentType {
    case other
}

public enum FetchResourceSourceType {
    case local
}

public enum FetchResourceError: Error {
    case generic
}

public func fetchedMediaResource(mediaBox: MediaBox, userLocation: MediaResourceUserLocation, userContentType: MediaResourceUserContentType, reference: MediaResourceReference) -> Signal<FetchResourceSourceType, FetchResourceError> {
    return Signal { subscriber in
        let fixture = mediaBox.resources[reference.resource.id.stringRepresentation]!
        fixture.fetches += 1
        mediaBox.references.append(reference)
        if mediaBox.completeFetches {
            mediaBox.complete(reference.resource.id.stringRepresentation)
        }
        if fixture.available {
            subscriber.putCompletion()
            return EmptyDisposable
        }
        fixture.activeFetches += 1
        return ActionDisposable {
            fixture.activeFetches -= 1
        }
    }
}
