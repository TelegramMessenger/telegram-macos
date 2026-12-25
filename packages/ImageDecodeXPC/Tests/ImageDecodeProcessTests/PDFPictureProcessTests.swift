import Foundation
import ImageDecodeXPC
import IsolatedProcess
import IsolatedServiceChecks
import PlatformServices
import XCTest

final class PDFPictureProcessTests: XCTestCase {
    #if os(Windows)
    private static let programs = try! IsolatedHelperFolder.make([IsolatedHelper.imageDecode.name: IsolatedHelper.imageDecode.name])

    override class func tearDown() { IsolatedHelperFolder.remove(programs) }
    #else
    private static let programs = URL(fileURLWithPath: CommandLine.arguments[0]).deletingLastPathComponent()
    #endif

    private let backend = CountingBackend(programs: PDFPictureProcessTests.programs)
    private var earlier: Set<HelperProcesses.ID> = []

    override func setUp() { earlier = Set(running()) }

    private func makeClient(_ backend: IsolatedBackend? = nil) -> ImageDecodeClient {
        let service = Platform.headless(isolatedHelpers: backend ?? self.backend).isolatedService(.imageDecode)
        return ImageDecodeClient(cachesResults: false) { service }
    }

    private func decode(_ client: ImageDecodeClient, _ data: Data, _ options: ImageDecodeOptions = ImageDecodeOptions()) -> ImageDecodeOutcome {
        let done = expectation(description: "answer")
        var outcome = ImageDecodeOutcome.unavailable
        let task = client.decodeWithStatus(data, options: options, timeout: 10) {
            outcome = $0
            done.fulfill()
        }
        wait(for: [done], timeout: 30)
        return withExtendedLifetime(task) { outcome }
    }

    private func pixel(_ raster: PlatformImage, _ x: Int, _ y: Int) throws -> [UInt8] {
        let pixels = try XCTUnwrap(raster.pixels).premultipliedRGBA
        let index = pixels.startIndex + (y * raster.width + x) * 4
        return Array(pixels[index ..< index + 4])
    }

    private func assertColor(_ actual: [UInt8], equals expected: [UInt8], tolerance: Int = 3, _ message: String = "", file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertEqual(actual.count, 4, message, file: file, line: line)
        guard actual.count == 4 else { return }
        for channel in 0 ..< 4 {
            XCTAssertLessThanOrEqual(abs(Int(actual[channel]) - Int(expected[channel])), tolerance, "\(message) channel \(channel): \(actual) vs \(expected)", file: file, line: line)
        }
    }

    private func running() -> [HelperProcesses.ID] {
        HelperProcesses.running(IsolatedHelper.imageDecode.name).filter { !earlier.contains($0) }
    }

    private func makePDF(pages: [(width: Int, height: Int, rgb: String)], encrypted: Bool = false) -> Data {
        var body = Data("%PDF-1.4\n".utf8)
        var offsets = [0]
        func appendObject(_ content: String) {
            offsets.append(body.count)
            body.append(Data("\(offsets.count - 1) 0 obj\n\(content)\nendobj\n".utf8))
        }
        let kids = (0 ..< pages.count).map { "\(3 + $0 * 2) 0 R" }.joined(separator: " ")
        appendObject("<< /Type /Catalog /Pages 2 0 R >>")
        appendObject("<< /Type /Pages /Kids [\(kids)] /Count \(pages.count) >>")
        for (index, page) in pages.enumerated() {
            let stream = "\(page.rgb) rg 0 0 \(page.width) \(page.height) re f"
            let contentNumber = 4 + index * 2
            appendObject("<< /Type /Page /Parent 2 0 R /MediaBox [0 0 \(page.width) \(page.height)] /Contents \(contentNumber) 0 R >>")
            appendObject("<< /Length \(stream.utf8.count) >>\nstream\n\(stream)\nendstream")
        }
        let encryptClause: String
        if encrypted {
            let encryptNumber = offsets.count
            let padding = String(repeating: "0", count: 32)
            appendObject("<< /Filter /Standard /V 1 /R 2 /O (\(padding)) /U (\(padding)) /P -4 >>")
            encryptClause = " /Encrypt \(encryptNumber) 0 R"
        } else {
            encryptClause = ""
        }
        let xrefOffset = body.count
        body.append(Data("xref\n0 \(offsets.count)\n0000000000 65535 f \n".utf8))
        for offset in offsets.dropFirst() {
            body.append(Data(String(format: "%010d 00000 n \n", offset).utf8))
        }
        body.append(Data("trailer\n<< /Size \(offsets.count) /Root 1 0 R\(encryptClause) >>\nstartxref\n\(xrefOffset)\n%%EOF\n".utf8))
        return body
    }

