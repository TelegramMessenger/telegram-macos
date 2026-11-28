import CoreGraphics
import ImageIO
import Metal
import XCTest
@testable import HarnessCore

final class DotScopeRenderTests: XCTestCase {
    func macbook() -> HUDScreen {
        HUDScreen(
            frame: CGRect(x: 0, y: 0, width: 1512, height: 982),
            visible: CGRect(x: 0, y: 0, width: 1512, height: 950),
            safeTop: 32,
            auxLeft: 663.5,
            auxRight: 663.5,
            bar: 24
        )
    }

    func schedule(_ model: inout DictationIndicatorModel) -> [DotFrame] {
        var events: [(Double, DictationIndicatorEvent)] = [
            (0, .started),
            (3.0, .submitted(job: 1)),
            (3.6, .processing(job: 1)),
            (4.4, .jobCompleted(job: 1))
        ]
        return (0..<330).map { n in
            let t = Float(n) / 60
            let now = Double(t)
            while let first = events.first, Float(first.0) <= t {
                model.handle(first.1, now: now, reduceMotion: false)
                events.removeFirst()
            }
            if t < 3 {
                let rms = pow(10, DotScopeLevel.demoLoudness(t) / 20)
                model.handle(.meter(average: rms, peak: min(rms * 3, 1)), now: now, reduceMotion: false)
            }
            return model.step(now: now, dt: 1.0 / 60.0, reduceMotion: false)
        }
    }

    func testUniformLayoutMatchesTheShader() {
        var tuning = DotScopeTuning()
        tuning.spacing = 2.5
        let pose = DotScopePose(width: 100, height: 26, opacity: 0.5, scale: 1, softness: 0, cool: 0.25, fail: 0, glow: 0.7, grid: 1, live: 0.75, reveal: 1)
        let frame = DotFrame(pose: pose, tuning: tuning, columns: 43, rows: 9, dots: [])
        let island = HUDIsland(notch: SIMD2<Float>(185, 32), width: 241, top: -64)
        let uniforms = DotScopeUniforms(frame: frame, layout: HUDLayout(center: SIMD2<Float>(3, -4), fit: 1, island: island), resolution: SIMD2<Float>(640, 256), backingScale: 2, dark: false)
        XCTAssertEqual(uniforms.floats.count * MemoryLayout<Float>.stride, DotScopeUniforms.byteCount)
        XCTAssertEqual(Array(uniforms.floats[0..<4]), [640, 256, 2, 100])
        XCTAssertEqual(uniforms.floats[8], 2.5)
        XCTAssertEqual(uniforms.floats[60 / 4], 1)
        XCTAssertEqual(uniforms.floats[64 / 4 + 3], 1)
        XCTAssertEqual(uniforms.floats[128 / 4 + 3], 0)
        XCTAssertEqual(Array(uniforms.floats[(144 / 4)..<(144 / 4 + 4)]), [3, -4, 1, 1])
        XCTAssertEqual(Array(uniforms.floats[(160 / 4)..<(160 / 4 + 4)]), [92.5, 72, -64, 18])
        XCTAssertEqual(uniforms.floats[176 / 4], 11)
        XCTAssertEqual(DotScopeUniforms.packedDots([SIMD2<UInt16>(1, 2)]), [0x0002_0001])
        let flat = DotScopeUniforms(frame: frame, layout: HUDLayout(center: SIMD2<Float>(-140, 0), anchorLeft: true, fit: 0.5), resolution: SIMD2<Float>(640, 256), backingScale: 2, dark: false)
        XCTAssertEqual(flat.floats[144 / 4], -115)
        XCTAssertEqual(flat.floats[176 / 4], 13)
        XCTAssertEqual(flat.floats[60 / 4], 0)
    }

    func testTheWindowFitsTheLargestPlate() {
        let largest = { (key: String) in DotScopeKnob.all.first { $0.key == key }!.max }
        XCTAssertLessThanOrEqual(max(largest("dot-width"), largest("dot-processing-width")) + 24, Float(HUDContent.window.width))
        XCTAssertLessThanOrEqual(largest("dot-height") / 2 + 19, Float(HUDContent.window.height) / 2)
    }

