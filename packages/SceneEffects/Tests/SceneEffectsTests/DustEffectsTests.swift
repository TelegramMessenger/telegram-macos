import AppKit
import XCTest
@testable import SceneEffects

final class DustEffectsTests: XCTestCase {
    func testDissolveStartsOnlyForSnapshotsWithinTwoPixelsOfTheWindow() throws {
        let (window, contentView) = try dissolveWindow()
        defer { ThemeDissolve.cancel(in: window) }
        let side = Int(16 * window.backingScaleFactor)
        let cases = [(0, 0), (2, -2), (-2, 2), (3, 0), (-3, 0), (0, 3), (0, -3)].map { ($0, $1, true) } + [(0, 0, false)]
        for (dw, dh, sized) in cases {
            if !sized { contentView.setFrameSize(.zero) }
            let snapshot = try dissolveImage(side + dw, side + dh)
            let running = ThemeDissolveRun(window: window, contentView: contentView, image: snapshot, style: ThemeDissolveStyle(), intoDark: false, bubbled: nil)
            running.attach(to: contentView, in: window)
            let started = ThemeDissolve.start(in: window, snapshot: snapshot, intoDark: true)
            let accepted = ThemeDissolve.isAvailable && sized && abs(dw) <= 2 && abs(dh) <= 2
            XCTAssertEqual(running.view.surface.superlayer == nil, accepted, "\(dw) \(dh) \(sized)")
            XCTAssertTrue(accepted || !started)
            XCTAssertEqual(contentView.layer?.sublayers?.count ?? 0, started || !accepted ? 1 : 0)
            ThemeDissolve.cancel(in: window)
        }
    }

    func testDustOverlayIsSharedAndLeavesOnceEveryItemHasFlown() throws {
        try XCTSkipUnless(DustLayer.isAvailable)
        let (window, contentView) = try dissolveWindow()
        let picture = NSImage(cgImage: try dissolveImage(16, 16), size: NSSize(width: 16, height: 16))
        XCTAssertNil(ApplyDustAnimation(in: window, frame: CGRect(x: 0, y: 0, width: 0.5, height: 8), image: picture))
        XCTAssertNil(ApplyDustAnimations(for: []))
        XCTAssertTrue(contentView.subviews.isEmpty)
        let dust = try XCTUnwrap(ApplyDustAnimation(in: window, frame: CGRect(x: 2, y: 2, width: 8, height: 8), image: picture))
        XCTAssertTrue(dust.superlayer === contentView.layer)
        XCTAssertEqual(dust.frame, contentView.bounds)
        XCTAssertEqual(dust.autoresizingMask, [.layerWidthSizable, .layerHeightSizable])
        XCTAssertTrue(ApplyDustAnimation(in: window, frame: CGRect(x: 4, y: 4, width: 4, height: 4), image: picture, superview: dust) === dust)
        XCTAssertNil(ApplyDustAnimation(in: window, frame: .zero, image: picture, superview: dust))
        XCTAssertTrue(dust.superlayer === contentView.layer)
        let deadline = Date(timeIntervalSinceNow: 10)
        while dust.superlayer != nil, Date() < deadline { RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.05)) }
        XCTAssertNil(dust.superlayer)
    }

    static func appleChipGeneration() throws -> Int {
        let process = Process(), output = Pipe()
        process.executableURL = URL(fileURLWithPath: "/usr/sbin/sysctl")
        process.arguments = ["-n", "machdep.cpu.brand_string"]
        process.standardOutput = output
        try process.run()
        process.waitUntilExit()
        let brand = String(decoding: output.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
        return brand.split(whereSeparator: \.isWhitespace).compactMap { $0.first == "M" ? Int($0.dropFirst()) : nil }.first ?? 0
    }
}
