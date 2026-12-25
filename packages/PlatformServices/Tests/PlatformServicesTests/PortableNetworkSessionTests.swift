#if canImport(FoundationNetworking)
import Foundation
import FoundationNetworking
import XCTest
@testable import PlatformServices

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

private final class Silence: URLProtocol {
    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func startLoading() {}
    override func stopLoading() {}
}

final class PortableNetworkSessionTests: XCTestCase {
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
        let session = try XCTUnwrap(PortableNetworkSession.make(configuration, handlers: handlers))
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

    func testARefusedRedirectIsTheAnswerItself() throws {
        let url = try XCTUnwrap(URL(string: "https://example.org/302")), response = try XCTUnwrap(HTTPURLResponse(url: url, statusCode: 302, httpVersion: nil, headerFields: nil))
        for isAccepted in [true, false] {
            let configuration = URLSessionConfiguration.ephemeral, done = expectation(description: "end")
            configuration.protocolClasses = [Silence.self]
            var statuses: [Int?] = [], failure: Error?, handlers = PlatformSessionHandlers()
            handlers.respond = {
                statuses.append(($0 as? HTTPURLResponse)?.statusCode)
                return isAccepted
            }
            handlers.complete = {
                failure = $0
                done.fulfill()
            }
            let session = try XCTUnwrap(PortableNetworkSession.make(configuration, handlers: handlers)), rules = try XCTUnwrap(session.delegate as? URLSessionTaskDelegate), task = session.dataTask(with: url)
            task.resume()
            rules.urlSession(session, task: task, willPerformHTTPRedirection: response, newRequest: URLRequest(url: url)) { _ in XCTFail("answered") }
            wait(for: [done], timeout: 10)
            XCTAssertEqual(statuses, [302])
            XCTAssertEqual((failure as? URLError)?.code, isAccepted ? nil : .cancelled)
            session.invalidateAndCancel()
        }
    }

    func testRedirectsNeverLoseEncryptionOrLeaveTheWeb() throws {
        func next(_ source: String, _ target: String) throws -> URL? {
            SessionRedirect.next(from: URL(string: source), URLRequest(url: try XCTUnwrap(URL(string: target))))?.url
        }
        for (source, target) in [("https://a.test/", "http://a.test/"), ("https://a.test/", "http://b.test/"), ("wss://a.test/", "ws://a.test/"),
                                 ("wss://a.test/", "http://a.test/"), ("http://a.test/", "file:///c:/secret"), ("http://a.test/", "ftp://a.test/"),
                                 ("https://a.test/", "data:text/plain,a")] {
            XCTAssertNil(try next(source, target), "\(source) \(target)")
        }
        for (source, target) in [("http://a.test/", "https://a.test/"), ("https://a.test/", "https://b.test/"), ("wss://a.test/", "https://a.test/"),
                                 ("HTTPS://A.test/", "https://a.test:443/b")] {
            XCTAssertEqual(try next(source, target)?.absoluteString, target)
        }
    }

    func testOnlyTheSameServerSeesTheHeadersOfTheCaller() throws {
        func key(_ target: String) throws -> String? {
            var request = URLRequest(url: try XCTUnwrap(URL(string: target)))
            request.setValue("made-up", forHTTPHeaderField: "X-Key")
            return SessionRedirect.next(from: URL(string: "https://a.test/"), request)?.value(forHTTPHeaderField: "X-Key")
        }
        XCTAssertEqual(try key("https://a.test:443/b"), "made-up")
        for target in ["https://a.test:444/", "https://b.a.test/", "https://b.test/"] { XCTAssertNil(try key(target), target) }
    }
}
#endif
