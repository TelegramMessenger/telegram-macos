import BoundedInflateNative
import Foundation
import LottieRenderCore
import LottieRenderHelper
import LottieRenderPortable
import TLottie
import XCTest

final class PortableLottieAnimationTests: XCTestCase {
    private func bundled() -> [URL] {
        ["Resources", "Telegram-Mac/Assets.xcassets", "packages"].flatMap { folder -> [URL] in
            let files = FileManager.default.enumerator(at: LottieTestAssets.root.appendingPathComponent(folder), includingPropertiesForKeys: nil)
            return (files?.compactMap { $0 as? URL } ?? []).filter { $0.pathExtension == "tgs" && !$0.path.contains("/.build/") }
        }.sorted { $0.path < $1.path }
    }

    private func compare(_ json: String, _ name: String, colors: [LottieColorValue], frames: Int = 3, sizes: [(Int32, Int32, Int32)]) throws {
        let mac = try XCTUnwrap(TLottieBridge(json: json), name), portable = try XCTUnwrap(PortableLottieAnimation(json: json), name)
        let timing = portable.lottieTiming
        XCTAssertEqual([timing.start, timing.end, timing.fps], [mac.startFrame(), mac.endFrame(), mac.fps()], name)
        for color in colors {
            mac.setColor(red: color.red, green: color.green, blue: color.blue, forKeyPath: color.keyPath)
            portable.setColor(color)
        }
        for index in [timing.start, (timing.start + timing.end) / 2, timing.end - 1].prefix(frames) {
            for (width, height, row) in sizes {
                XCTAssertEqual(portable.renderedFrame(index, width: width, height: height, bytesPerRow: row),
                               mac.frameData(index: index, width: width, height: height, bytesPerRow: row), "\(name) \(index) \(width)x\(height)")
            }
        }
    }

    func testBundledAnimationsHaveTheFramesOfTheMacRenderer() throws {
        let everything = try XCTUnwrap(LottieColorValue(keyPath: "**", red: 0.3, green: 0.8, blue: 0.4))
        let animations = bundled()
        XCTAssertGreaterThan(animations.count, 300)
        for url in animations {
            let data = try XCTUnwrap(NativeBoundedInflate.decompress(try Data(contentsOf: url), format: .gzip, maximumOutputSize: 8 << 20))
            let json = String(decoding: data, as: UTF8.self)
            try compare(json, url.lastPathComponent, colors: [], sizes: [(48, 48, 192), (33, 61, 160)])
            try compare(json, url.lastPathComponent, colors: [everything], frames: 2, sizes: [(48, 48, 192)])
        }
    }

    func testKeyPathsSelectTheSameShapesAsOnTheMac() throws {
        let shape = { (name: String, kind: String, x: Int) in
            #"{"ty":"gr","nm":"\#(name)","it":[{"ty":"rc","p":{"a":0,"k":[\#(x),8]},"s":{"a":0,"k":[6,12]},"r":{"a":0,"k":0}},{"ty":"\#(kind)","nm":"Fill","c":{"a":0,"k":[0,0,0,1]},"w":{"a":0,"k":2},"o":{"a":0,"k":100}},{"ty":"tr"}]}"#
        }
        let layer = { (name: String, shapes: [String], y: Int) in
            #"{"ty":4,"nm":"\#(name)","ip":0,"op":10,"st":0,"ks":{"p":{"a":0,"k":[0,\#(y),0]}},"shapes":[\#(shapes.joined(separator: ","))]}"#
        }
        let shapes = [shape("one", "fl", 8), shape("two", "st", 24), shape("__", "fl", 40), shape("é", "fl", 56)]
        let nested = #"{"ty":0,"nm":"inner","refId":"7","w":64,"h":64,"ip":0,"op":10,"st":0,"ks":{}}"#
        let json = #"{"v":"5","fr":30,"ip":0,"op":10,"w":64,"h":64,"assets":[{"id":"7","layers":[\#(layer("a", shapes, 32))]},{"id":"b","layers":[\#(nested)]}],"#
            + #""layers":[\#(layer("a", shapes, 0)),\#(layer("__", shapes, 16)),\#(nested),{"ty":0,"nm":"outer","refId":"b","w":64,"h":64,"ip":0,"op":10,"st":0,"ks":{"p":{"a":0,"k":[0,16,0]}}}]}"#
        let keys = ["a", "one", "Fill", "*", "**", "__", "inner", "outer", "é", "e\u{301}", ""]
        let red = { (path: String) in LottieColorValue(keyPath: path, red: 1, green: 0, blue: 0) }
        let blue = try XCTUnwrap(LottieColorValue(keyPath: "**.Fill", red: 0, green: 0, blue: 1))
        var paths = keys
        for first in keys {
            for second in keys {
                paths.append("\(first).\(second)")
                for third in keys { paths += ["\(first).\(second).\(third)", "\(first).\(second).\(third).**"] }
            }
        }
        for path in paths where !path.isEmpty {
            try compare(json, path, colors: [blue, try XCTUnwrap(red(path))], frames: 1, sizes: [(64, 64, 256)])
        }
    }

