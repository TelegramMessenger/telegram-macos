@testable import AppUpdates
import ContentDigest
import Foundation
#if os(Linux) || os(Windows)
import FoundationNetworking
#endif
@testable import FoundationUtils
import PlatformServices
import XCTest

private final class UpdateServer: URLProtocol {
    static var files: [String: Data] = [:]
    static var requested: [String] = [], ranges: [String?] = []
    static var end: Int?, ignoresRanges = false

    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }

    override func startLoading() {
        guard let url = request.url else { return }
        Self.requested.append(url.lastPathComponent)
        let data = Self.files[url.lastPathComponent], isArchive = url.lastPathComponent != "feed", range = request.value(forHTTPHeaderField: "Range")
        if isArchive { Self.ranges.append(range) }
        let start = Self.ignoresRanges ? nil : range.flatMap { Int($0.dropFirst("bytes=".count).dropLast()) }, isCut = isArchive && Self.end != nil
        let headers = start.map { ["Content-Range": "bytes \($0)-\((data?.count ?? 0) - 1)/\(data?.count ?? 0)"] }
        client?.urlProtocol(self, didReceive: HTTPURLResponse(url: url, statusCode: data == nil ? 404 : start == nil ? 200 : 206, httpVersion: "HTTP/1.1", headerFields: headers)!, cacheStoragePolicy: .notAllowed)
        if let data { client?.urlProtocol(self, didLoad: Data(data[(start ?? 0) ..< (isCut ? Self.end! : data.count)])) }
        if isCut { client?.urlProtocol(self, didFailWithError: URLError(.networkConnectionLost)) } else { client?.urlProtocolDidFinishLoading(self) }
    }

    override func stopLoading() {}
}

private final class ServerNetwork: PlatformNetwork {
    static var redirect: ((URLRequest) -> URLRequest?)?
    func observePath(on queue: DispatchQueue, _ handler: @escaping (PlatformNetworkPath) -> Void) -> PlatformObservation { Platform.headless().network.observePath(on: queue, handler) }

    func session(_ configuration: URLSessionConfiguration, handlers: PlatformSessionHandlers) -> URLSession? {
        Self.redirect = handlers.redirect
        configuration.protocolClasses = [UpdateServer.self]
        #if canImport(FoundationNetworking)
        return PortableNetworkSession.make(configuration, handlers: handlers)
        #else
        return URLSession(configuration: configuration, delegate: Delegate(handlers), delegateQueue: .main)
        #endif
    }

    #if !canImport(FoundationNetworking)
    private final class Delegate: NSObject, URLSessionDataDelegate, @unchecked Sendable {
        private let handlers: PlatformSessionHandlers

        init(_ handlers: PlatformSessionHandlers) { self.handlers = handlers }

        func urlSession(_ session: URLSession, dataTask: URLSessionDataTask, didReceive response: URLResponse, completionHandler: @escaping (URLSession.ResponseDisposition) -> Void) {
            completionHandler(handlers.respond(response) ? .allow : .cancel)
        }

        func urlSession(_ session: URLSession, dataTask: URLSessionDataTask, didReceive data: Data) {
            if !handlers.receive(data) { dataTask.cancel() }
        }

        func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: Error?) { handlers.complete(error) }
    }
    #endif
}

final class AppUpdatesTests: XCTestCase {
    private let manager = FileManager.default
    private let key = Ed25519.SigningKey()
    private var scratch = URL(fileURLWithPath: "/")
    #if os(Windows)
    private let program = "AppUpdatesProbe.exe"
    #else
    private let program = "AppUpdatesProbe"
    #endif

    override func setUpWithError() throws {
        scratch = manager.temporaryDirectory.appendingPathComponent("App Updates é \(UUID().uuidString)")
        try manager.createDirectory(at: scratch, withIntermediateDirectories: true)
        (UpdateServer.files, UpdateServer.requested, UpdateServer.ranges, UpdateServer.end, UpdateServer.ignoresRanges, ServerNetwork.redirect) = ([:], [], [], nil, false, nil)
    }

