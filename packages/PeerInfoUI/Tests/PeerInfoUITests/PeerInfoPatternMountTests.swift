import InlineStickerLayer
import InputDataUI
import LoomCore
import LoomUI
import XCTest
@testable import PeerInfoUI

final class PeerInfoPatternMountTests: XCTestCase {
    func testPatternMovesBetweenItsMountsAndFollowsTheirSize() throws {
        let own = PeerInfoPatternMount(source: "own"), cover = PeerInfoPatternMount(source: "cover")
        let host = LoomLayerHost(document: try XCTUnwrap(try? Document(nodes: [Node(kind: .spacer)])), trust: .app, startsSources: false)
        let element = try XCTUnwrap(host.runtime.root), space = try XCTUnwrap(LoomColorSpace(name: LoomColorSpace.sRGB))
        own.update(element, size: CGSize(width: 180, height: 180), scale: 2, space: space, theme: .light)
        cover.update(element, size: CGSize(width: 400, height: 600), scale: 2, space: space, theme: .light)
        let pattern = PeerInfoSpawnEmojiPattern(size: CGSize(width: 180, height: 180))
        XCTAssertTrue(own.show(pattern))
        XCTAssertFalse(own.show(pattern))
        XCTAssertTrue(pattern.patternLayer.superlayer === own.nativeContent)
        own.show(nil)
        XCTAssertNil(pattern.patternLayer.superlayer)
        cover.show(pattern)
        XCTAssertTrue(pattern.patternLayer.superlayer === cover.nativeContent)
        XCTAssertEqual(pattern.size, CGSize(width: 400, height: 600))
        cover.update(element, size: CGSize(width: 500, height: 640), scale: 2, space: space, theme: .light)
        XCTAssertEqual(pattern.size, CGSize(width: 500, height: 640))
        let next = PeerInfoSpawnEmojiPattern(size: CGSize(width: 180, height: 180))
        cover.show(next)
        XCTAssertNil(pattern.patternLayer.superlayer)
        XCTAssertEqual(next.size, CGSize(width: 500, height: 640))
    }

    func testHeaderCoverKeepsTheFadingPatternUntilTheDocumentFinishes() throws {
        UITestBootstrap.install()
        let page = PeerInfoLoomPage(frame: CGRect(x: 0, y: 0, width: 400, height: 600))
        page.attach(environment: testLightEnvironment(), account: NSObject())
        let runtime = try XCTUnwrap(page.screen?.loomView?.runtime)
        let pattern = PeerInfoSpawnEmojiPattern(size: CGSize(width: 180, height: 180)), other = PeerInfoSpawnEmojiPattern(size: CGSize(width: 180, height: 180))
        page.showProfilePattern(pattern, animated: false)
        XCTAssertTrue(page.coverPattern.pattern === pattern)
        page.hideProfilePattern(other, animated: false)
        XCTAssertTrue(page.coverPattern.pattern === pattern)
        page.hideProfilePattern(pattern, animated: true)
        XCTAssertTrue(page.coverPattern.pattern === pattern)
        page.showProfilePattern(other, animated: true)
        XCTAssertTrue(page.coverPattern.pattern === other)
        XCTAssertNotEqual(runtime.value(of: "profilePatternFade"), .null)
        page.hideProfilePattern(other, animated: true)
        let faded = expectation(description: "faded")
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { faded.fulfill() }
        wait(for: [faded], timeout: 5)
        XCTAssertNil(page.coverPattern.pattern)
    }

    func testReturningPatternCancelsItsFade() throws {
        UITestBootstrap.install()
        let page = PeerInfoLoomPage(frame: CGRect(x: 0, y: 0, width: 400, height: 600))
        page.attach(environment: testLightEnvironment(), account: NSObject())
        let pattern = PeerInfoSpawnEmojiPattern(size: CGSize(width: 180, height: 180))
        page.showProfilePattern(pattern, animated: false)
        page.hideProfilePattern(pattern, animated: true)
        page.showProfilePattern(pattern, animated: true)
        let settled = expectation(description: "settled")
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { settled.fulfill() }
        wait(for: [settled], timeout: 5)
        XCTAssertTrue(page.coverPattern.pattern === pattern)
    }
}
