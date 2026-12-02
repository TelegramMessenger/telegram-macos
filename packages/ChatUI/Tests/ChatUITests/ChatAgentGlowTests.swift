import XCTest
import Cocoa
import TelegramUtils
@testable import ChatUI

final class ChatAgentGlowTests: XCTestCase {
    override func setUp() {
        super.setUp()
        UITestBootstrap.install()
        TelegramUtilsHooks.install(.init(animationsAreLite: { false }, isLite: { _ in false }, peerTitle: { _ in "" }, peerLetters: { _ in [] }, peerIsForum: { _ in false }, peerCompactTitle: { _ in "" }, repliesPeerId: { .init(0) }))
    }

    private func makeWindow(_ size: NSSize) -> (NSWindow, NSView) {
        let window = NSWindow(contentRect: NSRect(origin: NSPoint(x: 80, y: 80), size: size), styleMask: [.borderless], backing: .buffered, defer: false)
        let container = NSView(frame: NSRect(origin: .zero, size: size))
        container.wantsLayer = true
        container.layer?.backgroundColor = NSColor(calibratedRed: 0.93, green: 0.95, blue: 0.97, alpha: 1).cgColor
        window.contentView = container
        window.orderFrontRegardless()
        return (window, container)
    }

    private func spin(_ seconds: TimeInterval) {
        RunLoop.main.run(until: Date().addingTimeInterval(seconds))
    }

    private func waitUntil(timeout: TimeInterval = 3.0, _ condition: () -> Bool) {
        let deadline = Date().addingTimeInterval(timeout)
        while !condition() && Date() < deadline {
            RunLoop.main.run(until: Date().addingTimeInterval(0.01))
        }
    }

    private func glowLayer(in host: CALayer) -> CALayer? {
        return host.sublayers?.first { $0.zPosition == 1000 }
    }

    func testGlowSitsAboveItsHostSpinsWhileShownAndRemovesItselfWhenFinished() throws {
        let (window, container) = makeWindow(NSSize(width: 360, height: 120))
        defer { window.orderOut(nil) }
        let host = try XCTUnwrap(container.layer)
        let before = host.sublayers?.count ?? 0
        let glow = ChatAgentGlow(host: host, rect: NSRect(x: 30, y: 40, width: 300, height: 40), cornerRadius: 20)
        let layer = try XCTUnwrap(glowLayer(in: host))
        XCTAssertEqual(host.sublayers?.count, before + 1)
        XCTAssertEqual(layer.opacity, 0, "nothing shows before show()")
        XCTAssertEqual(layer.frame, NSRect(x: 14, y: 24, width: 332, height: 72), "the glow spreads 16 pt around the rect")

        glow.show()
        XCTAssertEqual(layer.opacity, 1)
        let spinning = layer.sublayers?.flatMap { $0.sublayers ?? [] }.filter { $0.animation(forKey: "spin") != nil } ?? []
        XCTAssertEqual(spinning.count, ChatAgentGlow.isReduced ? 0 : 2, "the glow and the outline both rotate unless motion is reduced")

        glow.finish()
        glow.finish()
        XCTAssertEqual(layer.opacity, 0)
        waitUntil { layer.superlayer == nil }
        XCTAssertNil(layer.superlayer, "a finished glow takes itself out of the host")
        XCTAssertEqual(host.sublayers?.count ?? 0, before)
    }

    func testRendersForReview() throws {
        guard let path = ProcessInfo.processInfo.environment["AGENT_GLOW_SNAPSHOT"] else {
            throw XCTSkip("set AGENT_GLOW_SNAPSHOT to a PNG path to render the glow")
        }
        let (window, container) = makeWindow(NSSize(width: 420, height: 200))
        defer { window.orderOut(nil) }
        let composer = NSView(frame: NSRect(x: 20, y: 24, width: 380, height: 40))
        composer.wantsLayer = true
        composer.layer?.backgroundColor = NSColor.white.cgColor
        composer.layer?.cornerRadius = 20
        let bubble = NSView(frame: NSRect(x: 190, y: 110, width: 210, height: 56))
        bubble.wantsLayer = true
        bubble.layer?.backgroundColor = NSColor(calibratedRed: 0.82, green: 0.93, blue: 1, alpha: 1).cgColor
        bubble.layer?.cornerRadius = 16
        container.addSubview(composer)
        container.addSubview(bubble)
        let host = try XCTUnwrap(container.layer)
        let composerGlow = ChatAgentGlow(host: host, rect: composer.frame, cornerRadius: 20)
        let bubbleGlow = ChatAgentGlow(host: host, rect: bubble.frame, cornerRadius: 16)
        composerGlow.show()
        bubbleGlow.show()
        spin(0.6)
        CATransaction.flush()
        let image = try XCTUnwrap(CGWindowListCreateImage(.null, .optionIncludingWindow, CGWindowID(window.windowNumber), [.boundsIgnoreFraming, .bestResolution]))
        let rep = NSBitmapImageRep(cgImage: image)
        try XCTUnwrap(rep.representation(using: .png, properties: [:])).write(to: URL(fileURLWithPath: path))
    }
}