    private func storedFlate(_ data: Data) -> Data {
        let bytes = Array(data)
        var result: [UInt8] = [0x78, 0x01]
        var first: UInt32 = 1
        var second: UInt32 = 0
        var offset = 0
        repeat {
            let count = min(65535, bytes.count - offset)
            result += [offset + count == bytes.count ? 1 : 0, UInt8(count & 255), UInt8(count >> 8), UInt8(~count & 255), UInt8((~count >> 8) & 255)]
            result += bytes[offset ..< offset + count]
            offset += count
        } while offset < bytes.count
        for byte in bytes {
            first = (first + UInt32(byte)) % 65521
            second = (second + first) % 65521
        }
        return Data(result + [second >> 8, second, first >> 8, first].map { UInt8(truncatingIfNeeded: $0) })
    }

    private func zeroBombFlate(repeats: Int) -> Data {
        var bytes: [UInt8] = [0x78, 0x9c]
        var buffer: UInt32 = 0
        var bitCount = 0
        func write(_ value: UInt32, bits: Int) {
            buffer |= value << bitCount
            bitCount += bits
            while bitCount >= 8 {
                bytes.append(UInt8(truncatingIfNeeded: buffer))
                buffer >>= 8
                bitCount -= 8
            }
        }
        write(0b011, bits: 3)
        write(0x0c, bits: 8)
        for _ in 0 ..< repeats {
            write(0xa3, bits: 8)
            write(0, bits: 5)
        }
        write(0, bits: 7)
        if bitCount > 0 { bytes.append(UInt8(truncatingIfNeeded: buffer)) }
        let total = UInt32(repeats * 258 + 1)
        let checksum = ((total % 65521) << 16) | 1
        bytes += [checksum >> 24, checksum >> 16, checksum >> 8, checksum].map { UInt8(truncatingIfNeeded: $0) }
        return Data(bytes)
    }

    private func objectStreamPDF(objectStream: Data, dictionary: String = "/Filter /FlateDecode") -> Data {
        let content = "1 0 0 rg 0 0 40 20 re f"
        let objects: [Data?] = [
            Data("<< /Type /Catalog /Pages 2 0 R >>".utf8),
            Data("<< /Type /Pages /Kids [3 0 R] /Count 1 >>".utf8),
            nil,
            Data("<< /Type /ObjStm /N 1 /First 4 \(dictionary) /Length \(objectStream.count) >>\nstream\n".utf8) + objectStream + Data("\nendstream".utf8),
            Data("<< /Length \(content.utf8.count) >>\nstream\n\(content)\nendstream".utf8)
        ]
        var data = Data("%PDF-1.5\n".utf8)
        var entries: [[Int]] = [[0, 0, 0]]
        for (index, object) in objects.enumerated() {
            entries.append(object == nil ? [2, 4, 0] : [1, data.count, 0])
            if let object {
                data.append(Data("\(index + 1) 0 obj\n".utf8) + object + Data("\nendobj\n".utf8))
            }
        }
        let start = data.count
        entries.append([1, start, 0])
        let table = Data(entries.flatMap { [$0[0], $0[1] >> 24, $0[1] >> 16, $0[1] >> 8, $0[1], $0[2]].map { UInt8(truncatingIfNeeded: $0) } })
        let packedTable = storedFlate(table)
        data.append(Data("\(entries.count - 1) 0 obj\n<< /Type /XRef /W [1 4 1] /Size \(entries.count) /Root 1 0 R /Filter /FlateDecode /Length \(packedTable.count) >>\nstream\n".utf8))
        data.append(packedTable)
        data.append(Data("\nendstream\nendobj\nstartxref\n\(start)\n%%EOF\n".utf8))
        return data
    }

