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
            let started = ThemeDissolve.start(in: window, snapshot: try dissolveImage(side + dw, side + dh), intoDark: true)
            let accepted = ThemeDissolve.isAvailable && sized && abs(dw) <= 2 && abs(dh) <= 2
            XCTAssertEqual(started, accepted, "\(dw) \(dh) \(sized)")
            XCTAssertEqual(contentView.layer?.sublayers?.count ?? 0, started ? 1 : 0)
            ThemeDissolve.cancel(in: window)
        }
    }

    func testDustOverlayIsSharedAndLeavesOnceEveryItemHasFlown() throws {
        try XCTSkipUnless(DustLayer.isAvailable)
        let (window, contentView) = try dissolveWindow()
        let picture = try dissolveImage(16, 16)
        XCTAssertNil(ApplyDustAnimation(in: window, frame: CGRect(x: 0, y: 0, width: 0.5, height: 8), image: picture))
        XCTAssertNil(ApplyDustAnimations(for: []))
        XCTAssertTrue(contentView.subviews.isEmpty)
        let dust = try XCTUnwrap(ApplyDustAnimation(in: window, frame: CGRect(x: 2, y: 2, width: 8, height: 8), image: picture))
        XCTAssertTrue(dust.layer.superlayer === contentView.layer)
        XCTAssertEqual(dust.layer.frame, contentView.bounds)
        XCTAssertEqual(dust.layer.autoresizingMask, [.layerWidthSizable, .layerHeightSizable])
        XCTAssertNotNil(dust.host.element(id: "dust.1"))
        XCTAssertTrue(ApplyDustAnimation(in: window, frame: CGRect(x: 4, y: 4, width: 4, height: 4), image: picture, superview: dust) === dust)
        XCTAssertNil(ApplyDustAnimation(in: window, frame: .zero, image: picture, superview: dust))
        XCTAssertTrue(dust.layer.superlayer === contentView.layer)
        XCTAssertNotNil(dust.host.element(id: "dust.2"))
        let deadline = Date(timeIntervalSinceNow: 10)
        while dust.layer.superlayer != nil, Date() < deadline { RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.05)) }
        XCTAssertNil(dust.layer.superlayer)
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
