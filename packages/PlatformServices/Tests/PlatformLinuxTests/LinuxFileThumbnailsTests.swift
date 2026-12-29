import Foundation
import PlatformServices
@testable import PlatformLinux
import XCTest

final class LinuxFileThumbnailsTests: XCTestCase {
    private let bus = ThumbnailBus()
    private var root = URL(fileURLWithPath: "/")
    private var file = URL(fileURLWithPath: "/")
    private var timers: [() -> Void] = []
    private var cache: String { root.path + "/cache" }

    override func setUpWithError() throws {
        root = FileManager.default.temporaryDirectory.resolvingSymlinksInPath().appendingPathComponent("thumbnails-" + UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        file = root.appendingPathComponent("Отчёт #1; 50%.pdf")
        try Data("report".utf8).write(to: file)
        try setModified(1_700_000_000.75)
    }

    override func tearDownWithError() throws {
        try FileManager.default.removeItem(at: root)
    }

    func testNamesFollowTheThumbnailSpecification() {
        XCTAssertEqual(LinuxThumbnailName.md5("file:///home/jens/photos/me.png"), "c6ee772d9e49320e97ec29a7eb5b1697")
        XCTAssertEqual(LinuxFileThumbnails.uri(forPath: "/tmp/Отчёт #1; 50%.pdf"),
                       "file:///tmp/%D0%9E%D1%82%D1%87%D1%91%D1%82%20%231%3B%2050%25.pdf")
        XCTAssertEqual(LinuxFileThumbnails.uri(forPath: "/a!$&'()*+,-./:=@_~[]?"), "file:///a!$&'()*+,-./:=@_~%5B%5D%3F")
    }

    func testDigestAcrossPaddingBoundaries() {
        XCTAssertEqual(LinuxThumbnailName.md5(""), "d41d8cd98f00b204e9800998ecf8427e")
        XCTAssertEqual([55, 56, 63, 64, 119, 120].map { LinuxThumbnailName.md5(String(repeating: "a", count: $0)) }, [
            "ef1772b6dff9a122358552954ad0df65", "3b0c8ac703f828b04c6c197006d17218", "b06521f39153d618550606be297466d5",
            "014842d480b571495a4a0363793f7367", "8a7bd0732ed6a28ce75f6dabc90e1613", "5f61c0ccad4cac44c75ff505e1f1e537"
        ])
    }

    func testCacheDirectoryIgnoresRelativeConfiguration() {
        XCTAssertEqual(LinuxFileThumbnails.cacheDirectory(["XDG_CACHE_HOME": "/var/cache/me"], home: "/home/me"), "/var/cache/me/thumbnails")
        for environment in [[:], ["XDG_CACHE_HOME": ""], ["XDG_CACHE_HOME": "cache"]] {
            XCTAssertEqual(LinuxFileThumbnails.cacheDirectory(environment, home: "/home/me"), "/home/me/.cache/thumbnails")
        }
    }

    #if !os(Windows)
    func testFreshCachedThumbnailIsShownWithoutTheService() throws {
        try store(.large, width: 256, height: 128)
        let image = try XCTUnwrap(request(side: 80, scale: 2))
        XCTAssertEqual([image.width, image.height], [256, 128])
        XCTAssertEqual(image.size, CGSize(width: 80, height: 40))
        XCTAssertEqual(bus.decoded, ["large:256"])
        XCTAssertTrue(bus.requests.isEmpty)
    }

    func testOverlappingLookupsShareOnlyTheCurrentDecode() throws {
        try store(.large, width: 256, height: 128)
        var sizes: [CGSize?] = []
        bus.onDecode = { [unowned self] in
            self.bus.onDecode = nil
            self.load(side: 96, scale: 2) { sizes.append($0?.size) }
        }
        load(side: 64, scale: 1) { sizes.append($0?.size) }
        XCTAssertEqual(sizes, [CGSize(width: 64, height: 32), CGSize(width: 96, height: 48)])
        XCTAssertEqual(bus.decoded, ["large:256"])
        try store(.large, width: 256, height: 64)
        XCTAssertEqual(request(side: 80, scale: 2)?.height, 64)
        XCTAssertEqual(bus.decoded.count, 2)
        XCTAssertTrue(bus.requests.isEmpty)
    }

    func testReplacedCacheEntryWithSameDateDoesNotJoinOldDecode() throws {
        try store(.normal, width: 128, height: 64)
        let path = try XCTUnwrap(bus.pictures.keys.first)
        let date = [FileAttributeKey.modificationDate: Date(timeIntervalSince1970: 1_700_000_001)]
        try FileManager.default.setAttributes(date, ofItemAtPath: path)
        var heights: [Int?] = []
        bus.onDecode = { [unowned self] in
            self.bus.onDecode = nil
            do {
                try self.store(.normal, width: 128, height: 96)
                try FileManager.default.setAttributes(date, ofItemAtPath: path)
            } catch { return XCTFail(String(describing: error)) }
            self.load(side: 64, scale: 2) { heights.append($0?.height) }
        }
        XCTAssertEqual(request(side: 64, scale: 2)?.height, 64)
        XCTAssertEqual(heights, [96])
        XCTAssertEqual(bus.decoded, ["normal:128", "normal:128"])
        XCTAssertTrue(bus.requests.isEmpty)
    }

    private func subsecondEdit() throws -> () throws -> Void {
        let edit = { try self.setModified(1_700_000_000.875) }
        let original = try XCTUnwrap(FileManager.default.attributesOfItem(atPath: file.path)[.modificationDate] as? Date)
        try edit()
        let updated = try XCTUnwrap(FileManager.default.attributesOfItem(atPath: file.path)[.modificationDate] as? Date)
        try setModified(1_700_000_000.75)
        try XCTSkipIf(original == updated, "The fixture needs subsecond file times")
        return edit
    }

    private func replaceSource() throws {
        let before = try FileManager.default.attributesOfItem(atPath: file.path)
        try Data("newPDF".utf8).write(to: file, options: .atomic)
        try setModified(1_700_000_000.75)
        let after = try FileManager.default.attributesOfItem(atPath: file.path)
        XCTAssertEqual(try XCTUnwrap(before[.size] as? NSNumber), after[.size] as? NSNumber)
        XCTAssertEqual(try XCTUnwrap(before[.modificationDate] as? Date), after[.modificationDate] as? Date)
        XCTAssertNotEqual(try XCTUnwrap(before[.systemFileNumber] as? NSNumber), try XCTUnwrap(after[.systemFileNumber] as? NSNumber))
    }

    func testRemovingTheSourceDuringASharedDecodeDropsBothPreviews() throws {
        try checkDecodeAfterChange(removed: true) { try FileManager.default.removeItem(at: self.file) }
    }

    func testSameSecondEditStartsANewDecode() throws { try checkDecodeAfterChange(subsecondEdit()) }
    func testReplacementDuringSharedDecodeStartsANewDecode() throws { try checkDecodeAfterChange(replaceSource) }

    private func checkDecodeAfterChange(removed: Bool = false, _ change: @escaping () throws -> Void) throws {
        try store(.normal, width: 128, height: 64)
        var first: [Int?] = [], joined: [Int?] = [], second: [Int?] = []
        bus.onDecode = { [unowned self] in
            self.bus.onDecode = nil
            self.load(side: 64, scale: 1) { joined.append($0?.width) }
            do { try change() } catch { XCTFail(String(describing: error)) }
            self.load(side: 64, scale: 2) { second.append($0?.width) }
        }
        load(side: 64, scale: 2) { first.append($0?.width) }
        XCTAssertEqual(first, [nil])
        XCTAssertEqual(joined, [nil])
        XCTAssertEqual(second, [removed ? nil : 128])
        XCTAssertEqual(bus.decoded, removed ? ["normal:128"] : ["normal:128", "normal:128"])
        XCTAssertTrue(bus.requests.isEmpty)
    }

    func testNewVersionDoesNotJoinOlderRequest() throws {
        try checkServiceAfterChange(modified: "1700000100") { try setModified(1_700_000_100) }
    }

    func testSameSecondEditDoesNotJoinAnOlderServiceRequest() throws { try checkServiceAfterChange(subsecondEdit()) }
    func testReplacementDoesNotJoinAnOlderServiceRequest() throws { try checkServiceAfterChange(replaceSource) }

    private func checkServiceAfterChange(modified: String = "1700000000", _ change: () throws -> Void) throws {
        bus.answers = false
        var first: [Int?] = [], second: [Int?] = []
        load(side: 64, scale: 2) { first.append($0?.width) }
        try change()
        load(side: 64, scale: 2) { second.append($0?.width) }
        XCTAssertEqual(bus.requests.map(\.flavor), [.normal, .normal])
        try store(.normal, width: 128, height: 64, modified: modified)
        bus.finish.first?()
        timers.first?()
        XCTAssertEqual(first, [nil])
        XCTAssertTrue(second.isEmpty && bus.decoded.isEmpty)
        timers.last?()
        bus.finish.last?()
        XCTAssertEqual(first, [nil])
        XCTAssertEqual(second, [128])
        XCTAssertEqual(bus.decoded, ["normal:128"])
        XCTAssertEqual(bus.cancellations, 2)
    }

    func testEditDuringSmallerFallbackDecodeAfterTimeout() throws {
        try store(.normal, width: 128, height: 64)
        bus.answers = false
        bus.onDecode = { [unowned self] in
            do { try self.setModified(1_700_000_100) } catch { XCTFail(String(describing: error)) }
        }
        var widths: [Int?] = []
        load(side: 100, scale: 2) { widths.append($0?.width) }
        timers.forEach { $0() }
        bus.finish.forEach { $0() }
        XCTAssertEqual(widths, [nil])
        XCTAssertEqual(bus.requests.map(\.flavor), [.large])
        XCTAssertEqual(bus.decoded, ["normal:128"])
        XCTAssertEqual(bus.cancellations, 1)
    }

    func testSharedInvalidDecodeResumesEachLookup() throws {
        try store(.large, width: 257, height: 64)
        bus.answers = false
        var widths: [Int?] = []
        bus.onDecode = { [unowned self] in
            self.bus.onDecode = nil
            self.load(side: 96, scale: 2) { widths.append($0?.width) }
        }
        load(side: 64, scale: 1) { widths.append($0?.width) }
        XCTAssertEqual(bus.decoded, ["large:256"])
        XCTAssertEqual(bus.requests.map(\.flavor), [.normal, .large])
        try store(.normal, width: 128, height: 64)
        try store(.large, width: 256, height: 64)
        bus.finish.forEach { $0() }
        XCTAssertEqual(widths, [128, 256])
    }

    func testSmallPictureKeepsItsNaturalSize() throws {
        try store(.normal, width: 20, height: 10)
        XCTAssertEqual(try XCTUnwrap(request(side: 40, scale: 2)).size, CGSize(width: 10, height: 5))
    }

    func testStaleForeignAndOversizedThumbnailsAreMadeAgain() throws {
        let stored: [(LinuxThumbnailPicture) -> LinuxThumbnailPicture] = [
            { LinuxThumbnailPicture(image: $0.image, uri: $0.uri, modificationTime: "1699999999") },
            { LinuxThumbnailPicture(image: $0.image, uri: $0.uri, modificationTime: nil) },
            { LinuxThumbnailPicture(image: $0.image, uri: "file:///other.pdf", modificationTime: $0.modificationTime) },
            { LinuxThumbnailPicture(image: Self.image(129, 1), uri: $0.uri, modificationTime: $0.modificationTime) }
        ]
        for change in stored {
            bus.requests = []
            try store(.normal, width: 128, height: 128, change: change)
            bus.onRequest = { try? self.store(.normal, width: 128, height: 90) }
            XCTAssertEqual(request(side: 64, scale: 2)?.height, 90)
            XCTAssertEqual(bus.requests, [LinuxThumbnailRequest(uri: uri, mimeType: "application/pdf", flavor: .normal)])
        }
    }

    func testFractionalModificationTimeOfTheServiceMatches() throws {
        try store(.normal, width: 128, height: 128) { LinuxThumbnailPicture(image: $0.image, uri: $0.uri, modificationTime: "1700000000.750000") }
        XCTAssertNotNil(request(side: 64, scale: 2))
        XCTAssertTrue(bus.requests.isEmpty)
    }

    func testMissingServiceFallsBackToASmallerThumbnail() throws {
        try store(.normal, width: 128, height: 64)
        XCTAssertEqual(request(side: 100, scale: 2)?.size, CGSize(width: 100, height: 50))
        XCTAssertEqual(bus.requests.map(\.flavor), [.large])
        bus.mime = "application/octet-stream"
        XCTAssertEqual(request(side: 100, scale: 2)?.size, CGSize(width: 100, height: 50))
        XCTAssertEqual(bus.requests.count, 1)
    }

    func testRequestAboveTheLargestFlavorIsBounded() {
        XCTAssertNil(request(side: 4000, scale: 2))
        XCTAssertEqual(bus.requests.map(\.flavor), [.doubleExtraLarge])
    }

    func testSharedRequestFitsEachCallerAndDecodesOnce() throws {
        bus.answers = false
        var sizes: [CGSize?] = []
        load(side: 64, scale: 2) { sizes.append($0?.size) }
        load(side: 96, scale: 1) { sizes.append($0?.size) }
        load(side: 96, scale: 2) { sizes.append($0?.size) }
        XCTAssertEqual(bus.requests.map(\.flavor), [.normal, .large])
        try store(.normal, width: 128, height: 64)
        bus.finish[0]()
        XCTAssertEqual(sizes, [CGSize(width: 64, height: 32), CGSize(width: 96, height: 48)])
        XCTAssertEqual(bus.decoded, ["normal:128"])
        try store(.large, width: 256, height: 128)
        timers.forEach { $0() }
        bus.finish.forEach { $0() }
        XCTAssertEqual(sizes.count, 3)
        XCTAssertEqual(bus.cancellations, 2)
    }

    func testTimeoutWhileRegisteringSharedRequest() throws {
        try store(.normal, width: 128, height: 64)
        bus.answers = false
        var widths: [CGFloat?] = []
        bus.onRequest = { [unowned self] in
            self.load(side: 96, scale: 2) { widths.append($0?.size.width) }
            self.timers.forEach { $0() }
            XCTAssertEqual(widths, [100, 96])
        }
        load(side: 100, scale: 2) { widths.append($0?.size.width) }
        XCTAssertEqual(bus.cancellations, 1)
        bus.finish.forEach { $0() }
        timers.forEach { $0() }
        XCTAssertEqual(widths, [100, 96])
        XCTAssertEqual(bus.requests.count, 1)
        XCTAssertEqual(bus.decoded, ["normal:128"])
        XCTAssertEqual(bus.cancellations, 1)
    }

    func testSilentServiceTimesOutOnceAndIsCancelled() throws {
        bus.answers = false
        var results: [PlatformImage?] = []
        load(side: 64, scale: 2) { results.append($0) }
        XCTAssertTrue(results.isEmpty)
        try store(.normal, width: 128, height: 128)
        timers.forEach { $0() }
        bus.finish.forEach { $0() }
        XCTAssertEqual(results.map { $0?.width }, [128])
        XCTAssertEqual(bus.cancellations, 1)
    }

    func testRepeatedSlashesBeforeNonASCIINameDoNotCrash() throws {
        let nonASCII = root.appendingPathComponent("é")
        try Data("image".utf8).write(to: nonASCII)
        let thumbnails = LinuxFileThumbnails(bus: bus, directory: cache, work: { $0() }, deliver: { $0() }, schedule: { [unowned self] in self.timers.append($1) })
        var results: [PlatformImage?] = []
        thumbnails.thumbnail(forPath: root.path + "//é", size: CGSize(width: 64, height: 64), scale: 2) { results.append($0) }
        timers.forEach { $0() }
        XCTAssertEqual(results.count, 1)
        XCTAssertEqual(bus.mimeNames, ["é"])
    }
    #endif

    func testFileChangedWhileTheServiceWorksHasNoThumbnail() throws {
        bus.onRequest = {
            try? self.store(.normal, width: 128, height: 128)
            try? self.setModified(1_700_000_100)
        }
        XCTAssertNil(request(side: 64, scale: 2))
    }

    func testInvalidSizesAndFilesAnswerWithoutTheService() {
        for (side, scale) in [(CGFloat.nan, 1), (.infinity, 1), (0, 1), (-1, 1), (40, 0), (40, .nan)] as [(CGFloat, CGFloat)] {
            XCTAssertNil(request(side: side, scale: scale))
        }
        for url in [root, root.appendingPathComponent("missing.pdf"), URL(string: "https://telegram.org/a.pdf")!] {
            file = url
            XCTAssertNil(request(side: 40, scale: 1))
        }
        XCTAssertTrue(bus.requests.isEmpty && bus.decoded.isEmpty)
    }

    private var uri: String { LinuxFileThumbnails.uri(forPath: file.path)! }

    private func setModified(_ seconds: Double) throws {
        try FileManager.default.setAttributes([.modificationDate: Date(timeIntervalSince1970: seconds)], ofItemAtPath: file.path)
    }

    private static func image(_ width: Int, _ height: Int) -> PlatformImage {
        PlatformImage(width: width, height: height, pixels: PlatformPixels(premultipliedRGBA: Data(count: width * height * 4)))!
    }

    private func store(_ flavor: LinuxThumbnailFlavor, width: Int, height: Int, modified: String = "1700000000",
                       change: (LinuxThumbnailPicture) -> LinuxThumbnailPicture = { $0 }) throws {
        let directory = URL(fileURLWithPath: "\(cache)/\(flavor.rawValue)")
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let path = directory.appendingPathComponent(LinuxThumbnailName.md5(uri) + ".png")
        try Data().write(to: path, options: .atomic)
        bus.pictures[path.path] = change(LinuxThumbnailPicture(image: Self.image(width, height), uri: uri, modificationTime: modified))
    }

    private lazy var workspace: PortalWorkspace = {
        let thumbnails = LinuxFileThumbnails(bus: bus, directory: cache, work: { $0() }, deliver: { $0() }, schedule: { [unowned self] in self.timers.append($1) })
        return PortalWorkspace(bus: bus, base: Platform.current.workspace, processShell: nil, thumbnails: thumbnails)
    }()

    private func load(side: CGFloat, scale: CGFloat, completion: @escaping (PlatformImage?) -> Void) {
        workspace.thumbnail(for: file, size: CGSize(width: side, height: side), scale: scale, completion: completion)
    }

    private func request(side: CGFloat, scale: CGFloat) -> PlatformImage? {
        var results: [PlatformImage?] = []
        load(side: side, scale: scale) { results.append($0) }
        timers.forEach { $0() }
        XCTAssertEqual(results.count, 1)
        return results.first ?? nil
    }
}

private final class ThumbnailBus: SilentPortalWorkspaceBus, LinuxThumbnailBus {
    var mime = "application/pdf"
    var mimeNames: [String] = []
    var pictures: [String: LinuxThumbnailPicture] = [:]
    var decoded: [String] = []
    var requests: [LinuxThumbnailRequest] = []
    var onDecode: (() -> Void)?
    var onRequest: () -> Void = {}
    var answers = true
    var finish: [() -> Void] = []
    var cancellations = 0

    func mimeType(forFileName name: String) -> String? {
        mimeNames.append(name)
        return mime
    }

    func decodeThumbnail(at path: String, maximumPixels: Int) -> LinuxThumbnailPicture? {
        decoded.append("\(((path as NSString).deletingLastPathComponent as NSString).lastPathComponent):\(maximumPixels)")
        defer { onDecode?() }
        return pictures[path]
    }

    func createThumbnail(_ request: LinuxThumbnailRequest, finished: @escaping () -> Void) -> PlatformObservation {
        requests.append(request)
        onRequest()
        if answers { finished() } else { finish.append(finished) }
        return PlatformBlockObservation { self.cancellations += 1 }
    }
}
