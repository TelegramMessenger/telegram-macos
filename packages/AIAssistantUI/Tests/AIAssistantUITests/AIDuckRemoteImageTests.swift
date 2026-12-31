import Foundation
import LoomApp; import LoomCore
import XCTest
@testable import AIAssistantUI

final class AIDuckRemoteImageTests: AIDuckRemoteTestCase {
    func testColorSpacesMapToWhatDictatorBuilds() {
        XCTAssertEqual(AIDuckRemote.wireSpace(nil), .sRGB)
        XCTAssertEqual(AIDuckRemote.wireSpace(LoomColorSpace(name: LoomColorSpace.sRGB)), .sRGB)
        XCTAssertEqual(AIDuckRemote.wireSpace(LoomColorSpace(name: LoomColorSpace.displayP3)), .displayP3)
        XCTAssertEqual(AIDuckRemote.wireSpace(LoomColorSpace(name: LoomColorSpace.genericRGBLinear)), .sRGB)
        XCTAssertEqual(AIDuckRemote.wireSpace(LoomColorSpace(name: LoomColorSpace.extendedSRGB)), .sRGB)
        XCTAssertEqual(AIDuckRemote.wireSpace(LoomColorSpace(name: LoomColorSpace.adobeRGB1998)), .sRGB)
    }

    private func bytes(_ image: LoomPixelImage) -> [UInt8] {
        return (image.dataProvider?.data).map { Array($0 as Data) } ?? []
    }

    func testFramesAreConvertedToTheWindowSpaceOffMain() throws {
        let server = startServer()
        defer { server.stop() }
        let (remote, frames) = makeRemote(path: server.path)
        let adobe = try XCTUnwrap(LoomColorSpace(name: LoomColorSpace.adobeRGB1998))
        let configuration = AIDuckRemote.Configuration(width: 4, height: 4, colorSpace: adobe)
        XCTAssertEqual(configuration.space, .sRGB)
        for sample in [200.0, 120, 77] {
            remote.request(request(sample), configuration: configuration)
            XCTAssertTrue(frames.wait(for: frames.all.count + 1))
        }
        let image = try XCTUnwrap(frames.all.last?.image)
        XCTAssertEqual(image.colorSpace?.name, LoomColorSpace.adobeRGB1998)
        let converted = bytes(image)
        for pixel in (0 ..< 16).map({ $0 / 4 * image.bytesPerRow / 4 + $0 % 4 }) {
            XCTAssertEqual(Array(converted[pixel * 4 ..< pixel * 4 + 2]), [0, 0])
            XCTAssertEqual(Double(converted[pixel * 4 + 2]), 171, accuracy: 2)
            XCTAssertEqual(converted[pixel * 4 + 3], 255)
        }
        let wide = try XCTUnwrap(LoomColorSpace(name: LoomColorSpace.genericRGBLinear))
        remote.request(request(30), configuration: AIDuckRemote.Configuration(width: 4, height: 4, colorSpace: wide))
        XCTAssertTrue(frames.wait(for: 4))
        XCTAssertEqual(frames.all.last?.image?.colorSpace?.name, LoomColorSpace.genericRGBLinear)
        XCTAssertEqual(remote.state.connects, 1)
    }

    func testFramesAlreadyInTheWindowSpaceAreNotConverted() throws {
        let server = startServer()
        defer { server.stop() }
        let (remote, frames) = makeRemote(path: server.path)
        remote.request(request(90), configuration: AIDuckRemote.Configuration(width: 4, height: 4, colorSpace: LoomColorSpace(name: LoomColorSpace.sRGB)))
        XCTAssertTrue(frames.wait(for: 1))
        let image = try XCTUnwrap(frames.all.last?.image)
        XCTAssertEqual(image.colorSpace?.name, LoomColorSpace.sRGB)
        XCTAssertEqual(bytes(image), [UInt8](repeating: 90, count: 64))
    }
}
