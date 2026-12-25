#if canImport(FoundationNetworking)
import Foundation
import FoundationNetworking
import PlatformServices
import XCTest

private final class Answer: URLProtocol {
    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }

    override func startLoading() {
        guard let url = request.url, let status = Int(url.lastPathComponent), let response = HTTPURLResponse(url: url, statusCode: status, httpVersion: "HTTP/1.1", headerFields: nil) else {
            client?.urlProtocol(self, didFailWithError: URLError(.notConnectedToInternet))
            return
        }
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: Data("answer".utf8))
        client?.urlProtocolDidFinishLoading(self)
    }

    override func stopLoading() {}
}

final class PlatformSessionTests: XCTestCase {
    private func load(_ path: String, receives: Bool = true) throws -> (status: Int?, data: Data, error: Error?) {
        let configuration = URLSessionConfiguration.ephemeral, done = expectation(description: path)
        configuration.protocolClasses = [Answer.self]
        var status: Int?, data = Data(), failure: Error?, handlers = PlatformSessionHandlers()
        handlers.respond = {
            status = ($0 as? HTTPURLResponse)?.statusCode
            return status == 200
        }
        handlers.receive = {
            data += $0
            return receives
        }
        handlers.complete = {
            failure = $0
            done.fulfill()
        }
        let session = PlatformSession.make(configuration, handlers: handlers)
        session.dataTask(with: try XCTUnwrap(URL(string: "https://example.org/" + path))).resume()
        wait(for: [done], timeout: 10)
        session.invalidateAndCancel()
        return (status, data, failure)
    }

    func testAnAcceptedAnswer() throws {
        let answer = try load("200")
        XCTAssertEqual(answer.status, 200)
        XCTAssertEqual(answer.data, Data("answer".utf8))
        XCTAssertNil(answer.error)
    }

    func testARefusedAnswerGivesNoData() throws {
        let answer = try load("404")
        XCTAssertEqual(answer.status, 404)
        XCTAssertTrue(answer.data.isEmpty)
        XCTAssertNotNil(answer.error)
    }

    func testStoppingAndFailing() throws {
        XCTAssertNotNil(try load("200", receives: false).error)
        XCTAssertNotNil(try load("offline").error)
    }
}
#endif
