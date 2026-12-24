import Foundation
import Postbox
import SwiftSignalKit
import TelegramCore
import XCTest

func makeTestFile(id: Int64 = 1, mimeType: String = "application/octet-stream", size: Int64? = 1024, attributes: [TelegramMediaFileAttribute] = [], alternatives: [TelegramMediaFile] = []) -> TelegramMediaFile {
    TelegramMediaFile(fileId: MediaId(namespace: 0, id: id), partialReference: nil, resource: LocalFileMediaResource(fileId: id, size: size), previewRepresentations: [], videoThumbnails: [], immediateThumbnailData: nil, mimeType: mimeType, size: size, attributes: attributes, alternativeRepresentations: alternatives)
}

final class TestServer {
    private let lock = NSLock()
    private var subscribers: [(id: String, subscriber: Subscriber<MediaResourceDataFetchResult, MediaResourceDataFetchError>)] = []
    private var stopped = 0

    var requests: [String] { lock.withLock { subscribers.map(\.id) } }
    var active: Int { lock.withLock { subscribers.count - stopped } }

    func fetch(_ resource: MediaResource) -> Signal<MediaResourceDataFetchResult, MediaResourceDataFetchError> {
        Signal { [self] subscriber in
            lock.withLock { subscribers.append((resource.id.stringRepresentation, subscriber)) }
            return ActionDisposable { self.lock.withLock { self.stopped += 1 } }
        }
    }

    func send(_ data: Data, at offset: Int64 = 0, end: Bool = false) {
        lock.withLock { subscribers.last }?.subscriber.putNext(.dataPart(resourceOffset: offset, data: data, range: 0 ..< Int64(data.count), complete: end))
    }

    func fail() { lock.withLock { subscribers.last }?.subscriber.putError(.generic) }
}

class MediaBoxTestCase: XCTestCase {
    let server = TestServer()
    private let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
    private(set) lazy var box = MediaBox(basePath: root.path, isMainProcess: false)

    override func setUpWithError() throws {
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        box.fetchResource = { [server] resource, _, _ in server.fetch(resource) }
    }

    override func tearDown() {
        var isOpen = false
        let _ = (box.cacheStorageBox.totalSize() |> deliverOnMainQueue).start(next: { _ in isOpen = true })
        wait("the cache database is open") { isOpen }
        try? FileManager.default.removeItem(at: root)
    }

    func wait(_ what: String, line: UInt = #line, until done: () -> Bool) {
        let end = Date().addingTimeInterval(10)
        while !done(), Date() < end { RunLoop.main.run(until: Date().addingTimeInterval(0.005)) }
        XCTAssertTrue(done(), what, line: line)
    }

    func settle() { RunLoop.main.run(until: Date().addingTimeInterval(0.1)) }
}
