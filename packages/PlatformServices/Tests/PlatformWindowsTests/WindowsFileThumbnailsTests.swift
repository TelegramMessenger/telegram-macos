import Foundation
import PlatformServices
@testable import PlatformWindows
import XCTest

final class WindowsFileThumbnailsTests: XCTestCase {
    private final class FakeShell: WindowsThumbnailShell {
        var state: WindowsFileState? = WindowsFileState(attributes: 0x20, lastWriteTime: 1, size: 10)
        var paths: [String] = [], requests: [WindowsThumbnailRequest] = [], replies: [(PlatformImage?) -> Void] = [], cancelled: [Int] = []
        var immediate: PlatformImage?
        var onState: (() -> Void)?
        var identityPaths: [String] = []
        var identityReader: (() -> String?)?
        func fileIdentity(at path: String) -> String? {
            identityPaths.append(path)
            return identityReader?()
        }

        func fileState(at path: String) -> WindowsFileState? {
            paths.append(path)
            onState?()
            return state
        }

        func thumbnail(_ request: WindowsThumbnailRequest, reply: @escaping (PlatformImage?) -> Void) -> PlatformObservation {
            let id = requests.count
            requests.append(request)
            replies.append(reply)
            if let immediate = immediate { reply(immediate) }
            return PlatformBlockObservation { [weak self] in self?.cancelled.append(id) }
        }
    }

    private let shell = FakeShell()
    private var timers: [(delay: TimeInterval, action: () -> Void)] = []
    private var answers: [PlatformImage?] = []
    private var jobs: [() -> Void]?
    private lazy var workspace = WindowsWorkspace(shell: FakeShellBus(), base: FakeBaseWorkspace(), thumbnails: WindowsFileThumbnails(shell: shell, work: { [unowned self] job in
        if self.jobs == nil { job() } else { self.jobs?.append(job) }
    }, schedule: { [unowned self] in
        self.timers.append(($0, $1))
        return PlatformBlockObservation {}
    }), deliver: { $0() })

    private func ask(_ address: String = "file:///C:/Docs/a%20b.pdf", size: CGSize = CGSize(width: 40, height: 30), scale: CGFloat = 2) throws {
        workspace.thumbnail(for: try XCTUnwrap(URL(string: address)), size: size, scale: scale) { [unowned self] in self.answers.append($0) }
    }

    private func image(_ width: Int, _ height: Int) throws -> PlatformImage {
        try XCTUnwrap(PlatformImage(width: width, height: height, pixels: PlatformPixels(premultipliedRGBA: Data(count: width * height * 4))))
    }

    private func localMetadata(_ file: URL) -> WindowsFileState? {
        guard let values = try? FileManager.default.attributesOfItem(atPath: file.path),
              let size = values[.size] as? NSNumber, let date = values[.modificationDate] as? Date else { return nil }
        return WindowsFileState(attributes: 0x20, lastWriteTime: UInt64(date.timeIntervalSince1970 * 1000), size: size.uint64Value)
    }

    private func withSameMetadataReplacement(_ test: (URL, () throws -> Void) throws -> Void) throws {
        let manager = FileManager.default
        let folder = manager.temporaryDirectory.appendingPathComponent("windows-thumb-identity-\(UUID().uuidString)", isDirectory: true)
        try manager.createDirectory(at: folder, withIntermediateDirectories: false)
        defer { try? manager.removeItem(at: folder) }
        let original = folder.appendingPathComponent("a.pdf"), replacement = folder.appendingPathComponent("next.pdf")
        let oldBytes = Data([1, 2, 3, 4]), newBytes = Data([8, 7, 6, 5])
        try oldBytes.write(to: original); try newBytes.write(to: replacement)
        let time = Date(timeIntervalSince1970: 1_600_000_000)
        try manager.setAttributes([.modificationDate: time], ofItemAtPath: original.path)
        try manager.setAttributes([.modificationDate: time], ofItemAtPath: replacement.path)
        let before = try XCTUnwrap(localMetadata(original))
        XCTAssertEqual(before, localMetadata(replacement))
        let previousVersion = try XCTUnwrap(Platform.current.regularFiles.version(ofFile: original.path)).stamp
        shell.onState = { [unowned self] in self.shell.state = self.localMetadata(original) }
        shell.identityReader = { Platform.current.regularFiles.version(ofFile: original.path)?.stamp }
        defer {
            shell.onState = nil
            shell.identityReader = nil
        }
        try test(original) {
            try Platform.current.regularFiles.replaceItem(at: original, with: replacement)
            XCTAssertEqual(try Data(contentsOf: original), newBytes)
            XCTAssertEqual(before, self.localMetadata(original))
            XCTAssertNotEqual(previousVersion, try XCTUnwrap(Platform.current.regularFiles.version(ofFile: original.path)).stamp)
        }
    }

