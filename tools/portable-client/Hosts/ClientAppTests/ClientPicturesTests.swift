@testable import ClientApp
import Foundation
import ImageDecodeIsolated
import PlatformServices
import TelegramCore
import XCTest

final class ClientPicturesTests: XCTestCase {
    private final class Observation: PlatformObservation {
        private let end: () -> Void

        init(_ end: @escaping () -> Void) { self.end = end }

        func cancel() { end() }
    }

    private final class Shortages: PlatformMemoryPressure {
        private(set) var handlers: [UUID: (PlatformMemoryPressureLevel) -> Void] = [:]

        func observe(on queue: DispatchQueue, _ handler: @escaping (PlatformMemoryPressureLevel) -> Void) -> PlatformObservation {
            XCTAssertEqual(queue.label, DispatchQueue.main.label)
            let id = UUID()
            handlers[id] = handler
            return Observation { [weak self] in self?.handlers[id] = nil }
        }

        func report(_ level: PlatformMemoryPressureLevel) { handlers.values.forEach { $0(level) } }
    }

    private let shortages = Shortages(), helpers = HeadlessIsolatedHelpers(), helper = IsolatedHelper.imageDecode.name
    private let folder = FileManager.default.temporaryDirectory.appendingPathComponent("client-pictures-" + UUID().uuidString)
    private var onScreen: [URL] = []
    private var held: [() -> Void]?
    private var decoded: Int { helpers.receivedPayloads(of: helper).count }

    private static func answer(_ body: Data) -> HeadlessIsolatedHelpers.Answer {
        guard let request = ImageDecodeRequest(body), let image = DecodedImage(width: 2, height: 2, pixels: Array(repeating: 255, count: 16)) else { return .failure(.malformedInput) }
        return request.input == Data("broken".utf8) ? .failure(.unsupportedInput) : .reply(ImageDecodeReply.encode(image))
    }

    override func setUpWithError() throws {
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        helpers.handle(helper) { request, answer in
            DispatchQueue.main.async { [weak self] in
                let finish = { answer(Self.answer(request.payload)) }
                if self?.held == nil { finish() } else { self?.held?.append(finish) }
            }
        }
    }

    override func tearDownWithError() throws { try FileManager.default.removeItem(at: folder) }

    private func file(_ name: String, _ content: String = "picture") throws -> URL {
        let file = folder.appendingPathComponent(name)
        try Data(content.utf8).write(to: file)
        return file
    }

    private func pictures(_ account: Account) -> ClientPictures {
        let service = IsolatedTransport(helper: .imageDecode, backend: helpers)
        var drawn: ClientPictures?
        let pictures = ClientPictures(account, decoder: ImageDecodeIsolatedClient { service }, memory: shortages) { [weak self] in
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.1) { self?.onScreen.forEach { _ = drawn?.image($0, edge: 8) } }
        }
        drawn = pictures
        addTeardownBlock { drawn = nil }
        return pictures
    }

    private func wait(_ time: TimeInterval) { RunLoop.main.run(until: Date().addingTimeInterval(time)) }

    private func load(_ file: URL, _ pictures: ClientPictures, line: UInt = #line) {
        let end = Date().addingTimeInterval(5)
        while pictures.image(file, edge: 8) == nil, Date() < end { wait(0.01) }
        XCTAssertNotNil(pictures.image(file, edge: 8), line: line)
    }

    func testAShortageFreesWhatIsNotOnScreen() throws {
        let sample = try SampleApp(self, opensSettings: false), store = pictures(sample.account)
        for level in [PlatformMemoryPressureLevel.warning, .critical] {
            let shown = try file("shown \(level)"), hidden = try file("hidden \(level)")
            [shown, hidden].forEach { load($0, store) }
            let image = store.image(shown, edge: 8), before = decoded
            wait(1.2)
            onScreen = [shown]
            shortages.report(level)
            wait(1.5)
            XCTAssertTrue(store.image(shown, edge: 8) === image)
            XCTAssertEqual(decoded, before)
            XCTAssertNil(store.image(hidden, edge: 8))
            load(hidden, store)
            XCTAssertEqual(decoded, before + 1)
        }
    }

    func testAPictureUsedAfterTheShortageStays() throws {
        let sample = try SampleApp(self, opensSettings: false), store = pictures(sample.account), file = try file("opened")
        load(file, store)
        let image = store.image(file, edge: 8)
        shortages.report(.critical)
        wait(0.3)
        XCTAssertTrue(store.image(file, edge: 8) === image)
        wait(1.2)
        XCTAssertTrue(store.image(file, edge: 8) === image)
    }

    func testLoadingAndBrokenPicturesAreLeftAlone() throws {
        let sample = try SampleApp(self, opensSettings: false), store = pictures(sample.account), broken = try file("broken", "broken"), slow = try file("slow")
        XCTAssertNil(store.image(broken, edge: 8))
        wait(0.3)
        held = []
        XCTAssertNil(store.image(slow, edge: 8))
        wait(0.3)
        let before = decoded, waiting = try XCTUnwrap(held)
        XCTAssertEqual(waiting.count, 1)
        held = nil
        shortages.report(.critical)
        wait(1.5)
        XCTAssertNil(store.image(slow, edge: 8))
        XCTAssertNil(store.image(broken, edge: 8))
        XCTAssertEqual(decoded, before)
        waiting.forEach { $0() }
        load(slow, store)
        XCTAssertEqual(decoded, before)
    }

    func testEveryStoreListensUntilItIsGone() throws {
        let sample = try SampleApp(self, opensSettings: false), service = IsolatedTransport(helper: .imageDecode, backend: helpers)
        var stores = (0 ..< 2).map { _ in ClientPictures(sample.account, decoder: ImageDecodeIsolatedClient { service }, memory: shortages) {} }
        let file = try file("shared")
        stores.forEach { load(file, $0) }
        XCTAssertEqual(shortages.handlers.count, 2)
        shortages.report(.warning)
        wait(1.5)
        stores.forEach { XCTAssertNil($0.image(file, edge: 8)) }
        shortages.report(.warning)
        stores.removeAll()
        wait(1.2)
        XCTAssertTrue(shortages.handlers.isEmpty)
    }
}
