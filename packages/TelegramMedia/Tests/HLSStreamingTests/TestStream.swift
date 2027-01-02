import AccountTestSupport
import SwiftSignalKit
import TelegramCore
import XCTest

func makeTestFile(id: Int64 = 1, mimeType: String = "application/octet-stream", size: Int64? = 1024, attributes: [TelegramMediaFileAttribute] = [], alternatives: [TelegramMediaFile] = []) -> TelegramMediaFile {
    TelegramMediaFile(fileId: EngineMedia.Id(namespace: 0, id: id), partialReference: nil, resource: LocalFileMediaResource(fileId: id, size: size), previewRepresentations: [], videoThumbnails: [], immediateThumbnailData: nil, mimeType: mimeType, size: size, attributes: attributes, alternativeRepresentations: alternatives)
}

final class TestServer {
    private let lock = NSLock()
    private var subscribers: [(id: String, subscriber: Subscriber<EngineMediaResourceDataFetchResult, EngineMediaResourceDataFetchError>)] = []
    private var stopped = 0, end: Int64 = 0

    var requests: [String] { lock.withLock { subscribers.map(\.id) } }
    var active: Int { lock.withLock { subscribers.count - stopped } }
    var askedEnd: Int64 { lock.withLock { end } }

    func fetch(_ resource: EngineRawMediaResource, _ ranges: Signal<[Range<Int64>], NoError>) -> Signal<EngineMediaResourceDataFetchResult, EngineMediaResourceDataFetchError> {
        Signal { [self] subscriber in
            lock.withLock { subscribers.append((resource.id.stringRepresentation, subscriber)) }
            let asked = ranges.start(next: { ranges in self.lock.withLock { self.end = ranges.map(\.upperBound).max() ?? 0 } })
            return ActionDisposable {
                asked.dispose()
                self.lock.withLock { self.stopped += 1 }
            }
        }
    }

    func send(_ data: Data, at offset: Int64 = 0, end: Bool = false, to file: TelegramMediaFile? = nil) {
        lock.withLock { subscribers.last { file == nil || $0.id == file?.resource.id.stringRepresentation } }?.subscriber.putNext(.dataPart(resourceOffset: offset, data: data, range: 0 ..< Int64(data.count), complete: end))
    }

    func fail() { lock.withLock { subscribers.last }?.subscriber.putError(.generic) }
}

class MediaBoxTestCase: XCTestCase {
    let server = TestServer()
    private let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
    private(set) var engine: TelegramEngine!

    override func setUpWithError() throws {
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        engine = TelegramEngine(account: try OfflineAccount.open(at: root.path).account)
        engine.account.postbox.mediaBox.fetchResource = { [server] resource, ranges, _ in server.fetch(resource, ranges |> map { $0.map(\.0) }) }
    }

    override func tearDown() {
        var isOpen = false
        let _ = (engine.account.postbox.mediaBox.cacheStorageBox.totalSize() |> deliverOnMainQueue).start(next: { _ in isOpen = true })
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