    func testSameMetadataReplacementDiscardsCachedPicture() throws {
        try withSameMetadataReplacement { _, replace in
            try ask()
            try replace()
            shell.replies[0](try image(80, 60))
            XCTAssertEqual(answers.count, 1)
            XCTAssertNil(answers[0], "A thumbnail of the previous file is not a thumbnail of the new file")
        }
    }

    func testSameMetadataReplacementPreventsExtraction() throws {
        try withSameMetadataReplacement { _, replace in
            try ask()
            try replace()
            shell.replies[0](nil)
            XCTAssertEqual(shell.requests.map(\.flags), [0x18])
            XCTAssertEqual(answers.count, 1)
            XCTAssertNil(answers.first ?? nil)
        }
    }

    func testSameMetadataReplacementDiscardsExtractedPicture() throws {
        try withSameMetadataReplacement { _, replace in
            try ask()
            shell.replies[0](nil)
            XCTAssertEqual(shell.requests.map(\.flags), [0x18, 0x09])
            try replace()
            shell.replies[1](try image(80, 60))
            XCTAssertEqual(answers.count, 1)
            XCTAssertNil(answers[0], "Do not deliver the image from the replaced file")
        }
    }

    func testAStableLocalIdentityKeepsTheCachedThumbnail() throws {
        shell.identityReader = { "volume:file" }
        try ask()
        shell.replies[0](try image(80, 60))
        XCTAssertEqual(shell.identityPaths, ["C:\\Docs\\a b.pdf", "C:\\Docs\\a b.pdf"])
        XCTAssertNotNil(answers.first ?? nil)
    }

    func testLossOfKnownIdentityDiscardsTheCachedThumbnail() throws {
        shell.identityReader = { "volume:file" }
        try ask()
        shell.identityReader = { nil }
        shell.replies[0](try image(80, 60))
        XCTAssertEqual(answers.count, 1)
        XCTAssertNil(answers.first ?? nil)
    }

    #if os(Windows)
    private final class MetadataProbe: WindowsThumbnailShell {
        func fileState(at path: String) -> WindowsFileState? { nil }
        func thumbnail(_ request: WindowsThumbnailRequest, reply: @escaping (PlatformImage?) -> Void) -> PlatformObservation {
            reply(nil)
            return PlatformBlockObservation {}
        }
    }

    func testNativeMetadataOnlyFileIdentityChangesWhenTheFileIsReplaced() throws {
        try withSameMetadataReplacement { original, replace in
            let path = try XCTUnwrap(WindowsFilePath.windowsPath(from: original))
            let probe = MetadataProbe()
            let before = try XCTUnwrap(probe.fileIdentity(at: path))
            XCTAssertEqual(before, Platform.current.regularFiles.version(ofFile: original.path)?.stamp)
            XCTAssertEqual(before, probe.fileIdentity(at: path))
            shell.identityReader = { probe.fileIdentity(at: path) }
            try ask()
            try replace()
            let after = try XCTUnwrap(probe.fileIdentity(at: path))
            XCTAssertNotEqual(before, after)
            shell.replies[0](try image(80, 60))
            XCTAssertEqual(answers.count, 1)
            XCTAssertNil(answers.first ?? nil)
        }
    }

    func testMetadataIdentityRejectsNonlocalAndMalformedPaths() {
        let probe = MetadataProbe()
        for path in ["relative.pdf", "C:\\", "\\\\server\\share\\preview.tmp", "C:\\temp\\bad\u{7f}.pdf"] {
            XCTAssertNil(probe.fileIdentity(at: path))
        }
    }
    #endif

    func testValuesMatchWindows() {
        XCTAssertEqual([WindowsThumbnailRequest.biggerSizeOK, WindowsThumbnailRequest.thumbnailOnly, WindowsThumbnailRequest.inCacheOnly], [1, 8, 16])
    }

    func testACachedThumbnailIsUsedWithoutMakingOne() throws {
        try ask()
        XCTAssertEqual(shell.requests.map(\.path), ["C:\\Docs\\a b.pdf"])
        XCTAssertEqual(shell.requests.map(\.pixels), [80])
        XCTAssertEqual(shell.requests.map(\.flags), [0x18])
        shell.replies[0](try image(80, 60))
        XCTAssertEqual(answers.map { $0?.size }, [CGSize(width: 40, height: 30)])
        XCTAssertEqual(shell.requests.count, 1)
        XCTAssertEqual(shell.cancelled, [0])
    }

