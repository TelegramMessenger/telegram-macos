import Foundation
import PlatformServices
import XCTest
@testable import LocalAnimations

private final class TemplateFrames: FrameSourceProviding {
    private weak var sink: FrameSourceSink?
    var opened: [String] = []
    var closed: [String] = []
    func register(_ descriptor: FrameSourceDescriptor, load: @escaping FrameSourceLoader) -> FrameSourceRegistration? { nil }
    func resolve(_ prefix: String, _ resolver: @escaping (String) -> FrameSourceResolved?) {}
    func attach(_ sink: FrameSourceSink?) { self.sink = sink }
    func open(_ key: String) { opened.append(key) }
    func close(_ key: String) { closed.append(key) }

    func frames(_ request: UInt64, key: String, first: Int, count: Int, step: Int, width: Int32, height: Int32) {
        XCTAssertEqual(key, opened.last)
        XCTAssertEqual([first, count, step], [0, 1, 1])
        XCTAssertEqual([width, height], [36, 36])
        if key == "menu.menu_copy" {
            sink?.framesFailed(request, reason: .loadFailed)
        } else {
            sink?.frames(request, pixels: FrameSourcePixels(rowBytes: 144, bytes: Data(repeating: 255, count: 36 * 144)))
        }
    }
}

final class MenuIconFramesTests: XCTestCase {
    private let icons = MenuIconFrames()

    func testOnlyAMenuNameGetsAMenuIcon() throws {
        for name in ["menu_smile", "menu_copy", "menu_speaker_muted"] {
            let frame = try XCTUnwrap(icons.resolve(name))
            XCTAssertEqual(frame.descriptor.contentId, "menu/" + name)
            XCTAssertTrue(frame.descriptor.tintable)
            XCTAssertNil(frame.descriptor.baseColor)
        }
        XCTAssertNil(icons.resolve("not_a_sticker"))
        XCTAssertNil(icons.resolve("menu_copy:hot"))
        XCTAssertNil(LocalAnimationLayers.source("lottie:menu_smile:menu"))
        XCTAssertNil(LocalAnimationLayers.source("lottie:menu_smile:menu:hot"))
        XCTAssertNotNil(LocalAnimationLayers.source("lottie:menu_lighting:once"))
        XCTAssertNotNil(LocalAnimationLayers.source("lottie:menu_smile"))
    }

    func testNativeMenuTemplatesRequestOneStillAndContinuePastAMissingFile() {
        let source = TemplateFrames(), previous = FrameSource.shared
        FrameSource.install(source)
        defer { FrameSource.install(previous) }
        let names = LocalAnimatedSticker.allCases.map(\.rawValue).filter { $0.hasPrefix("menu_") }
        let finished = expectation(description: "templates")
        finished.expectedFulfillmentCount = names.count
        icons.registerNames { name, size, image in
            XCTAssertTrue(Thread.isMainThread)
            XCTAssertEqual(size, CGSize(width: 18, height: 18))
            if name == "menu_copy" { XCTAssertNil(image) }
            else { XCTAssertEqual(image?.width, 36) }
            finished.fulfill()
        }
        wait(for: [finished], timeout: 10)
        XCTAssertEqual(source.opened, names.map { "menu." + $0 })
        XCTAssertEqual(source.closed, source.opened)
    }
}
