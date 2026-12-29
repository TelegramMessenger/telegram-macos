import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif
@testable import PlatformServices
import PlatformTestSupport
import XCTest

final class Silence: URLProtocol {
    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func startLoading() {}
    override func stopLoading() {}
}

final class DesktopMapTileServerTests: XCTestCase {
    private final class Network: PlatformNetwork {
        struct Opened { let handlers: PlatformSessionHandlers, configuration: URLSessionConfiguration, session: URLSession }
        private let lines = Locked<[Opened]>([])
        var opened: [Opened] { lines.value }
        var answers = true
        func observePath(on queue: DispatchQueue, _ handler: @escaping (PlatformNetworkPath) -> Void) -> PlatformObservation { PlatformBlockObservation {} }
        func completeAll() { opened.forEach { $0.handlers.complete(nil) } }
        func session(_ configuration: URLSessionConfiguration, handlers: PlatformSessionHandlers) -> URLSession? {
            guard answers else { return nil }
            configuration.protocolClasses = [Silence.self]
            let session = URLSession(configuration: configuration)
            lines.add(Opened(handlers: handlers, configuration: configuration, session: session))
            return session
        }
        func answer(line: Int = 0, status: Int = 200, length: Int? = nil, _ parts: [Data], error: Error? = nil) -> Bool {
            let handlers = opened[line].handlers
            guard let response = HTTPURLResponse(url: URL(string: "https://maps.example")!, statusCode: status, httpVersion: nil, headerFields: length.map { ["Content-Length": String($0)] }) else { return false }
            let isTaken = handlers.respond(response) && parts.allSatisfy(handlers.receive)
            handlers.complete(isTaken ? error : URLError(.cancelled))
            return isTaken
        }
    }

    private let network = Network(), address = "https://maps.example/{style}/{look}/{z}/{x}/{y}.png", tile = DesktopMapTile(zoom: 3, x: 5, y: 2)
    private var previous: PlatformServicing!, read: [String] = [], stopped = 0, show: ((PlatformImage?) -> Void)?

    override func setUp() { super.setUp(); previous = Platform.current; Platform.install(Platform.headless(network: network)) }
    override func tearDown() { Platform.install(previous); super.tearDown() }

    private func server(_ address: String) -> DesktopMapTileServer? {
        DesktopMapTileServer(address) { [unowned self] data, completion in
            read.append(String(decoding: data, as: UTF8.self))
            show = completion
            return PlatformBlockObservation { self.stopped += 1 }
        }
    }

    private func openTiles(_ style: PlatformMapStyle = .standard, isDark: Bool = false) throws -> DesktopMapTileTransport { try XCTUnwrap(server(address)?.tiles(style, isDark: isDark)) }
    private func picture(_ side: Int) -> PlatformImage { PlatformImage(width: side, height: side, pixels: PlatformPixels(premultipliedRGBA: Data(repeating: 200, count: side * side * 4)))! }

    func testAnAddressNamesATileAndNothingTravelsOpenly() {
        for address in [address, "HTTPS://maps.example/{z}/{x}/{y}", "http://127.0.0.1:8080/{z}/{x}/{y}", "http://localhost/{z}/{x}/{y}", "http://LOCALHOST/{z}/{x}/{y}"] { XCTAssertNotNil(server(address), address) }
        for address in ["", "https://maps.example/{z}/{x}", "http://maps.example/{z}/{x}/{y}", "file:///{z}/{x}/{y}", "{z}{x}{y}", "https:///{z}/{x}/{y}", "https://:443/{z}/{x}/{y}", "https://{s}.maps.example/{z}/{x}/{y}", "https://maps.example/{z}/{x}/{y}{r}.png"] { XCTAssertNil(server(address), address) }
    }

    func testATileIsLoadedWithoutTracesAndReadByTheHelper() throws {
        var answers: [Int?] = []
        try withExtendedLifetime(openTiles(.satellite, isDark: true).load256RGBA(tile) { answers.append($0?.count) }) {
            let configuration = try XCTUnwrap(network.opened.first?.configuration)
            XCTAssertTrue(configuration.urlCache == nil && configuration.httpCookieStorage == nil && configuration.urlCredentialStorage == nil)
            XCTAssertEqual(configuration.timeoutIntervalForResource, 20)
            XCTAssertEqual(configuration.httpAdditionalHeaders as? [String: String], ["User-Agent": "Telegram", "Accept-Language": "*"])
            XCTAssertTrue(network.answer([Data("ti".utf8), Data("le".utf8)]))
            XCTAssertEqual(read, ["tile"])
            XCTAssertEqual(answers, [])
            show?(picture(512))
            XCTAssertEqual(answers, [256 * 256 * 4])
        }
    }

