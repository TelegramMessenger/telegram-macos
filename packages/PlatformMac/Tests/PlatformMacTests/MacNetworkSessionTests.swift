import Foundation
import PlatformServices
import XCTest
@testable import PlatformMac

final class MacNetworkSessionTests: XCTestCase {
    private final class Site: URLProtocol {
        override class func canInit(with request: URLRequest) -> Bool { true }
        override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }

        override func startLoading() {
            guard let url = request.url, let client else { return }
            if url.path == "/moved", let target = URL(string: "https://site.test/page"),
               let response = HTTPURLResponse(url: url, statusCode: 302, httpVersion: nil, headerFields: ["Location": target.absoluteString]) {
                client.urlProtocol(self, wasRedirectedTo: URLRequest(url: target), redirectResponse: response)
            }
            if let response = HTTPURLResponse(url: url, statusCode: 200, httpVersion: nil, headerFields: nil) {
                client.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
            }
            client.urlProtocol(self, didLoad: Data("page".utf8))
            client.urlProtocolDidFinishLoading(self)
        }

        override func stopLoading() {}
    }

    private struct Visit {
        var redirects: [String] = []
        var received = Data()
        var error: Error?
    }

    private func visit(_ path: String, respond: Bool = true, receive: Bool = true) throws -> Visit {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [Site.self]
        let done = expectation(description: path)
        var visit = Visit(), handlers = PlatformSessionHandlers()
        handlers.redirect = { visit.redirects.append($0.url?.path ?? ""); return nil }
        handlers.respond = { _ in
            XCTAssertTrue(Thread.isMainThread)
            return respond
        }
        handlers.receive = { visit.received.append($0); return receive }
        handlers.complete = { visit.error = $0; done.fulfill() }
        let session = try XCTUnwrap(MacPlatform.makePlatformServices().network.session(configuration, handlers: handlers))
        defer { session.invalidateAndCancel() }
        session.dataTask(with: try XCTUnwrap(URL(string: "https://site.test" + path))).resume()
        wait(for: [done], timeout: 10)
        return visit
    }

    func testAnAcceptedResponseIsDeliveredWhole() throws {
        let visit = try visit("/page")
        XCTAssertEqual(visit.received, Data("page".utf8))
        XCTAssertNil(visit.error)
    }

    func testARefusedResponseDeliversNothing() throws {
        let visit = try visit("/page", respond: false)
        XCTAssertTrue(visit.received.isEmpty)
        XCTAssertEqual((visit.error as? URLError)?.code, .cancelled)
    }

    func testRefusedBytesCancelTheTransfer() throws {
        XCTAssertEqual((try visit("/page", receive: false).error as? URLError)?.code, .cancelled)
    }

    func testRedirectsAreOffered() throws {
        XCTAssertEqual(try visit("/moved").redirects, ["/page"])
    }
}