    override func tearDown() { try? manager.removeItem(at: scratch) }

    private var app: URL { scratch.appendingPathComponent("Telegram") }
    private var installation: UpdateInstallation { UpdateInstallation(folder: app, program: program) }

    private func write(_ files: [String: String], to folder: URL) throws {
        for (name, text) in files {
            let file = folder.appendingPathComponent(name)
            try manager.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
            try Data(text.utf8).write(to: file)
        }
    }

    private func read(_ name: String) -> String? { try? String(contentsOf: app.appendingPathComponent(name), encoding: .utf8) }

    private func pack(_ files: [String: String], program source: URL? = nil) throws -> Data {
        let folder = scratch.appendingPathComponent("package-\(UUID().uuidString)"), root = folder.appendingPathComponent("Telegram-test")
        try write(files, to: root)
        if let source { try manager.copyItem(at: source, to: root.appendingPathComponent(program)) }
        #if os(Windows)
        let name = "\(UUID().uuidString).zip", flag = "-a"
        #else
        let name = "\(UUID().uuidString).tar.gz", flag = "-z"
        #endif
        try tar([flag, "-c", "-f", "../" + name, "Telegram-test"], in: folder)
        return try Data(contentsOf: scratch.appendingPathComponent(name))
    }

    private func tar(_ arguments: [String], in folder: URL) throws {
        let process = Process()
        #if os(Windows)
        process.executableURL = URL(fileURLWithPath: (ProcessInfo.processInfo.environment["SystemRoot"] ?? "C:\\Windows") + "\\System32\\tar.exe")
        #else
        process.executableURL = URL(fileURLWithPath: manager.isExecutableFile(atPath: "/usr/bin/tar") ? "/usr/bin/tar" : "/bin/tar")
        #endif
        process.arguments = arguments
        process.currentDirectoryURL = folder
        try process.run()
        process.waitUntilExit()
        XCTAssertEqual(process.terminationStatus, 0)
    }

    private func enclosure(_ build: String, _ archive: Data, system: String = UpdateItem.currentSystem, extra: String = "") -> String {
        "<enclosure sparkle:version=\"\(build)\" sparkle:shortVersionString=\"13.6\" sparkle:os=\"\(system)\" url=\"https://example.org/\(build)\" length=\"\(archive.count)\" "
            + "sparkle:edSignature=\"\(key.signature(for: archive).base64EncodedString())\" \(extra)/>"
    }

    private func item(_ enclosure: String, _ elements: String = "") -> String { "<item><title>Telegram</title>\(elements)\(enclosure)</item>" }

    private func feed(_ items: String..., signedBy signer: Ed25519.SigningKey? = nil) -> Data {
        let content = Data(("<?xml version=\"1.0\" encoding=\"utf-8\"?>\n<rss version=\"2.0\" xmlns:sparkle=\"http://www.andymatuschak.org/xml-namespaces/sparkle\"><channel>"
            + items.joined() + "</channel></rss>\n").utf8)
        let signature = (signer ?? key).signature(for: content).base64EncodedString()
        return content + Data("<!-- sparkle-signatures:\nedSignature: \(signature)\nlength: \(content.count)\n-->\n".utf8)
    }

    private func checker(_ installation: UpdateInstallation, build: String = "100") -> (updater: AppUpdater, run: () -> [AppUpdater.State]) {
        var states: [AppUpdater.State] = [], done: XCTestExpectation?
        let updater = AppUpdater(.init(feed: URL(string: "https://example.org/feed")!, publicKey: key.publicKey, build: build), installation: installation, network: ServerNetwork()) { state in
            states.append(state)
            switch state {
            case .ready, .upToDate, .failed: done?.fulfill()
            default: break
            }
        }
        return (updater, {
            let finished = self.expectation(description: "checked")
            (states, done) = ([], finished)
            updater.check()
            self.wait(for: [finished], timeout: 30)
            updater.queue.sync {}
            return states
        })
    }