    func testUnusualJSONIsRecoloredAsOnTheMac() throws {
        let rectangle = #"{"ty":"rc","p":{"a":0,"k":[32,32]},"s":{"a":0,"k":[64,64]},"r":{"a":0,"k":0}}"#
        let red = try XCTUnwrap(LottieColorValue(keyPath: #"q"\]},.one"#, red: 1, green: 1e-5, blue: 0))
        for fill in [#"{"ty":"fl","nm":"one","c":{"a":0,"k":[0,0,1,1]},"o":{"a":0,"k":100}}"#, #"{ "nm" : "\u006fne" , "c" : {"a":0,"k":[0,0,1,1]} , "ty" : "fl", "o":{"a":0,"k":100} }"#] {
            let json = "\n{ \"v\":\"5\",\"fr\":30,\"ip\":0,\"op\":10,\"w\":64,\"h\":64, \"layers\" : [ "
                + #"{"ty":4,"nm":"q\"\\]},","ip":0,"op":10,"st":0,"ks":{},"shapes":[\#(rectangle), \#(fill)]}, {"ty":3,"nm":"[{","ip":0,"op":10,"st":0,"ks":{}} ] }"#
            try compare(json, fill, colors: [red], frames: 1, sizes: [(64, 64, 256)])
            let animation = try XCTUnwrap(PortableLottieAnimation(json: json))
            animation.setColor(red)
            XCTAssertEqual(animation.renderedFrame(0, width: 64, height: 64, bytesPerRow: 256).map { Array($0.prefix(4)) }, [0, 0, 255, 255])
        }
    }

    func testFillColorsAndSkinTonesHaveTheBytesOfTheMacRenderer() throws {
        let everything = try XCTUnwrap(LottieColorValue(keyPath: "**", red: 0.1, green: 0.5, blue: 0.9))
        let settings = [LottieRenderOptions(color: [0, 0, 1])] + (0 ... 4).map { LottieRenderOptions(fitzModifier: $0) }
        let samples = bundled().enumerated().filter { $0.offset % 8 == 0 }.map(\.element)
        for (index, options) in settings.enumerated() {
            for url in samples {
                let json = try XCTUnwrap(prepareLottieInput(try Data(contentsOf: url), options: options) {
                    NativeBoundedInflate.decompress($0, format: .gzip, maximumOutputSize: $1)
                })
                try compare(json, "\(url.lastPathComponent) \(index)", colors: [], frames: 2, sizes: [(48, 48, 192)])
                try compare(json, "\(url.lastPathComponent) \(index)", colors: [everything], frames: 1, sizes: [(48, 48, 192)])
            }
        }
    }
}
