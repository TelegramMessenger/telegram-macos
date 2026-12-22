import Foundation
#if os(Linux) || os(Windows)
import FoundationNetworking
#endif
@testable import FoundationUtils
import XCTest

private final class MetadataProtocol: URLProtocol {
    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }

    override func startLoading() {
        XCTAssertEqual(request.httpMethod, "HEAD")
        XCTAssertEqual(request.value(forHTTPHeaderField: "Accept-Encoding"), "identity")
        XCTAssertFalse(request.httpShouldHandleCookies)
        if request.url?.lastPathComponent == "pending" { return }
        guard let url = request.url, let status = Int(url.lastPathComponent),
              let response = HTTPURLResponse(url: url, statusCode: status, httpVersion: "HTTP/1.1", headerFields: ["content-length": "7654321"]) else {
            client?.urlProtocol(self, didFailWithError: URLError(.notConnectedToInternet))
            return
        }
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        client?.urlProtocolDidFinishLoading(self)
    }

    override func stopLoading() {}
}

final class FileDownloadTests: XCTestCase {
    func testCancellingPendingProbeCompletesOnceWithoutSize() throws {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [MetadataProtocol.self]
        let session = URLSession(configuration: configuration)
        defer { session.invalidateAndCancel() }
        let done = expectation(description: "cancelled")
        done.assertForOverFulfill = true
        let task = FileDownload.getFileSize(url: "https://example.org/pending", session: session) { size in
            XCTAssertNil(size)
            done.fulfill()
        }
        try XCTUnwrap(task).cancel()
        waitForExpectations(timeout: 3)
    }

    func testHeadSuccessErrorPagePartialAndOffline() {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [MetadataProtocol.self]
        let session = URLSession(configuration: configuration)
        defer { session.invalidateAndCancel() }
        for path in ["200", "404", "206", "405", "offline"] {
            let done = expectation(description: path)
            let task = FileDownload.getFileSize(url: "https://example.org/\(path)", session: session) { size in
                XCTAssertEqual(size, path == "200" ? 7654321 : nil)
                done.fulfill()
            }
            XCTAssertNotNil(task)
        }
        waitForExpectations(timeout: 3)
    }

    func testUnusableAddressesCompleteWithoutLoading() {
        for url in ["", "relative", "file:///tmp/item", "https://", "https://user@example.org/path"] {
            var calls = 0
            let task = FileDownload.getFileSize(url: url) { size in
                calls += 1
                XCTAssertNil(size)
            }
            XCTAssertNil(task)
            XCTAssertEqual(calls, 1)
        }
    }

    func testOnlyUnambiguousRepresentationLengths() throws {
        let url = try XCTUnwrap(URL(string: "https://example.org/file"))
        func size(_ headers: [String: String]) -> Int64? {
            FileDownload.size(HTTPURLResponse(url: url, statusCode: 200, httpVersion: "HTTP/1.1", headerFields: headers))
        }
        XCTAssertEqual(size(["Content-Length": "0"]), 0)
        XCTAssertEqual(size(["Content-Length": " 9223372036854775807 "]), Int64.max)
        XCTAssertNil(size([:]))
        for value in ["", "-1", "+9", "1, 2", "1.5", "9223372036854775808"] {
            XCTAssertNil(size(["Content-Length": value]), value)
        }
        XCTAssertNil(size(["Content-Length": "8", "Content-Range": "bytes 0-7/20"]))
        XCTAssertNil(size(["Content-Length": "8", "Transfer-Encoding": "chunked"]))
        XCTAssertNil(size(["Content-Length": "8", "Content-Encoding": "gzip"]))
    }
}