    private func check(_ installation: UpdateInstallation, build: String = "100") -> [AppUpdater.State] { checker(installation, build: build).run() }

    func testVersions() throws {
        let sorted = ["9", "10", "10.0.1", "10.1", "283714"].map { UpdateVersion($0)! }
        XCTAssertEqual(sorted.shuffled().sorted(), sorted)
        XCTAssertEqual(UpdateVersion("10.0"), UpdateVersion("10"))
        for text in ["", ".", "1.", "1a", "-1", "1..2", "٣", "99999999999999999999"] { XCTAssertNil(UpdateVersion(text), text) }
    }

    func testFeedSignatureCoversTheWholeContent() throws {
        let signed = feed(item(enclosure("101", Data([1]))))
        let split = try XCTUnwrap(UpdateFeed.signedContent(signed))
        XCTAssertTrue(Ed25519.isValidSignature(try XCTUnwrap(Data(base64Encoded: split.signature)), for: split.content, publicKey: key.publicKey))
        XCTAssertEqual(UpdateFeed.signedContent((Data([0, 0]) + signed).dropFirst(2))?.content, split.content)
        XCTAssertNil(UpdateFeed.signedContent(split.content))
        XCTAssertNil(UpdateFeed.signedContent(signed + Data("\n".utf8)))
        XCTAssertNil(UpdateFeed.signedContent(Data(" ".utf8) + signed))
        XCTAssertNil(UpdateFeed.signedContent(Data(count: UpdateFeed.maximumSize) + signed))
    }

    func testTheNewestItemForThisSystem() throws {
        let archive = Data([1, 2, 3])
        let items = [
            item(enclosure("300", archive).replacingOccurrences(of: " sparkle:os=\"\(UpdateItem.currentSystem)\"", with: "")),
            item(enclosure("290", archive, system: "windows-x86")),
            item(enclosure("280", archive, extra: "forbidden=\"true\"")),
            item(enclosure("270", archive), "<sparkle:minimumSystemVersion>999.0</sparkle:minimumSystemVersion>"),
            item(enclosure("260", archive), "<sparkle:minimumSystemVersion>newer</sparkle:minimumSystemVersion>"),
            item(enclosure("250", archive)),
            item("<sparkle:deltas>\(enclosure("245", archive))</sparkle:deltas>"),
            item(enclosure("240", archive, extra: "critical=\"true\""), "<sparkle:minimumSystemVersion>1.0</sparkle:minimumSystemVersion><description><![CDATA[• First<br>&amp; second]]></description>"),
            item(enclosure("99", archive)),
        ]
        let read = try XCTUnwrap(UpdateItem.feed(try XCTUnwrap(UpdateFeed.signedContent(feed(items.joined()))).content))
        XCTAssertEqual(read.map(\.build), ["290", "270", "260", "250", "240", "99"])
        func newest(_ installed: String, _ refused: Set<String> = []) -> UpdateItem? { UpdateItem.newest(in: read, system: UpdateItem.currentSystem, installed: installed, refused: refused) }
        XCTAssertEqual(newest("100")?.build, "250")
        XCTAssertNil(newest("250"))
        XCTAssertNil(newest("1000"))
        XCTAssertNil(newest("unknown"))
        let second = try XCTUnwrap(newest("100", ["250"]))
        XCTAssertEqual(second.build, "240")
        XCTAssertTrue(second.isCritical)
        XCTAssertEqual(second.notes, "• First\n& second")
        XCTAssertEqual(second.length, 3)
    }

    func testWithoutANetworkTheCheckFails() {
        let done = expectation(description: "failed")
        _ = UpdateDownload.feed(URLRequest(url: URL(string: "https://example.org/feed")!), network: Platform.headless().network) { result in
            if case let .failure(error) = result { XCTAssertEqual(error as? UpdateDownload.Failure, .unavailable) } else { XCTFail("downloaded") }
            done.fulfill()
        }
        wait(for: [done], timeout: 5)
    }

