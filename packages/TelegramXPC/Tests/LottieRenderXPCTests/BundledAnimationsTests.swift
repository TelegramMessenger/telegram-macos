import XCTest
import Foundation
import TLottie

enum LottieTestAssets {
    static var root: URL {
        var url = URL(fileURLWithPath: #filePath)
        for _ in 0 ..< 5 { url.deleteLastPathComponent() }
        return url
    }

    static func gunzip(_ url: URL) throws -> String {
        let p = Process(), pipe = Pipe()
        p.executableURL = URL(fileURLWithPath: "/usr/bin/gunzip")
        p.arguments = ["-c", url.path]
        p.standardOutput = pipe; p.standardError = Pipe()
        try p.run()
        let data = pipe.fileHandleForReading.readDataToEndOfFile()
        p.waitUntilExit()
        XCTAssertEqual(p.terminationStatus, 0, url.lastPathComponent)
        return try XCTUnwrap(String(data: data, encoding: .utf8))
    }

    static func animation(_ name: String) throws -> String {
        try gunzip(root.appendingPathComponent("Resources/tgs/\(name).tgs"))
    }
}

final class BundledAnimationsTests: XCTestCase {
    func testEveryBundledAnimationIsGzippedLottieAndHandRaiseRenders() throws {
        var animations: [URL] = []
        for folder in ["Resources", "Telegram-Mac/Assets.xcassets", "TelegramShare", "packages"] {
            let e = FileManager.default.enumerator(at: LottieTestAssets.root.appendingPathComponent(folder), includingPropertiesForKeys: nil)
            while let url = e?.nextObject() as? URL {
                if !url.path.contains("/.build/"), url.pathExtension == "tgs" { animations.append(url) }
            }
        }
        XCTAssertGreaterThan(animations.count, 300)
        for url in animations.sorted(by: { $0.path < $1.path }) {
            let data = try Data(contentsOf: url)
            XCTAssertEqual(Array(data.prefix(2)), [0x1f, 0x8b], "\(url.lastPathComponent) is not gzip")
            XCTAssertNotNil(TLottieBridge(json: try LottieTestAssets.gunzip(url)), "\(url.lastPathComponent) failed")
        }
        let bridge = try XCTUnwrap(TLottieBridge(json: try LottieTestAssets.animation("voice_chat_hand_on_unmuted")))
        XCTAssertEqual(bridge.endFrame() - bridge.startFrame(), 36)
        for frame: Int32 in [0, 35] {
            var data = [UInt8](repeating: 0, count: 120 * 480)
            bridge.renderFrame(with: frame, into: &data, width: 120, height: 120, bytesPerRow: 480)
            XCTAssertGreaterThan(stride(from: 3, to: data.count, by: 4).reduce(0) { $0 + (data[$1] != 0 ? 1 : 0) }, 200)
        }
    }
}
