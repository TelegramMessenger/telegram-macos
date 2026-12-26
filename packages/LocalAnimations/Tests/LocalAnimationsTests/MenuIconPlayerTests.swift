import Foundation
import LottiePlayer
import PlatformServices
import SwiftSignalKit
import TelegramMediaResources
import XCTest
@testable import LocalAnimations

private final class AnyAnimation: LocalBundleRemoteSource {
    func verifiedData(name: String, ext: String) -> Data? { Data("not parsed in the app".utf8) }
    func availableData(name: String, ext: String) -> Signal<Data, NoError> { .complete() }
}

private final class DrawerLog {
    private let lock = NSLock()
    private var opened: [PlatformColor?] = []
    private var drawn: Set<Int32> = []

    func open(_ tint: PlatformColor?) { lock.withLock { opened.append(tint) } }
    func draw(_ frame: Int32) { lock.withLock { _ = drawn.insert(frame) } }
    var tints: [PlatformColor?] { lock.withLock { opened } }
    var frames: Set<Int32> { lock.withLock { drawn } }
}

private final class BlankFrames: LottieRendererBridge {
    private let log: DrawerLog

    init(_ log: DrawerLog, tint: PlatformColor?) {
        self.log = log
        log.open(tint)
    }

    var hasTerminalFailure: Bool { false }
    var terminalFailureCheck: () -> Bool { { false } }
    func startFrame() -> Int32 { 0 }
    func endFrame() -> Int32 { 12 }
    func fps() -> Int32 { 60 }
    func setColor(_ color: PlatformColor, forKeyPath keyPath: String) {}

    func renderFrameIfPossible(with index: Int32, pixels: inout [UInt8], width: Int32, height: Int32, bytesPerRow: Int32) -> Bool {
        log.draw(index)
        return true
    }

    func renderFrameWaiting(with index: Int32, pixels: inout [UInt8], width: Int32, height: Int32, bytesPerRow: Int32, timeout: TimeInterval) -> Bool {
        renderFrameIfPossible(with: index, pixels: &pixels, width: width, height: height, bytesPerRow: bytesPerRow)
    }
}

final class MenuIconPlayerTests: XCTestCase {
    private let red = PlatformColor(red: 1, green: 0, blue: 0)
    private let frames = MenuIconFrames()
    private var log = DrawerLog()

    override func setUp() {
        super.setUp()
        log = DrawerLog()
        let log = log
        makeLottieRenderer = { _, tint, _ in BlankFrames(log, tint: tint) }
        LocalBundleResources.install(AnyAnimation())
    }

    override func tearDown() {
        makeLottieRenderer = nil
        super.tearDown()
    }

    private func pictures(of icon: MenuIconPlayer, for seconds: Double) -> Int {
        var shown: [AnyObject] = []
        let end = Date().addingTimeInterval(seconds)
        while Date() < end {
            RunLoop.main.run(until: Date().addingTimeInterval(0.004))
            guard let contents = icon.layer.sublayers?.last?.contents ?? icon.layer.contents else { continue }
            let picture = contents as AnyObject
            if shown.last !== picture { shown.append(picture) }
        }
        return shown.count
    }

    func testTheIconRestsOnItsFirstFrameInItsColorAndPlaysOnceWhenThePointerComes() {
        let icon = MenuIconPlayer(.menu_smile, frames: frames, playsOnHover: { true })
        icon.load(red, scale: 2)
        XCTAssertEqual(pictures(of: icon, for: 1), 1)
        XCTAssertEqual(log.frames, [0])
        XCTAssertFalse(log.tints.isEmpty)
        XCTAssertTrue(log.tints.allSatisfy { $0 == red })
        icon.update(hot: true, color: red, scale: 2)
        XCTAssertGreaterThan(pictures(of: icon, for: 1), 3)
        XCTAssertGreaterThan(log.frames.count, 3)
        icon.update(hot: true, color: red, scale: 2)
        XCTAssertEqual(pictures(of: icon, for: 0.5), 1)
        icon.update(hot: false, color: red, scale: 2)
        XCTAssertEqual(pictures(of: icon, for: 0.5), 1)
        icon.update(hot: true, color: red, scale: 2)
        XCTAssertGreaterThan(pictures(of: icon, for: 1), 3)
    }

    func testTheIconStaysAtRestWhenTheAnimationsOfMenusAreOff() {
        let icon = MenuIconPlayer(.menu_smile, frames: frames, playsOnHover: { false })
        icon.load(red, scale: 3)
        icon.update(hot: true, color: red, scale: 3)
        XCTAssertEqual(pictures(of: icon, for: 1), 1)
        XCTAssertEqual(log.frames, [0])
    }

    func testOnlyAMenuNameGetsAMenuIcon() throws {
        func isMenuIcon(_ image: String) throws -> Bool {
            let source = try XCTUnwrap(LocalAnimationLayers.source(image), image)
            return LocalAnimationLayers.layer(source, data: Data(), menuIcons: frames, playsOnHover: { true }) is LocalMenuIconLayer
        }
        XCTAssertTrue(try isMenuIcon("lottie:menu_smile:menu"))
        XCTAssertTrue(try isMenuIcon("lottie:menu_smile:menu:hot"))
        XCTAssertFalse(try isMenuIcon("lottie:menu_lighting:once"))
        XCTAssertFalse(try isMenuIcon("lottie:menu_smile"))
    }
}