    func testDownloadsChecksAndUnpacks() throws {
        try write(["build": "100"], to: app)
        let archive = try pack([program: "new", "build": "101", "lib/a": "a"])
        UpdateServer.files = ["feed": feed(item(enclosure("101", archive))), "101": archive]
        let states = check(self.installation)
        guard case let .ready(item)? = states.last else { return XCTFail("\(states)") }
        XCTAssertEqual(item.build, "101")
        XCTAssertEqual(states.first, .checking)
        XCTAssertTrue(states.contains(.preparing(item)))
        XCTAssertEqual(read("build"), "100")
        UpdateServer.requested = []
        guard case .ready? = check(self.installation).last else { return XCTFail("the kept archive isn't used") }
        XCTAssertEqual(UpdateServer.requested, ["feed"])
        XCTAssertEqual(check(self.installation, build: "101").last, .upToDate)
        let redirect = try XCTUnwrap(ServerNetwork.redirect)
        let target = URLRequest(url: try XCTUnwrap(URL(string: "HTTPS://example.org/next")))
        XCTAssertEqual(redirect(target), target)
        XCTAssertNil(redirect(URLRequest(url: try XCTUnwrap(URL(string: "http://example.org/next")))))
    }

    func testADownloadThatIsCutOffContinues() throws {
        try write(["build": "100"], to: app)
        let archive = try pack([program: "new"]), good = feed(item(enclosure("101", archive))), half = archive.count / 2, archiveFile = installation.archive
        func cutOff() {
            (UpdateServer.files, UpdateServer.end) = (["feed": good, "101": archive], half)
            guard case .failed? = check(installation).last else { return XCTFail("not cut off") }
            (UpdateServer.end, UpdateServer.ranges) = (nil, [])
            XCTAssertEqual(try? Data(contentsOf: archiveFile), archive.prefix(half))
        }
        func finish(_ ranges: [String?], line: UInt = #line) {
            let states = check(installation)
            guard case let .ready(item)? = states.last else { return XCTFail("\(states)", line: line) }
            XCTAssertEqual(UpdateServer.ranges, ranges, line: line)
            XCTAssertTrue(states.contains(.downloading(item, received: Int64(half))), line: line)
            XCTAssertEqual(try? Data(contentsOf: archiveFile), archive, line: line)
            try? manager.removeItem(at: archiveFile)
        }
        cutOff()
        finish(["bytes=\(half)-"])
        cutOff()
        UpdateServer.ignoresRanges = true
        finish(["bytes=\(half)-"])
        UpdateServer.ignoresRanges = false
        cutOff()
        try Data(count: half).write(to: archiveFile)
        finish(["bytes=\(half)-", nil])
        for files in [["feed": good], ["feed": feed()], ["feed": feed(item(enclosure("102", archive + [0])))]] {
            cutOff()
            UpdateServer.files = files
            _ = check(installation)
            XCTAssertFalse(manager.fileExists(atPath: archiveFile.path))
        }
        XCTAssertEqual(UpdateServer.ranges, [nil])
    }