    func testOffscreenReplayOfADictation() throws {
        guard let device = MTLCreateSystemDefaultDevice() else {
            throw XCTSkip("no Metal device")
        }
        let renderer = try DotScopeRenderer(device: device)
        let tuning = DotScopeTuning()
        let screen = macbook()
        let window = HUDContent.window
        let content = HUDContent(window: window, plate: CGSize(width: window.width - 24, height: CGFloat(DotScopeTuning.plateHeight)), islandSpread: Double(tuning.islandSpread))
        let placed = HUDPlacement.place(tuning.placement, screen: screen, content: content, bottom: false)
        var model = DictationIndicatorModel(tuning: tuning, now: 0)
        model.setIsland(placed.layout.island)
        let frames = schedule(&model)
        let size = screen.drawableSize(window: window)
        let width = Int(size.width)
        let height = Int(size.height)
        let texture = try XCTUnwrap(renderer.makeTexture(width: width, height: height))
        let environment = ProcessInfo.processInfo.environment["DOT_SCOPE_FRAMES"]
        let out = URL(fileURLWithPath: environment ?? NSTemporaryDirectory()).appendingPathComponent(environment == nil ? "dot-scope-frames" : "")
        try FileManager.default.createDirectory(at: out, withIntermediateDirectories: true)
        print("Dot scope frames: \(out.path)")
        let drop = Float(Double(screen.frame.origin.y + screen.frame.size.height) - Double(placed.topLeft.y))
        var coverage: [Int: Double] = [:]
        for (n, frame) in frames.enumerated() {
            let uniforms = DotScopeUniforms(frame: frame, layout: placed.layout, resolution: SIMD2<Float>(Float(width), Float(height)), backingScale: Float(screen.backingScale), dark: true)
            let bgra = try renderer.renderBGRA(uniforms, dots: frame.dots, into: texture)
            if [90, 200, 329].contains(n) {
                coverage[n] = stride(from: 3, to: bgra.count, by: 4).reduce(0) { $0 + Double(bgra[$1]) / 255 }
            }
            if n % 30 == 0 || n == frames.count - 1 {
                try writeOverDesktop(bgra, width: width, height: height, scale: Float(screen.backingScale), drop: drop, bar: Float(screen.barHeight), notch: screen.notch, to: out.appendingPathComponent(String(format: "%04d.png", n)))
            }
        }
        XCTAssertGreaterThan(coverage[90] ?? 0, 2000)
        XCTAssertGreaterThan(coverage[200] ?? 0, 1000)
        XCTAssertLessThan(coverage[329] ?? .infinity, (coverage[90] ?? 0) * 0.05)
        XCTAssertFalse(model.active)
    }

    func writeOverDesktop(_ bgra: [UInt8], width: Int, height: Int, scale: Float, drop: Float, bar: Float, notch: HUDNotch?, to url: URL) throws {
        let desktop: [Float] = [0.11, 0.11, 0.13]
        let menuBar: [Float] = [0.2, 0.2, 0.22]
        var rgba = [UInt8](repeating: 255, count: width * height * 4)
        for y in 0..<height {
            for x in 0..<width {
                let px = (Float(x) + 0.5) / scale - Float(width) / scale / 2
                let py = (Float(y) + 0.5) / scale + drop
                var under = py < bar ? menuBar : desktop
                if let notch {
                    let radius: Float = 8
                    let w = Float(notch.width)
                    let h = Float(notch.height)
                    let dx = max(abs(px) - (w / 2 - radius), 0)
                    let dy = max(py - (h - radius), 0)
                    if abs(px) <= w / 2 && py <= h && (dx * dx + dy * dy).squareRoot() <= radius {
                        under = [0, 0, 0]
                    }
                }
                let i = (y * width + x) * 4
                let a = Float(bgra[i + 3]) / 255
                let source = [bgra[i + 2], bgra[i + 1], bgra[i]]
                for c in 0..<3 {
                    let v = Float(source[c]) / 255 + under[c] * (1 - a)
                    rgba[i + c] = UInt8(max(min((v * 255).rounded(), 255), 0))
                }
            }
        }
        let space = CGColorSpace(name: CGColorSpace.sRGB)!
        let context = try XCTUnwrap(CGContext(data: &rgba, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width * 4, space: space, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue))
        let image = try XCTUnwrap(context.makeImage())
        let destination = try XCTUnwrap(CGImageDestinationCreateWithURL(url as CFURL, "public.png" as CFString, 1, nil))
        CGImageDestinationAddImage(destination, image, nil)
        XCTAssertTrue(CGImageDestinationFinalize(destination))
    }
}