    func testAMissingThumbnailIsMadeOnce() throws {
        try ask()
        shell.replies[0](nil)
        XCTAssertEqual(shell.requests.map(\.flags), [0x18, 0x09])
        shell.replies[1](try image(160, 120))
        shell.replies[1](try image(80, 60))
        timers.forEach { $0.action() }
        XCTAssertEqual(answers.map { $0?.size }, [CGSize(width: 40, height: 30)])
        XCTAssertEqual(answers.first??.width, 160)
    }

    func testAFileWithoutAThumbnailAnswersNil() throws {
        try ask()
        shell.replies[0](nil)
        shell.replies[1](nil)
        XCTAssertEqual(answers.count, 1)
        XCTAssertNil(answers[0])
    }

    func testASmallThumbnailIsNotEnlarged() throws {
        try ask()
        shell.replies[0](try image(20, 10))
        XCTAssertEqual(answers.map { $0?.size }, [CGSize(width: 10, height: 5)])
    }

    func testCloudFilesAreNotDownloaded() throws {
        for attributes in [0x1000, 0x4_0000, 0x40_0000] as [UInt32] {
            (shell.requests, shell.replies, answers) = ([], [], [])
            shell.state = WindowsFileState(attributes: attributes | 0x20, lastWriteTime: 1, size: 10)
            try ask()
            shell.replies[0](nil)
            XCTAssertEqual(shell.requests.count, 1)
            XCTAssertEqual(answers.count, 1)
            try ask()
            shell.replies[1](try image(80, 60))
            XCTAssertNotNil(answers[1])
        }
        XCTAssertTrue(shell.identityPaths.isEmpty, "Cache-only placeholders must not open a file to read its identity")
    }

    private func startCacheMiss() throws {
        (shell.requests, shell.replies, shell.cancelled, shell.paths, answers, timers, jobs) = ([], [], [], [], [], [], [])
        shell.state = WindowsFileState(attributes: 0x20, lastWriteTime: 1, size: 10)
        try ask()
        try runJob()
        try XCTUnwrap(shell.replies.first)(nil)
        XCTAssertEqual(shell.requests.map(\.flags), [0x18])
        XCTAssertEqual(shell.paths.count, 1)
    }

    private func runJob() throws {
        let job = try XCTUnwrap(jobs?.first)
        jobs?.removeFirst()
        job()
    }

    private func checkRefusal() {
        XCTAssertEqual(shell.requests.map(\.flags), [0x18])
        XCTAssertEqual(shell.cancelled, [0])
        XCTAssertEqual(answers.map { $0?.width }, [nil])
        timers.forEach { $0.action() }
        XCTAssertEqual(answers.count, 1)
    }

    func testCacheMissRechecksTheFileBeforeAllowingExtraction() throws {
        let states: [WindowsFileState?] = [0x1000, 0x4_0000, 0x40_0000, 0x10].map {
            WindowsFileState(attributes: $0, lastWriteTime: 1, size: 10)
        } + [nil, WindowsFileState(attributes: 0x20, lastWriteTime: 2, size: 10), WindowsFileState(attributes: 0x20, lastWriteTime: 1, size: 11)]
        for state in states {
            try startCacheMiss()
            shell.state = state
            try runJob()
            checkRefusal()
        }
    }

    func testTimeoutBeforeTheFirstFileCheckSkipsTheShell() throws {
        jobs = []
        try ask()
        timers.forEach { $0.action() }
        XCTAssertEqual(answers.map { $0?.width }, [nil])
        try runJob()
        XCTAssertTrue(shell.paths.isEmpty)
        XCTAssertTrue(shell.requests.isEmpty)
        XCTAssertEqual(answers.count, 1)
    }

    func testTimeoutInsideTheFirstFileCheckStopsBeforeReadingIdentity() throws {
        shell.onState = { [unowned self] in self.timers.forEach { $0.action() } }
        try ask()
        XCTAssertEqual(shell.paths.count, 1)
        XCTAssertTrue(shell.identityPaths.isEmpty)
        XCTAssertTrue(shell.requests.isEmpty)
        XCTAssertEqual(answers.map { $0?.width }, [nil])
    }

    func testTimeoutBeforeOrDuringTheFileRecheckPreventsExtraction() throws {
        try startCacheMiss()
        timers.forEach { $0.action() }
        try runJob()
        XCTAssertEqual(shell.paths.count, 1)
        checkRefusal()

        try startCacheMiss()
        shell.onState = { [unowned self] in self.timers.forEach { $0.action() } }
        try runJob()
        XCTAssertEqual(shell.paths.count, 2)
        checkRefusal()
    }

