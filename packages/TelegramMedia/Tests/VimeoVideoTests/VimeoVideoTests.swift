import Foundation
#if os(Linux) || os(Windows)
import FoundationNetworking
#endif
@testable import VimeoVideo
import XCTest

private let thumbnails = #"{"video": {"thumbs": {"640": "https://i.example/640.jpg"}}, "request": {"files": "#
private let heights = ["1080", "720", "540", "480", "360", "270"]

private func answer(_ files: String...) -> String {
    thumbnails + #"{"progressive": ["# + files.joined(separator: ",") + "]}}}"
}

private func file(_ quality: String, _ name: String? = nil) -> String {
    #"{"quality": "# + quality + #", "url": "https://v.example/"# + (name ?? quality.filter(\.isNumber) + ".mp4") + #""}"#
}

private func stream(_ text: String, status: Int? = 200, error: Error? = nil) -> Result<String, VimeoFailure> {
    vimeoStream(status: status, answer: Data(text.utf8), error: error).map(\.absoluteString)
}

private final class VimeoProtocol: URLProtocol {
    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }

    override func startLoading() {
        guard let url = request.url, let status = Int(url.pathComponents[2]), status > 0,
              let response = HTTPURLResponse(url: url, statusCode: status, httpVersion: "HTTP/1.1", headerFields: nil) else {
            client?.urlProtocol(self, didFailWithError: URLError(.notConnectedToInternet))
            return
        }
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: Data(answer(file(#""720p""#)).utf8))
        client?.urlProtocolDidFinishLoading(self)
    }

    override func stopLoading() {}
}

final class VimeoVideoTests: XCTestCase {
    func testRequestAndAddresses() throws {
        for address in ["https://vimeo.com/76979871", "https://player.vimeo.com/video/76979871", "vimeo.com/channels/staff/76979871", "76979871"] {
            let request = try XCTUnwrap(vimeoRequest(address))
            XCTAssertEqual(request.url?.absoluteString, "https://player.vimeo.com/video/76979871/config")
            XCTAssertEqual(request.allHTTPHeaderFields, ["Content-Type": "application/json", "Referer": "https://vimeo.com/76979871"])
            XCTAssertEqual(request.httpMethod, "GET")
        }
        for address in ["", "/", "https://vimeo.com", "https://vimeo.com/76979871/", "https://vimeo.com/76979871?a=1", "https://vimeo.com/76979871#t=1", "https://vimeo.com/about", "https://vimeo.com/-1", "https://vimeo.com/7 6"] {
            XCTAssertNil(vimeoRequest(address), address)
        }
    }

    func testHighestKnownQualityWins() {
        XCTAssertEqual(stream(answer(file(#""720p""#))), .success("https://v.example/720.mp4"))
        for first in heights.indices {
            let files = heights[first...].reversed().map { file("\"\($0)p\"") } + [file(#""1440p""#), file(#""240p""#)]
            XCTAssertEqual(stream(answer(files.joined(separator: ","))), .success("https://v.example/\(heights[first]).mp4"))
        }
        XCTAssertEqual(stream(answer(file("360"), file("540"))), .success("https://v.example/540.mp4"))
        XCTAssertEqual(stream(answer(file(#""720p""#, "a.mp4"), file(#""720p""#, "b.mp4?s=1"))), .success("https://v.example/b.mp4?s=1"))
        XCTAssertEqual(stream(answer(file(#""1080p""#, "a.webm"), file(#""360p""#))), .success("https://v.example/360.mp4"))
    }

    func testAnswersWithoutUsableStream() {
        for text in [answer(), answer(file(#""1440p""#)), answer(file(#""720p""#, "a.webm")), thumbnails + "{}}}", thumbnails + "null}}",
                     thumbnails + #"{"hls": {"url": "https://v.example/a.m3u8"}, "dash": {}, "progressive": []}}}"#,
                     thumbnails + #"{"progressive": {"url": "a.mp4"}}}}"#, #"{"video": {"thumbs": {"640": null}}, "request": []}"#] {
            XCTAssertEqual(stream(text), .failure(.noSuitableStream), text)
        }
        for text in ["{}", "[]", #"{"video": null}"#, #"{"video": "a"}"#, #"{"video": {}}"#, #"{"video": {"thumbs": {}}}"#, #"{"video": {"thumbs": 1}}"#, #"{"video": {"thumbs": null}}"#] {
            XCTAssertEqual(stream(text), .failure(.restricted), text)
        }
    }

    func testWrongTypesInOneFileKeepTheOthers() {
        let broken = ["null", "1", "[]", #""a.mp4""#, "{}", #"{"quality": "1080p"}"#, #"{"quality": "1080p", "url": null}"#, #"{"quality": "1080p", "url": 5}"#,
                      #"{"quality": null, "url": "https://v.example/a.mp4"}"#, #"{"quality": {}, "url": "https://v.example/a.mp4"}"#, #"{"url": "https://v.example/a.mp4"}"#]
        for item in broken {
            XCTAssertEqual(stream(answer(item, file(#""480p""#), item)), .success("https://v.example/480.mp4"), item)
        }
    }

    func testErrorPagesAndFailures() {
        let good = answer(file(#""720p""#))
        for text in ["<html><body>Sorry</body></html>", "", String(good.dropLast())] {
            XCTAssertEqual(stream(text), .failure(.invalidIdentifier))
        }
        for (status, failure) in [(403, VimeoFailure.restricted), (404, .removed), (204, .unknown), (429, .unknown), (500, .unknown)] {
            XCTAssertEqual(stream(good, status: status), .failure(failure))
            XCTAssertEqual(stream(good, status: status, error: URLError(.cancelled)), .failure(failure))
        }
        XCTAssertEqual(stream("", status: nil, error: URLError(.timedOut)), .failure(.network))
        XCTAssertEqual(stream(good, error: URLError(.networkConnectionLost)), .failure(.network))
        XCTAssertEqual(stream("", status: nil, error: CocoaError(.fileNoSuchFile)), .failure(.unknown))
        XCTAssertEqual(stream(good + String(repeating: " ", count: maximumVimeoAnswer - good.utf8.count)), .success("https://v.example/720.mp4"))
        XCTAssertEqual(stream(good + String(repeating: " ", count: maximumVimeoAnswer - good.utf8.count + 1)), .failure(.unknown))
    }

    func testEveryFetchCompletesOnceOnTheMainQueue() {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [VimeoProtocol.self]
        let session = URLSession(configuration: configuration)
        defer { session.invalidateAndCancel() }
        let expected: [(String, Result<URL, VimeoFailure>)] = [
            ("200", .success(URL(string: "https://v.example/720.mp4")!)), ("403", .failure(.restricted)), ("404", .failure(.removed)),
            ("500", .failure(.unknown)), ("0", .failure(.network)), ("about", .failure(.invalidIdentifier)), ("", .failure(.invalidIdentifier)),
        ]
        for (path, result) in expected {
            let done = expectation(description: path)
            fetchVimeoStream("https://vimeo.com/" + path, session: session) {
                XCTAssertTrue(Thread.isMainThread)
                XCTAssertEqual($0, result, path)
                done.fulfill()
            }
        }
        waitForExpectations(timeout: 10)
        RunLoop.main.run(until: Date().addingTimeInterval(0.1))
    }
}