    func testAFailedNewerUpdateKeepsTheReadyOne() throws {
        try write(["build": "100", program: "100"], to: app)
        let installation = installation, (updater, run) = checker(installation)
        var contents: [String: String]?, extra: [String] = [], pause: (entered: XCTestExpectation, release: DispatchSemaphore)?
        updater.extract = { _, _, folder, _ in
            if let pause {
                pause.entered.fulfill()
                XCTAssertEqual(pause.release.wait(timeout: .now() + 10), .success)
            }
            guard let files = contents else { throw UpdateFailure.unexpectedContents }
            let root = folder.appendingPathComponent("Telegram-test")
            try self.write(files, to: root)
            return (root, Array(files.keys).sorted() + extra)
        }
        func serve(_ build: String, _ files: [String: String]?, missing: [String] = []) {
            let archive = Data((build + (files == nil ? "-bad" : missing.isEmpty ? "-ok" : "-stage")).utf8)
            (contents, extra, UpdateServer.files) = (files, missing, ["feed": feed(item(enclosure(build, archive))), build: archive])
        }
        serve("101", [program: "101", "a": "1"])
        guard case let .ready(first)? = run().last else { return XCTFail() }
        let kept = try manager.contentsOfDirectory(atPath: installation.unpacked.path)
        for (files, missing) in [(nil, []), ([program: "102"], ["missing"])] as [([String: String]?, [String])] {
            serve("102", files, missing: missing)
            XCTAssertEqual(run(), [.ready(first)])
            XCTAssertEqual(try manager.contentsOfDirectory(atPath: installation.unpacked.path), kept)
            let root101 = installation.unpacked.appendingPathComponent(try XCTUnwrap(installation.prepared?.root))
            XCTAssertEqual(installation.prepared?.build, "101")
            XCTAssertEqual([program, "a"].map { try? String(contentsOf: root101.appendingPathComponent($0), encoding: .utf8) }, ["101", "1"])
        }
        serve("102", [program: "102", "b": "2"])
        guard case let .ready(second)? = run().last else { return XCTFail() }
        let remaining = try manager.contentsOfDirectory(atPath: installation.unpacked.path)
        XCTAssertEqual(second.build, "102")
        XCTAssertEqual(remaining.count, 1)
        XCTAssertNotEqual(remaining, kept)
        XCTAssertFalse(updater.beginInstall("101"))
        let entered = expectation(description: "extracting"), release = DispatchSemaphore(value: 0)
        defer { release.signal() }
        pause = (entered, release)
        serve("103", [program: "103"])
        updater.check()
        wait(for: [entered], timeout: 10)
        XCTAssertTrue(updater.beginInstall("102"))
        XCTAssertEqual(installation.prepared?.build, "102")
        try UpdateInstallation(folder: app, program: program).replace()
        XCTAssertEqual([program, "b"].map(read), ["102", "2"])
        release.signal()
        updater.queue.sync {}
        XCTAssertEqual(try manager.contentsOfDirectory(atPath: installation.unpacked.path), remaining)
        installation.confirmStart(build: "102")
        XCTAssertFalse(manager.fileExists(atPath: installation.unpacked.path))
    }

    func testRefusesWhatIsNotSigned() throws {
        try write(["build": "100"], to: app)
        let archive = try pack([program: "new"]), stranger = Ed25519.SigningKey()
        func failure(_ feed: Data?, _ served: Data?) -> AppUpdater.State? {
            UpdateServer.files = ["feed": feed, "101": served].compactMapValues { $0 }
            return check(installation).last
        }
        let good = feed(item(enclosure("101", archive)))
        var changed = archive
        changed[changed.count / 2] ^= 1
        XCTAssertEqual(failure(feed(item(enclosure("101", archive)), signedBy: stranger), archive), .failed(UpdateFailure.unsigned.localizedDescription))
        XCTAssertEqual(failure(nil, archive), .failed(UpdateDownload.Failure.refused.localizedDescription))
        XCTAssertEqual(failure(good, nil), .failed(UpdateDownload.Failure.refused.localizedDescription))
        XCTAssertEqual(failure(good, changed), .failed(UpdateFailure.damagedArchive.localizedDescription))
        XCTAssertEqual(failure(good, archive.dropLast()), .failed(UpdateFailure.damagedArchive.localizedDescription))
        XCTAssertEqual(failure(good, archive + [0]), .failed(UpdateDownload.Failure.tooLarge(Int64(archive.count)).localizedDescription))
        let other = try pack(["readme": "no program"])
        XCTAssertEqual(failure(feed(item(enclosure("101", other))), other), .failed(UpdateFailure.unexpectedContents.localizedDescription))
        XCTAssertEqual(read("build"), "100")
    }

    #if !os(Windows)
    func testRefusesLinks() throws {
        let folder = scratch.appendingPathComponent("links/Telegram-test")
        try write([program: "new"], to: folder)
        try manager.createSymbolicLink(atPath: folder.appendingPathComponent("lib").path, withDestinationPath: "/etc")
        XCTAssertNil(UpdateArchive.regularFiles(in: folder))
    }

