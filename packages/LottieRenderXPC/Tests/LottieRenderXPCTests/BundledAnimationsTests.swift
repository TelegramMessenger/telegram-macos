import XCTest
import AppKit
import TLottie

final class BundledAnimationsTests: XCTestCase {
    private var root: URL {
        return URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
    }

    private func bundledAnimations() -> [URL] {
        let folders = ["Resources", "Telegram-Mac/Assets.xcassets", "TelegramShare", "packages"]
        var result: [URL] = []
        for folder in folders {
            let enumerator = FileManager.default.enumerator(at: root.appendingPathComponent(folder), includingPropertiesForKeys: nil)
            while let url = enumerator?.nextObject() as? URL {
                if url.path.contains("/.build/") {
                    continue
                }
                if url.pathExtension == "tgs" {
                    result.append(url)
                }
            }
        }
        return result.sorted { $0.path < $1.path }
    }

    private func gunzip(_ url: URL) throws -> String {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/gunzip")
        process.arguments = ["-c", url.path]
        let pipe = Pipe()
        process.standardOutput = pipe
        process.standardError = Pipe()
        try process.run()
        let data = pipe.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        XCTAssertEqual(process.terminationStatus, 0, url.lastPathComponent)
        return String(data: data, encoding: .utf8) ?? ""
    }

    private func coverage(_ bridge: TLottieBridge, frame: Int32, side: Int32) -> Int {
        let bytesPerRow = side * 4
        var data = Data(count: Int(side * bytesPerRow))
        data.withUnsafeMutableBytes { bytes in
            bridge.renderFrame(with: frame, into: bytes.baseAddress!.assumingMemoryBound(to: UInt8.self), width: side, height: side, bytesPerRow: bytesPerRow)
        }
        var covered = 0
        data.withUnsafeBytes { bytes in
            let pixels = bytes.bindMemory(to: UInt8.self)
            var index = 3
            while index < pixels.count {
                if pixels[index] != 0 {
                    covered += 1
                }
                index += 4
            }
        }
        return covered
    }

    func testEveryBundledAnimationIsGzippedLottie() throws {
        let animations = bundledAnimations()
        XCTAssertGreaterThan(animations.count, 300)
        for url in animations {
            let data = try Data(contentsOf: url)
            XCTAssertEqual(Array(data.prefix(2)), [0x1f, 0x8b], "\(url.lastPathComponent) is not gzip")
            let json = try gunzip(url)
            XCTAssertNotNil(TLottieBridge(json: json), "\(url.lastPathComponent) does not load as Lottie")
        }
    }

    func testHandRaiseFromUnmutedRenders() throws {
        let url = root.appendingPathComponent("Resources/tgs/voice_chat_hand_on_unmuted.tgs")
        let bridge = try XCTUnwrap(TLottieBridge(json: try gunzip(url)))
        XCTAssertEqual(bridge.endFrame() - bridge.startFrame(), 36)
        XCTAssertGreaterThan(coverage(bridge, frame: 0, side: 120), 200)
        XCTAssertGreaterThan(coverage(bridge, frame: 35, side: 120), 200)
    }
}