    func testTheFileIsStillCheckedAfterExtraction() throws {
        for state in [WindowsFileState(attributes: 0x80, lastWriteTime: 1, size: 11), WindowsFileState(attributes: 0x10, lastWriteTime: 1, size: 10)] {
            try startCacheMiss()
            shell.state = WindowsFileState(attributes: 0x80, lastWriteTime: 1, size: 10)
            try runJob()
            XCTAssertEqual(shell.requests.map(\.flags), [0x18, 0x09])
            shell.state = state
            try XCTUnwrap(shell.replies.last)(image(80, 60))
            try runJob()
            XCTAssertEqual(answers.map { $0?.width }, [nil])
            timers.forEach { $0.action() }
            XCTAssertEqual(answers.count, 1)
        }
    }

    func testAThumbnailOfAnOlderFileIsNotShown() throws {
        for state in [WindowsFileState(attributes: 0x20, lastWriteTime: 2, size: 10), WindowsFileState(attributes: 0x20, lastWriteTime: 1, size: 11), nil] {
            answers = []
            shell.replies = []
            shell.state = WindowsFileState(attributes: 0x20, lastWriteTime: 1, size: 10)
            try ask()
            shell.state = state
            shell.replies[0](try image(80, 60))
            XCTAssertEqual(answers.count, 1)
            XCTAssertNil(answers[0])
        }
        answers = []
        shell.replies = []
        shell.state = WindowsFileState(attributes: 0x20, lastWriteTime: 1, size: 10)
        try ask()
        shell.state = WindowsFileState(attributes: 0x80, lastWriteTime: 1, size: 10)
        shell.replies[0](try image(80, 60))
        XCTAssertNotNil(answers[0])
    }

    func testASilentShellIsLeftAfterTheTimeout() throws {
        try ask()
        XCTAssertEqual(timers.map(\.delay), [WindowsFileThumbnails.timeout])
        timers[0].action()
        XCTAssertEqual(answers.count, 1)
        XCTAssertNil(answers[0])
        XCTAssertEqual(shell.cancelled, [0])
        shell.replies[0](nil)
        shell.replies[0](try image(80, 60))
        XCTAssertEqual(answers.count, 1)
        XCTAssertEqual(shell.requests.count, 1)
    }

    func testAnAnswerBeforeTheCallReturnsClosesTheRequest() throws {
        shell.immediate = try image(80, 60)
        try ask()
        XCTAssertEqual(answers.count, 1)
        XCTAssertNotNil(answers[0])
        XCTAssertEqual(shell.cancelled, [0])
    }

    func testOnlyLocalFilesReachTheShell() throws {
        for address in ["file://server/share/a.pdf", "file:///C:/Docs/NUL.pdf", "file:///C:/a.pdf%3Astream", "https://telegram.org/a.pdf", "file:///a.pdf"] {
            try ask(address)
        }
        XCTAssertTrue(shell.paths.isEmpty)
        shell.state = WindowsFileState(attributes: 0x10, lastWriteTime: 1, size: 0)
        try ask()
        shell.state = nil
        try ask()
        XCTAssertTrue(shell.requests.isEmpty)
        XCTAssertEqual(answers.count, 7)
        XCTAssertTrue(answers.allSatisfy { $0 == nil })
    }

    func testSizesAreBounded() throws {
        for (size, scale) in [(CGSize(width: 0, height: 10), 2), (CGSize(width: 10, height: -1), 2), (CGSize(width: CGFloat.infinity, height: 10), 2), (CGSize(width: 10, height: 10), 0), (CGSize(width: 10, height: 10), .nan)] as [(CGSize, CGFloat)] {
            try ask(size: size, scale: scale)
        }
        XCTAssertEqual(answers.count, 5)
        XCTAssertTrue(shell.paths.isEmpty)
        try ask(size: CGSize(width: 10, height: 33), scale: 1.5)
        try ask(size: CGSize(width: 5000, height: 10), scale: 2)
        XCTAssertEqual(shell.requests.map(\.pixels), [50, 1024])
    }

    func testAWorkspaceWithoutTheShellAsksItsBase() throws {
        let base = FakeBaseWorkspace()
        let plain = WindowsWorkspace(shell: FakeShellBus(), base: base)
        let url = try XCTUnwrap(URL(string: "file:///C:/a.pdf"))
        plain.thumbnail(for: url, size: CGSize(width: 1, height: 1), scale: 1) { _ in }
        XCTAssertEqual(base.thumbnailRequests, [url])
    }
}