    #if os(Windows)
    func testWindowsPDFPagesProbeScalingAndColorSpace() throws {
        let client = makeClient()
        let single = makePDF(pages: [(40, 20, "1 0 0")])
        let twoPage = makePDF(pages: [(40, 20, "1 0 0"), (60, 30, "0 0 1")])
        let red: [UInt8] = [255, 0, 0, 255]
        let blue: [UInt8] = [0, 0, 255, 255]

        let singleResult = try XCTUnwrap(decode(client, single).result)
        XCTAssertEqual(singleResult.typeIdentifier, "com.adobe.pdf")
        XCTAssertEqual(singleResult.frameCount, 1)
        XCTAssertEqual(singleResult.orientation, 1)
        XCTAssertEqual(singleResult.originalSize, CGSize(width: 40, height: 20))
        let singleRaster = try XCTUnwrap(singleResult.raster)
        XCTAssertEqual([singleRaster.width, singleRaster.height], [40, 20])
        assertColor(try pixel(singleRaster, 20, 10), equals: red)

        let probe0 = try XCTUnwrap(decode(client, twoPage, ImageDecodeOptions(probeOnly: true)).result)
        XCTAssertNil(probe0.raster)
        XCTAssertEqual(probe0.typeIdentifier, "com.adobe.pdf")
        XCTAssertEqual(probe0.frameCount, 2)
        XCTAssertEqual(probe0.orientation, 1)
        XCTAssertEqual(probe0.originalSize, CGSize(width: 40, height: 20))
        XCTAssertEqual(["PixelWidth", "PixelHeight"].map { (probe0.properties[$0] as? NSNumber)?.intValue }, [40, 20])

        let probe1 = try XCTUnwrap(decode(client, twoPage, ImageDecodeOptions(frameIndex: 1, probeOnly: true)).result)
        XCTAssertNil(probe1.raster)
        XCTAssertEqual(probe1.frameCount, 2)
        XCTAssertEqual(probe1.originalSize, CGSize(width: 60, height: 30))

        let page0 = try XCTUnwrap(decode(client, twoPage, ImageDecodeOptions(frameIndex: 0)).result?.raster)
        XCTAssertEqual([page0.width, page0.height], [40, 20])
        assertColor(try pixel(page0, 20, 10), equals: red)

        let page1 = try XCTUnwrap(decode(client, twoPage, ImageDecodeOptions(frameIndex: 1)).result?.raster)
        XCTAssertEqual([page1.width, page1.height], [60, 30])
        assertColor(try pixel(page1, 30, 15), equals: blue)

        let scaled = try XCTUnwrap(decode(client, twoPage, ImageDecodeOptions(maxPixelSize: 20, frameIndex: 1)).result)
        XCTAssertEqual(scaled.originalSize, CGSize(width: 60, height: 30))
        let scaledRaster = try XCTUnwrap(scaled.raster)
        XCTAssertEqual([scaledRaster.width, scaledRaster.height], [20, 10])
        assertColor(try pixel(scaledRaster, 10, 5), equals: blue)

        var preserved = ImageDecodeOptions(maxPixelSize: 40)
        preserved.preserveSourceColorSpace = true
        let preservedRaster = try XCTUnwrap(decode(client, twoPage, preserved).result?.raster)
        XCTAssertEqual(preservedRaster.pixels?.colorSpace, PlatformColorSpace.sRGB)
        assertColor(try pixel(preservedRaster, 20, 10), equals: red)

        var p3 = ImageDecodeOptions(maxPixelSize: 40)
        p3.displayColorSpace = .displayP3
        let p3Raster = try XCTUnwrap(decode(client, twoPage, p3).result?.raster)
        XCTAssertEqual(p3Raster.pixels?.colorSpace, PlatformColorSpace.displayP3)
        assertColor(try pixel(p3Raster, 20, 10), equals: [234, 51, 35, 255])

        let done = expectation(description: "raster")
        final class Box: @unchecked Sendable { var image: PlatformImage? }
        let imported = Box()
        DispatchQueue.global().async {
            imported.image = isolatedRaster(data: single, client: client)
            done.fulfill()
        }
        wait(for: [done], timeout: 30)
        let importedImage = try XCTUnwrap(imported.image)
        XCTAssertEqual([importedImage.width, importedImage.height], [40, 20])
        assertColor(try pixel(importedImage, 20, 10), equals: red)

        let validObjStm = objectStreamPDF(objectStream: storedFlate(Data("3 0 << /Type /Page /Parent 2 0 R /MediaBox [0 0 40 20] /Contents 5 0 R >>".utf8)))
        let objStmRaster = try XCTUnwrap(decode(client, validObjStm).result?.raster)
        XCTAssertEqual([objStmRaster.width, objStmRaster.height], [40, 20])
        assertColor(try pixel(objStmRaster, 20, 10), equals: red)

        XCTAssertEqual(backend.launches, 1)
    }

