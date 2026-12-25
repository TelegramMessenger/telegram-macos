import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif
@testable import PlatformServices
import XCTest

final class DesktopMapTileServerTests: XCTestCase {
    private final class Network: PlatformNetwork {
        struct Opened { let handlers: PlatformSessionHandlers, configuration: URLSessionConfiguration, session: URLSession }
        var opened: [Opened] = [], answers = true

        func observePath(on queue: DispatchQueue, _ handler: @escaping (PlatformNetworkPath) -> Void) -> PlatformObservation { PlatformBlockObservation {} }

        func session(_ configuration: URLSessionConfiguration, handlers: PlatformSessionHandlers) -> URLSession? {
            guard answers else { return nil }
            configuration.protocolClasses = [Silence.self]
            let session = URLSession(configuration: configuration)
            opened.append(Opened(handlers: handlers, configuration: configuration, session: session))
            return session
        }

        func answer(line: Int = 0, status: Int = 200, length: Int? = nil, _ parts: [Data], error: Error? = nil) -> Bool {
            let handlers = opened[line].handlers, headers = length.map { ["Content-Length": String($0)] }
            guard let response = HTTPURLResponse(url: URL(string: "https://maps.example")!, statusCode: status, httpVersion: nil, headerFields: headers) else { return false }
            let isTaken = handlers.respond(response) && parts.allSatisfy(handlers.receive)
            handlers.complete(isTaken ? error : URLError(.cancelled))
            return isTaken
        }
    }

    private final class Silence: URLProtocol {
        override class func canInit(with request: URLRequest) -> Bool { true }
        override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
        override func startLoading() {}
        override func stopLoading() {}
    }

    private let network = Network(), address = "https://maps.example/{style}/{look}/{z}/{x}/{y}.png", tile = DesktopMapTile(zoom: 3, x: 5, y: 2)
    private var previous: PlatformServicing!, read: [String] = [], stopped = 0, show: ((PlatformImage?) -> Void)?

    override func setUp() {
        super.setUp()
        previous = Platform.current
        Platform.install(Platform.headless(network: network))
    }

    override func tearDown() {
        Platform.install(previous)
        super.tearDown()
    }

    private func server(_ address: String) -> DesktopMapTileServer? {
        DesktopMapTileServer(address) { [unowned self] data, completion in
            read.append(String(decoding: data, as: UTF8.self))
            show = completion
            return PlatformBlockObservation { self.stopped += 1 }
        }
    }

    private func picture(_ side: Int) -> PlatformImage { PlatformImage(width: side, height: side, pixels: PlatformPixels(premultipliedRGBA: Data(repeating: 200, count: side * side * 4)))! }

    func testAnAddressNamesATileAndNothingTravelsOpenly() {
        for address in [address, "http://127.0.0.1:8080/{z}/{x}/{y}", "http://localhost/{z}/{x}/{y}"] { XCTAssertNotNil(server(address), address) }
        for address in ["", "https://maps.example/{z}/{x}", "http://maps.example/{z}/{x}/{y}", "file:///{z}/{x}/{y}", "{z}{x}{y}", "https:///{z}/{x}/{y}", "https://:443/{z}/{x}/{y}", "https://{s}.maps.example/{z}/{x}/{y}", "https://maps.example/{z}/{x}/{y}{r}.png"] { XCTAssertNil(server(address), address) }
    }