    func testAnswersThatAreNoTileAreDropped() throws {
        let tiles = try openTiles(), large = Data(count: 1 << 20)
        var answers: [Int?] = [], kept: [PlatformObservation] = []
        for (status, length, parts, error, taken) in [(404, nil as Int?, [Data("no".utf8)], nil as Error?, false), (200, 1 << 20 + 1, [], nil, false), (200, nil, [large, Data(count: 1)], nil, false), (200, nil, [Data("half".utf8)], URLError(.networkConnectionLost), true), (200, nil, [Data("page".utf8)], nil, true)] {
            kept.append(tiles.load256RGBA(tile) { answers.append($0?.count) })
            XCTAssertEqual(network.answer(status: status, length: length, parts, error: error), taken)
        }
        XCTAssertEqual(read, ["page"])
        show?(nil)
        XCTAssertEqual(answers, [nil, nil, nil, nil, nil])
        XCTAssertEqual(network.opened.count, 1)
        withExtendedLifetime(kept) {}
    }

    func testAConnectionServesOneTileAfterTheOther() throws {
        let tiles = try openTiles(), first = tiles.load256RGBA(tile) { _ in }, second = tiles.load256RGBA(tile) { _ in }
        XCTAssertEqual(network.opened.count, 2)
        XCTAssertTrue(network.answer(line: 1, [Data("b".utf8)]))
        let third = tiles.load256RGBA(tile) { _ in }
        XCTAssertEqual(network.opened.count, 2)
        XCTAssertTrue([network.answer(line: 0, [Data("a".utf8)]), network.answer(line: 1, [Data("c".utf8)])].allSatisfy { $0 })
        XCTAssertEqual(read, ["b", "a", "c"])
        withExtendedLifetime((first, second, third)) {}
    }

    func testACancelledTileIsNotRead() throws {
        let tiles = try openTiles()
        tiles.load256RGBA(tile) { _ in }.cancel()
        XCTAssertTrue(network.answer([Data("late".utf8)]))
        XCTAssertEqual(read, [])
        let second = tiles.load256RGBA(tile) { _ in }
        XCTAssertTrue(network.answer([Data("tile".utf8)]))
        second.cancel()
        XCTAssertEqual(stopped, 1)
    }

    func testWithoutANetworkATileAnswersNothing() throws {
        network.answers = false
        var answers: [Int?] = []
        withExtendedLifetime(try openTiles().load256RGBA(tile) { answers.append($0?.count) }) { XCTAssertEqual(answers, [nil]) }
    }

    func testAnAddressIsFilledForEveryTile() {
        XCTAssertEqual(DesktopMapTileServer.filled(address, .satellite, isDark: true, tile), "https://maps.example/satellite/night/3/5/2.png")
        XCTAssertEqual(DesktopMapTileServer.filled(address, .standard, isDark: false, tile), "https://maps.example/map/day/3/5/2.png")
    }

    func testAStyleThatTheAddressDoesNotNameIsLeftToTheMap() throws {
        let plain = try XCTUnwrap(server("https://maps.example/{z}/{x}/{y}"))
        XCTAssertTrue(plain.tiles(.standard, isDark: true) != nil && plain.tiles(.satellite, isDark: false) == nil && server(address)?.tiles(.hybrid, isDark: false) != nil)
    }

    func testConcurrentLoadsAndCompletionsShareIdleConnectionsSafely() throws {
        let tiles = try XCTUnwrap(DesktopMapTileServer(address) { _, done in done(nil); return PlatformBlockObservation {} }?.tiles(.standard, isDark: false))
        let callers = 8, perCaller = 250, completed = Locked(0), stopped = Locked(false), kept = Locked<[PlatformObservation]>([])
        let group = DispatchGroup(), completers = DispatchGroup()
        for index in 0..<4 {
            completers.enter()
            DispatchQueue(label: "test.map-tile.complete.\(index)").async { while !stopped.value { self.network.completeAll() }; completers.leave() }
        }
        for (index, queue) in (0..<callers).map({ ($0, DispatchQueue(label: "test.map-tile.caller.\($0)")) }) {
            for item in 0..<perCaller {
                group.enter()
                queue.async { kept.add(tiles.load256RGBA(DesktopMapTile(zoom: 3, x: index, y: item)) { _ in completed.change { $0 += 1 }; group.leave() }) }
            }
        }
        XCTAssertEqual(group.wait(timeout: .now() + 15), .success)
        stopped.value = true
        XCTAssertEqual(completers.wait(timeout: .now() + 5), .success)
        XCTAssertEqual(completed.value, callers * perCaller)
        withExtendedLifetime(kept) {}
    }
}