    func testAPathThatLeavesTheFolderIsRefused() throws {
        for path in ["../escaped", "Telegram-test/../../escaped", scratch.appendingPathComponent("escaped").path] {
            try write(["build": "100"], to: app)
            let folder = scratch.appendingPathComponent("packed"), root = folder.appendingPathComponent("Telegram-test"), archive = scratch.appendingPathComponent("outside.tar")
            try write([program: "new"], to: root)
            try write(["escaped": "outside"], to: scratch)
            try tar(["-c", "-P", "-f", "../outside.tar", "Telegram-test", path], in: folder)
            try manager.removeItem(at: scratch.appendingPathComponent("escaped"))
            let packed = try Data(contentsOf: archive)
            UpdateServer.files = ["feed": feed(item(enclosure("101", packed))), "101": packed]
            XCTAssertEqual(check(installation).last, .failed(UpdateFailure.unexpectedContents.localizedDescription), path)
            for place in [scratch, app, installation.work, installation.unpacked] {
                XCTAssertFalse(manager.fileExists(atPath: place.appendingPathComponent("escaped").path), path)
            }
            XCTAssertEqual(read("build"), "100")
        }
    }
    #endif

    private func prepared(_ files: [String: String], build: String = "2", over current: [String: String]? = nil) throws -> UpdateInstallation {
        if let current { try write(current, to: app) }
        let installation = installation, root = installation.unpacked.appendingPathComponent("one/Telegram-test")
        try write(files, to: root)
        let staged = try installation.stage(build: build, root: root, files: try XCTUnwrap(UpdateArchive.regularFiles(in: root)))
        try installation.commit(staged.temporary)
        installation.cleanUnpacked(keeping: staged.stage)
        return installation
    }

    private func replacing(_ current: [String: String], with files: [String: String]) throws -> (installation: UpdateInstallation, journal: UpdateInstallation.Journal, file: URL) {
        let installation = try prepared(files, over: current)
        try installation.replace()
        var journal = try XCTUnwrap(installation.journal)
        journal.phase = .replacing
        let file = installation.work.appendingPathComponent("journal.json")
        try JSONEncoder().encode(journal).write(to: file)
        return (installation, journal, file)
    }

    func testReplacesOnlyTheFilesOfTheApp() throws {
        try prepared([program: "2", "lib/a": "2", "lib/b": "2", "lib/c/d": "2"], over: [program: "1", "lib/a": "1", "lib/b": "1", "notes.txt": "mine", "data/chats": "mine"]).replace()
        installation.confirmStart(build: "2")
        XCTAssertFalse(installation.recover())
        XCTAssertEqual([program, "lib/a", "lib/b", "lib/c/d", "notes.txt", "data/chats"].map(read), ["2", "2", "2", "2", "mine", "mine"])
        try prepared([program: "3", "lib/a": "3"], build: "3").replace()
        XCTAssertEqual([program, "lib/a", "lib/b", "lib/c/d", "notes.txt", "data/chats"].map(read), ["3", "3", nil, nil, "mine", "mine"])
    }

    func testAnInterruptedReplacementIsTakenBack() throws {
        let old = [program: "1", "lib/a": "1", "z": "1"]
        for moved in 0 ... 3 {
            try? manager.removeItem(at: app)
            let (installation, journal, _) = try replacing(old, with: [program: "2", "lib/a": "2", "new": "2"])
            for file in journal.files.dropFirst(moved) {
                try manager.moveItem(at: app.appendingPathComponent(file), to: installation.unpacked.appendingPathComponent("one/Telegram-test/" + file))
                let kept = installation.work.appendingPathComponent("old/" + file)
                if manager.fileExists(atPath: kept.path) { try manager.moveItem(at: kept, to: app.appendingPathComponent(file)) }
            }
            XCTAssertTrue(self.installation.recover())
            XCTAssertEqual([program, "lib/a", "z", "new"].map(read), ["1", "1", "1", nil], "\(moved)")
            XCTAssertNil(self.installation.journal)
        }
    }

