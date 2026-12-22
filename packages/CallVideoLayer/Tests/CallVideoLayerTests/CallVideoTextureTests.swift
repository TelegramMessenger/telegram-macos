import XCTest
@testable import CallVideoLayer

final class CallVideoTextureTests: XCTestCase {
    private final class Token {
        var onRelease: (() -> Void)?
        deinit { onRelease?() }
    }
    private typealias Output = CallVideoOutput<Int, Token>

    func testOversizedSoftwareFrameDoesNotCopyPlanes() throws {
        let frame = try XCTUnwrap(CallVideoFrame(pixelLayout: .biPlanar(y: .init(width: 8192, height: 4096), uv: .init(width: 4096, height: 2048))))
        XCTAssertNil(Output.presentation(for: frame, hardware: { nil }, pixels: {
            XCTFail("Copied planes for an unsupported software frame")
            return nil
        }))
        let output = Output.presentation(for: frame, hardware: {
            Output.textures(for: frame) { _, _, index in (Token(), index) }
        }, pixels: { nil })
        XCTAssertEqual(output?.references.count, 2)
    }

    func testFailedChromaUsesSoftwareUntilTexturesRecover() throws {
        let frame = try XCTUnwrap(CallVideoFrame(pixelLayout: .biPlanar(y: .init(width: 2, height: 1), uv: .init(width: 1, height: 1)), rotationAngle: .pi / 2))
        var conversions = 0
        weak var luma: Token?
        func output(fail: Bool) -> (layout: Output.TextureLayout, references: [Token])? {
            Output.presentation(for: frame, hardware: {
                Output.textures(for: frame) { _, channel, index in
                    if channel == .chroma && fail { return nil }
                    let token = Token()
                    if channel == .luma { luma = token }
                    return (token, index)
                }
            }, pixels: {
                conversions += 1
                return .i420(y: [0, 255], strideY: 2, u: [128], strideU: 1, v: [128], strideV: 1)
            })
        }
        let fallback = try XCTUnwrap(output(fail: true))
        guard case let .software(image) = fallback.layout else { return XCTFail() }
        XCTAssertNil(luma)
        XCTAssertTrue(fallback.references.isEmpty)
        XCTAssertEqual(image.width, 1)
        XCTAssertEqual(image.height, 2)
        XCTAssertEqual(image.pixels?.premultipliedRGBA.count, 8)
        let recovered = try XCTUnwrap(output(fail: false))
        guard case .biPlanar = recovered.layout else { return XCTFail() }
        XCTAssertEqual(recovered.references.count, 2)
        XCTAssertEqual(conversions, 1)
        XCTAssertNil(Output.presentation(for: frame, hardware: { nil }, pixels: { nil }))
    }

    func testPackedPlane() throws {
        let plane = CallVideoFrame.Plane(width: 11, height: 7)
        let frame = try XCTUnwrap(CallVideoFrame(pixelLayout: .bgra(plane)))
        let textures = try XCTUnwrap(Output.textures(for: frame) { size, channel, index in
            XCTAssertEqual(size, plane)
            XCTAssertEqual(channel, .color)
            XCTAssertEqual(index, 0)
            return (Token(), 9)
        })
        guard case let .bgra(color) = textures.layout else { return XCTFail() }
        XCTAssertEqual(color.bgra, 9)
        XCTAssertEqual(textures.references.count, 1)
    }

    func testOddPlanesKeepBothReferencesUntilRelease() throws {
        let y = CallVideoFrame.Plane(width: 11, height: 7)
        let uv = CallVideoFrame.Plane(width: 6, height: 4)
        let frame = try XCTUnwrap(CallVideoFrame(pixelLayout: .biPlanar(y: y, uv: uv)))
        weak var first: Token?
        weak var second: Token?
        weak var owner: Output.DataBuffer?
        var output: Output?
        do {
            let textures = try XCTUnwrap(Output.textures(for: frame) { size, channel, index in
                let token = Token()
                if index == 0 { first = token } else { second = token }
                XCTAssertEqual(channel, index == 0 ? .luma : .chroma)
                XCTAssertEqual(size, index == 0 ? y : uv)
                return (token, index)
            })
            let buffer = Output.DataBuffer()
            owner = buffer
            for token in textures.references {
                token.onRelease = { XCTAssertNotNil(owner) }
            }
            output = Output(frame: frame, textureLayout: textures.layout, dataBuffer: buffer, textureReferences: textures.references)
        }
        guard case let .biPlanar(pair)? = output?.textureLayout else { return XCTFail() }
        XCTAssertEqual(pair.y, 0)
        XCTAssertEqual(pair.uv, 1)
        XCTAssertNotNil(first)
        XCTAssertNotNil(second)
        output = nil
        XCTAssertNil(first)
        XCTAssertNil(second)
        XCTAssertNil(owner)
    }

    func testChromaFailureReleasesLuma() throws {
        let frame = try XCTUnwrap(CallVideoFrame(pixelLayout: .biPlanar(y: .init(width: 8, height: 6), uv: .init(width: 4, height: 3))))
        weak var first: Token?
        var indices: [Int] = []
        let result = Output.textures(for: frame) { _, _, index in
            indices.append(index)
            guard index == 0 else { return nil }
            let token = Token()
            first = token
            return (token, index)
        }
        XCTAssertNil(result)
        XCTAssertEqual(indices, [0, 1])
        XCTAssertNil(first)
    }
}