    func testATileIsLoadedWithoutTracesAndReadByTheHelper() throws {
        let tiles = try XCTUnwrap(server(address)?.tiles(.satellite, isDark: true))
        var answers: [Int?] = []
        let load = tiles.load256RGBA(tile) { answers.append($0?.count) }
        let configuration = try XCTUnwrap(network.opened.first?.configuration)
        XCTAssertNil(configuration.urlCache)
        XCTAssertNil(configuration.httpCookieStorage)
        XCTAssertNil(configuration.urlCredentialStorage)
        XCTAssertEqual(configuration.timeoutIntervalForResource, 20)
        XCTAssertEqual(configuration.httpAdditionalHeaders as? [String: String], ["User-Agent": "Telegram", "Accept-Language": "*"])
        XCTAssertTrue(network.answer([Data("ti".utf8), Data("le".utf8)]))
        XCTAssertEqual(read, ["tile"])
        XCTAssertEqual(answers, [])
        show?(picture(512))
        XCTAssertEqual(answers, [256 * 256 * 4])
        withExtendedLifetime(load) {}
    }

    func testAnswersThatAreNoTileAreDropped() throws {
        let tiles = try XCTUnwrap(server(address)?.tiles(.standard, isDark: false)), large = Data(count: 1 << 20)
        var answers: [Int?] = []
        let load = tiles.load256RGBA(tile) { answers.append($0?.count) }
        XCTAssertFalse(network.answer(status: 404, [Data("no".utf8)]))
        let second = tiles.load256RGBA(tile) { answers.append($0?.count) }
        XCTAssertFalse(network.answer(length: 1 << 20 + 1, []))
        let third = tiles.load256RGBA(tile) { answers.append($0?.count) }
        XCTAssertFalse(network.answer([large, Data(count: 1)]))
        let fourth = tiles.load256RGBA(tile) { answers.append($0?.count) }
        XCTAssertTrue(network.answer([Data("half".utf8)], error: URLError(.networkConnectionLost)))
        XCTAssertEqual(read, [])
        let fifth = tiles.load256RGBA(tile) { answers.append($0?.count) }
        XCTAssertTrue(network.answer([Data("page".utf8)]))
        show?(nil)
        XCTAssertEqual(answers, [nil, nil, nil, nil, nil])
        XCTAssertEqual(network.opened.count, 1)
        withExtendedLifetime((load, second, third, fourth, fifth)) {}
    }

    func testAConnectionServesOneTileAfterTheOther() throws {
        let tiles = try XCTUnwrap(server(address)?.tiles(.standard, isDark: false))
        let first = tiles.load256RGBA(tile) { _ in }, second = tiles.load256RGBA(tile) { _ in }
        XCTAssertEqual(network.opened.count, 2)
        XCTAssertTrue(network.answer(line: 1, [Data("b".utf8)]))
        let third = tiles.load256RGBA(tile) { _ in }
        XCTAssertEqual(network.opened.count, 2)
        XCTAssertTrue(network.answer(line: 0, [Data("a".utf8)]))
        XCTAssertTrue(network.answer(line: 1, [Data("c".utf8)]))
        XCTAssertEqual(read, ["b", "a", "c"])
        withExtendedLifetime((first, second, third)) {}
    }

    func testACancelledTileIsNotRead() throws {
        let tiles = try XCTUnwrap(server(address)?.tiles(.standard, isDark: false))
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
        let load = try XCTUnwrap(server(address)?.tiles(.standard, isDark: false)).load256RGBA(tile) { answers.append($0?.count) }
        XCTAssertEqual(answers, [nil])
        withExtendedLifetime(load) {}
    }

    func testAnAddressIsFilledForEveryTile() {
        XCTAssertEqual(DesktopMapTileServer.filled(address, .satellite, isDark: true, tile), "https://maps.example/satellite/night/3/5/2.png")
        XCTAssertEqual(DesktopMapTileServer.filled(address, .standard, isDark: false, tile), "https://maps.example/map/day/3/5/2.png")
    }

    func testAStyleThatTheAddressDoesNotNameIsLeftToTheMap() throws {
        let plain = try XCTUnwrap(server("https://maps.example/{z}/{x}/{y}"))
        XCTAssertNotNil(plain.tiles(.standard, isDark: true))
        XCTAssertNil(plain.tiles(.satellite, isDark: false))
        XCTAssertNotNil(server(address)?.tiles(.hybrid, isDark: false))
    }
}
