import Foundation
import PlatformServices
import XCTest

package protocol WebTestHost: AnyObject {
    associatedtype Page
    init()
    var pages: [Page] { get }
    var refuses: Bool { get set }
    var views: PlatformWebViews { get }
    var recordsFilesAndResize: Bool { get }
    func settle()
}

package final class TestBrowser<Host: WebTestHost> {
    private let host = Host()
    package var page: Host.Page { host.pages[0] }
    package private(set) var view: PlatformWebView!
    package var log: [String] = [], loads: [PlatformWebLoad?] = [], messages: [PlatformWebMessage] = []
    package var answer: (PlatformWebNavigationRequest) -> Bool? = { _ in true }
    package var questions: [PlatformReply<Bool>] = [], confirms: [PlatformReply<Bool>] = [], files: [PlatformReply<[URL]?>] = []
    package var captures: [(PlatformWebCapture, PlatformReply<PlatformWebCaptureAnswer>)] = []

    package init(_ setup: PlatformWebViewSetup = PlatformWebViewSetup(messageName: "app"), refuses: Bool = false) {
        host.refuses = refuses
        view = host.views.makeView(setup) { [unowned self] in receive($0) }
    }

    private func receive(_ event: PlatformWebEvent) {
        switch event {
        case let .decide(request, reply):
            log.append("decide \(request.url?.absoluteString ?? "none") \(request.target)\(request.isLink ? " link" : "")")
            if let answer = answer(request) { reply(answer) } else { questions.append(reply) }
        case .started: log.append("started")
        case let .redirected(load): log.append("redirected"); loads.append(load)
        case let .committed(load): log.append("committed"); loads.append(load)
        case .finished: log.append("finished")
        case let .failed(error, isCommitted): log.append("failed \(error)\(isCommitted ? " shown" : "")")
        case let .message(message): messages.append(message)
        case let .title(title): log.append("title \(title)")
        case let .address(url): log.append("address \(url.absoluteString)")
        case let .canGoBack(isPossible): log.append("back \(isPossible)")
        case let .newWindow(url): log.append("window \(url.absoluteString)")
        case .closed: log.append("closed")
        case let .alert(text, reply): log.append("alert \(text)"); reply(())
        case let .confirm(text, reply): log.append("confirm \(text)"); confirms.append(reply)
        case let .chooseFiles(multiple, folders, reply) where host.recordsFilesAndResize: log.append("files \(multiple) \(folders)"); files.append(reply)
        case let .capture(kind, reply): captures.append((kind, reply))
        case .resized where host.recordsFilesAndResize: log.append("resized")
        case .progress, .window, .resized, .chooseFiles: break
        }
    }

    package func load(_ address: String) -> PlatformWebLoad? { view.load(PlatformWebRequest(URL(string: address)!)) }
    package func take() -> [String] { defer { log = [] }; return log }

    package static func checkBlockedLoads(_ address: String) {
        let setup = PlatformWebViewSetup(messageName: "app")
        setup.enableLockdown(ephemeral: false)
        for browser in [TestBrowser(setup), TestBrowser(refuses: true)] {
            XCTAssertNotNil(browser.load(address))
            XCTAssertEqual(browser.take(), [])
            browser.host.settle()
            XCTAssertEqual(browser.take(), ["failed other"])
            XCTAssertTrue(browser.host.pages.isEmpty)
            XCTAssertFalse(browser.view.canFind)
            XCTAssertNil(browser.view.host)
            XCTAssertFalse(browser.host.views.opensLockedDownPages)
        }
    }

    package func checkScriptAddress(_ calls: @autoclosure () -> [String]) {
        _ = load("javascript:alert(1)")
        host.settle()
        XCTAssertEqual(take(), ["failed other"])
        XCTAssertEqual(calls(), [])
    }

    package static func checkScheme(checkPage: (Host.Page) -> Void = { _ in }, _ send: (Host.Page, String, @escaping (PlatformWebResponse?) -> Void) -> Void) {
        let setup = PlatformWebViewSetup(messageName: "app")
        var replies: [PlatformReply<Result<PlatformWebResponse, Error>>] = []
        setup.loaders = ["Site": { url, reply in replies.append(reply); return nil }]
        let browser = TestBrowser(setup)
        checkPage(browser.page)
        var statuses: [Int?] = []
        for address in ["site://a/b", "site://a/c", "https://a.test"] {
            send(browser.page, address) { statuses.append($0?.status) }
        }
        replies[0](.success(PlatformWebResponse(status: 201, headers: [:], body: Data())))
        replies.removeAll()
        XCTAssertEqual(statuses, [nil, 201, nil])
    }
}
