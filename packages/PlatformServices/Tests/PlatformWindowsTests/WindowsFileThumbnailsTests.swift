import Foundation
import PlatformServices
import PlatformWindows
import XCTest

final class WindowsFileThumbnailsTests: XCTestCase {
    private final class FakeShell: WindowsThumbnailShell {
        var state: WindowsFileState? = WindowsFileState(attributes: 0x20, lastWriteTime: 1, size: 10)
        var paths: [String] = [], requests: [WindowsThumbnailRequest] = [], replies: [(PlatformImage?) -> Void] = [], cancelled: [Int] = []
        var immediate: PlatformImage?

        func fileState(at path: String) -> WindowsFileState? {
            paths.append(path)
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
    private lazy var workspace = WindowsWorkspace(shell: FakeShellBus(), base: FakeBaseWorkspace(), thumbnails: WindowsFileThumbnails(shell: shell, work: { $0() }, schedule: { [unowned self] in
        self.timers.append(($0, $1))
        return PlatformBlockObservation {}
    }), deliver: { $0() })

    private func ask(_ address: String = "file:///C:/Docs/a%20b.pdf", size: CGSize = CGSize(width: 40, height: 30), scale: CGFloat = 2) throws {
        workspace.thumbnail(for: try XCTUnwrap(URL(string: address)), size: size, scale: scale) { [unowned self] in self.answers.append($0) }
    }

    private func image(_ width: Int, _ height: Int) throws -> PlatformImage {
        try XCTUnwrap(PlatformImage(width: width, height: height, pixels: PlatformPixels(premultipliedRGBA: Data(count: width * height * 4))))
    }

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
