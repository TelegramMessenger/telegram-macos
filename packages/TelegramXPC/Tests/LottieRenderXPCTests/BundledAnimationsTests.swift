import XCTest
import Foundation
import LottieRenderCore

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
    private func bundled() -> [URL] {
        var animations: [URL] = []
        for folder in ["Resources", "Telegram-Mac/Assets.xcassets", "TelegramShare", "packages"] {
            let e = FileManager.default.enumerator(at: LottieTestAssets.root.appendingPathComponent(folder), includingPropertiesForKeys: nil)
            while let url = e?.nextObject() as? URL {
                if !url.path.contains("/.build/"), url.pathExtension == "tgs" { animations.append(url) }
            }
        }
        return animations.sorted { $0.path < $1.path }
    }

    private func drawnPixels(_ frame: Data?) -> Int {
        guard let bytes = frame.map([UInt8].init) else { return 0 }
        return stride(from: 3, to: bytes.count, by: 4).reduce(0) { $0 + (bytes[$1] != 0 ? 1 : 0) }
    }

    func testEveryBundledAnimationIsGzippedLottieAndHandRaiseRenders() throws {
        let animations = bundled()
        XCTAssertGreaterThan(animations.count, 300)
        for url in animations {
            let data = try Data(contentsOf: url)
            XCTAssertEqual(Array(data.prefix(2)), [0x1f, 0x8b], "\(url.lastPathComponent) is not gzip")
            XCTAssertNotNil(LocalLottie(json: try LottieTestAssets.gunzip(url)), "\(url.lastPathComponent) failed")
        }
        let animation = try XCTUnwrap(LocalLottie(json: try LottieTestAssets.animation("voice_chat_hand_on_unmuted")))
        XCTAssertEqual(animation.lottieTiming.end - animation.lottieTiming.start, 36)
        for frame: Int32 in [0, 35] {
            XCTAssertGreaterThan(drawnPixels(animation.renderedFrame(frame, width: 120, height: 120, bytesPerRow: 480)), 200)
        }
    }

    func testFillColorsAndSkinTonesOpenAndDraw() throws {
        let settings = [LottieRenderOptions(color: [0, 0, 1])] + (0 ... 4).map { LottieRenderOptions(fitzModifier: $0) }
        let samples = bundled().enumerated().filter { $0.offset % 8 == 0 }.map(\.element)
        let everything = try XCTUnwrap(LottieColorValue(keyPath: "**", red: 0.1, green: 0.5, blue: 0.9))
        var changed = [Int](repeating: 0, count: settings.count)
        for url in samples {
            let json = try LottieTestAssets.gunzip(url)
            let plain = try XCTUnwrap(LocalLottie(json: json), url.lastPathComponent)
            let middle = (plain.lottieTiming.start + plain.lottieTiming.end) / 2
            let original = try XCTUnwrap(plain.renderedFrame(middle, width: 48, height: 48, bytesPerRow: 192), url.lastPathComponent)
            for (index, options) in settings.enumerated() {
                let animation = try XCTUnwrap(LocalLottie(json: json, options: options), "\(url.lastPathComponent) \(index)")
                let frame = try XCTUnwrap(animation.renderedFrame(middle, width: 48, height: 48, bytesPerRow: 192), "\(url.lastPathComponent) \(index)")
                XCTAssertEqual(drawnPixels(frame), drawnPixels(original), "\(url.lastPathComponent) \(index)")
                if frame != original { changed[index] += 1 }
                animation.setColor(everything)
                XCTAssertNotNil(animation.renderedFrame(middle, width: 48, height: 48, bytesPerRow: 192), "\(url.lastPathComponent) \(index)")
            }
        }
        XCTAssertGreaterThan(changed[0], samples.count / 2)
        let toned = #"{"v":"5","fr":30,"ip":0,"op":10,"w":64,"h":64,"layers":[{"ty":4,"nm":"a","ip":0,"op":10,"st":0,"ks":{},"shapes":[{"ty":"gr","it":[{"ty":"rc","p":{"a":0,"k":[32,32]},"s":{"a":0,"k":[64,64]},"r":{"a":0,"k":0}},{"ty":"fl","nm":"f","c":{"a":0,"k":[1,0.8196,0.251,1]},"o":{"a":0,"k":100}},{"ty":"tr"}]}]}]}"#
        for (tone, expected): (Int32?, [UInt8]) in [(nil, [64, 208, 255, 255]), (4, [48, 59, 87, 255])] {
            let animation = try XCTUnwrap(LocalLottie(json: toned, options: LottieRenderOptions(fitzModifier: tone)))
            XCTAssertEqual(animation.renderedFrame(0, width: 64, height: 64, bytesPerRow: 256).map { Array($0[(32 * 64 + 32) * 4 ..< (32 * 64 + 32) * 4 + 4]) }, expected)
        }
    }
}