    func testWindowsPDFRejectionsBombsAndRecovery() throws {
        let client = makeClient()
        let valid = makePDF(pages: [(40, 20, "1 0 0"), (60, 30, "0 0 1")])
        XCTAssertNotNil(decode(client, valid).result?.raster)

        for format in [ImageDecodeFormat.pluginPNG, .pluginJPEG, .webP] {
            XCTAssertNil(decode(client, valid, ImageDecodeOptions(maxPixelSize: 40, format: format)).result)
        }
        var gif = ImageDecodeOptions()
        gif.gifSession = true
        var webP = ImageDecodeOptions()
        webP.webPSession = true
        for options in [gif, webP] {
            XCTAssertNil(decode(client, valid, options).result)
        }

        XCTAssertNil(decode(client, valid, ImageDecodeOptions(frameIndex: 2)).result)
        XCTAssertNil(decode(client, valid, ImageDecodeOptions(frameIndex: 2, probeOnly: true)).result)

        let truncated = Data("%PDF-1.4".utf8)
        let corrupt = Data("%PDF-1.4\nnot a valid pdf body\n%%EOF\n".utf8)
        let encrypted = makePDF(pages: [(40, 20, "1 0 0")], encrypted: true)
        let bomb = objectStreamPDF(objectStream: zeroBombFlate(repeats: 12192))
        let otherFilter = objectStreamPDF(objectStream: Data([0, 1, 2, 3]), dictionary: "/Filter /DCTDecode")
        for bad in [truncated, corrupt, encrypted, bomb, otherFilter] {
            guard case .terminalFailure = decode(client, bad) else { return XCTFail("Accepted invalid PDF") }
            XCTAssertFalse(client.isPayloadPoisoned(bad))
        }

        let recovered = try XCTUnwrap(decode(client, valid, ImageDecodeOptions(frameIndex: 1)).result?.raster)
        XCTAssertEqual([recovered.width, recovered.height], [60, 30])
        assertColor(try pixel(recovered, 30, 15), equals: [0, 0, 255, 255])
        XCTAssertEqual(backend.launches, 1)
    }

    func testWindowsPDFLockdownPersistsInTheHelper() throws {
        let service = Platform.headless(isolatedHelpers: backend).isolatedService(.imageDecode)
        let client = ImageDecodeClient(cachesResults: false) { service }
        let pdf = makePDF(pages: [(40, 20, "1 0 0")])
        XCTAssertNotNil(decode(client, pdf).result?.raster)
        for options in [ImageDecodeOptions(), ImageDecodeOptions(probeOnly: true), ImageDecodeOptions(incremental: true)] {
            let request = ImageDecodeRequest(pdf, options: options, restrictsFormats: true)
            let done = expectation(description: "refused")
            service.submit(ImageDecodeOperation.decode.id, message: request.message, timeout: 6, priority: .user) {
                defer { done.fulfill() }
                guard case .failure(.rejected(.unsupportedInput)) = $0 else { return XCTFail("Expected policy rejection") }
            }
            wait(for: [done], timeout: 10)
        }
        XCTAssertNil(decode(client, pdf).result)
        XCTAssertNil(decode(client, pdf, ImageDecodeOptions(probeOnly: true)).result)
        XCTAssertNotNil(decode(client, PictureSample.png).result?.raster)
        XCTAssertEqual(backend.launches, 1)
    }
    #endif
}