    func testTheOldVersionStaysUntilTheNewOneHasStarted() throws {
        let new = try prepared([program: "2"], over: [program: "1"])
        try Data([0]).write(to: new.archive)
        try new.replace()
        XCTAssertFalse(manager.fileExists(atPath: new.archive.path))
        XCTAssertFalse(installation.recover())
        XCTAssertEqual(read(".telegram-update/old/" + program), "1")
        installation.confirmStart(build: "1")
        XCTAssertNotNil(installation.journal)
        installation.confirmStart(build: "2")
        XCTAssertNil(installation.journal)
        XCTAssertFalse(installation.recover())
        XCTAssertNil(read(".telegram-update/old/" + program))
    }

    func testAStartedUpdateSurvivesABlockedMarker() throws {
        try prepared([program: "2"], over: [program: "1"]).replace()
        XCTAssertFalse(installation.hasStarted("2"))
        let started = installation.work.appendingPathComponent("started")
        try manager.createDirectory(at: started, withIntermediateDirectories: true)
        installation.confirmStart(build: "2")
        XCTAssertNil(installation.journal)
        XCTAssertEqual(PlatformFiles.kind(started), .directory)
        XCTAssertTrue(installation.hasStarted("2"))
    }

    func testOneCopyUpdatesAtATime() throws {
        try write([program: "1"], to: app)
        let first = installation, second = installation
        XCTAssertTrue(first.claim())
        XCTAssertFalse(second.claim())
        XCTAssertThrowsError(try second.replaceAndRestart([], timeout: 0.1)) { XCTAssertEqual($0 as? UpdateFailure, .stillRunning) }
        XCTAssertThrowsError(try first.installAfterExit([])) { XCTAssertEqual($0 as? UpdateFailure, .unexpectedContents) }
    }

    func testANewerUpdateThatFailsLeavesNothingPrepared() throws {
        let installation = try prepared([program: "2", "lib": "2"], over: [program: "1"]), broken = try pack(["lib": "3"])
        UpdateServer.files = ["feed": feed(item(enclosure("3", broken))), "3": broken]
        guard case .failed? = check(installation, build: "1").last else { return XCTFail("unpacked") }
        XCTAssertThrowsError(try installation.replace())
        XCTAssertEqual([program, "lib"].map(read), ["1", nil])
        XCTAssertFalse(manager.fileExists(atPath: installation.unpacked.path))
    }

    func testASecondCopyLeavesTheUpdateAlone() throws {
        let first = try prepared([program: "2", "lib": "2"], over: [program: "1", "lib": "1"])
        XCTAssertTrue(first.claim() && first.claim())
        XCTAssertFalse(installation.recover())
        XCTAssertEqual(check(installation), [.failed(UpdateFailure.stillRunning.localizedDescription)])
        try first.replace()
        XCTAssertEqual([program, "lib"].map(read), ["2", "2"])
    }

    func testOldFilesStayUntilTheyAreBack() throws {
        let (installation, _, file) = try replacing([program: "1", "lib/a": "1"], with: [program: "2", "lib/a": "2"])
        let whole = try Data(contentsOf: file)
        try whole.prefix(whole.count / 2).write(to: file)
        XCTAssertFalse(installation.recover())
        XCTAssertEqual(read(".telegram-update/old/lib/a"), "1")
        try whole.write(to: file)
        try manager.moveItem(at: app.appendingPathComponent("lib"), to: app.appendingPathComponent("other"))
        try write(["lib": "in the way"], to: app)
        XCTAssertTrue(installation.recover())
        XCTAssertEqual(read(".telegram-update/old/lib/a"), "1")
        try manager.removeItem(at: app.appendingPathComponent("lib"))
        XCTAssertTrue(installation.recover())
        XCTAssertEqual([program, "lib/a"].map(read), ["1", "1"])
        XCTAssertFalse(installation.recover())
    }

