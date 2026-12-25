import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif
import SwiftSignalKit
import XCTest
@testable import WebAppUI

private final class MediaURLProtocol: URLProtocol {
    override class func canInit(with request: URLRequest) -> Bool { request.url?.host == "media.invalid" }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func stopLoading() {}

    override func startLoading() {
        guard let url = request.url, url.lastPathComponent == "file",
              let response = HTTPURLResponse(url: url, statusCode: 200, httpVersion: "HTTP/1.1", headerFields: nil) else {
            client?.urlProtocol(self, didFailWithError: URLError(.networkConnectionLost))
            return
        }
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: Data("body".utf8))
        client?.urlProtocolDidFinishLoading(self)
    }
}

final class WebAppMediaDataTests: XCTestCase {
    func testFailedRequestIsReported() {
        XCTAssertTrue(URLProtocol.registerClass(MediaURLProtocol.self))
        defer { URLProtocol.unregisterClass(MediaURLProtocol.self) }
        let cases: [(String, [Data?])] = [("file", [Data("body".utf8)]), ("failure", [nil])]
        for (path, expected) in cases {
            let finished = expectation(description: path)
            var received: [Data?] = []
            let disposable = webAppMediaData(url: "https://media.invalid/\(path)").start(next: { received.append($0) }, completed: { finished.fulfill() })
            wait(for: [finished], timeout: 5)
            disposable.dispose()
            XCTAssertEqual(received, expected, path)
        }
    }
}