    func testTheCheckedArchiveIsTheOneThatIsUnpacked() throws {
        let good = try pack([program: "good"]), other = try pack([program: "other"]), archive = scratch.appendingPathComponent("archive"), folder = scratch.appendingPathComponent("new/one")
        try good.write(to: archive)
        let item = try XCTUnwrap(UpdateItem.feed(Data("<rss><channel>\(self.item(enclosure("1", good)))</channel></rss>".utf8))?.first)
        let file = try XCTUnwrap(UpdateArchive.openIntact(archive, item: item, publicKey: key.publicKey))
        let moved = scratch.appendingPathComponent("moved")
        #if os(Windows)
        XCTAssertThrowsError(try manager.moveItem(at: archive, to: moved))
        #else
        try manager.moveItem(at: archive, to: moved)
        try other.write(to: archive)
        #endif
        try manager.createDirectory(at: folder, withIntermediateDirectories: true)
        let contents = try UpdateArchive.unpack(file, named: archive.lastPathComponent, into: folder, program: program)
        XCTAssertEqual(try String(contentsOf: contents.root.appendingPathComponent(program), encoding: .utf8), "good")
        try file.close()
        try other.write(to: archive)
        XCTAssertNil(UpdateArchive.openIntact(archive, item: item, publicKey: key.publicKey))
    }

    private func update(to behaviour: String) throws -> [String] {
        let bundle = Bundle(for: AppUpdatesTests.self).bundleURL, places = [bundle, bundle.deletingLastPathComponent()].map { $0.appendingPathComponent(program) }
        let probe = try XCTUnwrap(places.first { manager.fileExists(atPath: $0.path) })
        try write(["build": "100", "behaviour": "starts", "stays": "mine"], to: app)
        try manager.copyItem(at: probe, to: app.appendingPathComponent(program))
        let archive = try pack(["build": "101", "behaviour": behaviour], program: probe), feedFile = scratch.appendingPathComponent("feed")
        try feed(item(enclosure("101", archive))).write(to: feedFile)
        try manager.createDirectory(at: installation.work, withIntermediateDirectories: true)
        try archive.write(to: installation.archive)
        let process = Process()
        process.executableURL = app.appendingPathComponent(program)
        process.arguments = ["--update", feedFile.path, key.publicKey.base64EncodedString(), "a link"]
        try process.run()
        process.waitUntilExit()
        let log = scratch.appendingPathComponent("log"), limit = Date(timeIntervalSinceNow: 30), expected = behaviour == "starts" ? 3 : 4
        var lines: [String] = []
        while lines.count < expected, Date() < limit {
            lines = ((try? String(contentsOf: log, encoding: .utf8)) ?? "").split(separator: "\n").map(String.init)
            Thread.sleep(forTimeInterval: 0.05)
        }
        return lines
    }

    func testARunningProgramReplacesItself() throws {
        let lines = try update(to: "starts")
        XCTAssertEqual(lines, ["100 starts a link", "101 starts a link", "100 leaves"])
        XCTAssertEqual(["build", "stays"].map(read), ["101", "mine"])
        XCTAssertFalse(installation.recover())
        XCTAssertNil(read(".telegram-update/old/build"))
    }

    func testAProgramThatDoesNotStartIsTakenBack() throws {
        for behaviour in ["fails", "hangs"] {
            let lines = try update(to: behaviour)
            XCTAssertEqual(lines.prefix(2), ["100 starts a link", "101 starts a link"], behaviour)
            XCTAssertEqual(Set(lines.dropFirst(2)), ["100 starts a link", "100 stays: notReplaced"], behaviour)
            XCTAssertEqual(["build", "stays"].map(read), ["100", "mine"], behaviour)
            XCTAssertEqual(installation.refused, ["101"], behaviour)
            XCTAssertEqual(installation.refused(at: Date(timeIntervalSinceNow: UpdateInstallation.refusalPeriod + 1)), [], behaviour)
            Thread.sleep(forTimeInterval: 0.5)
            try manager.removeItem(at: scratch)
            try manager.createDirectory(at: scratch, withIntermediateDirectories: true)
        }
    }
}
