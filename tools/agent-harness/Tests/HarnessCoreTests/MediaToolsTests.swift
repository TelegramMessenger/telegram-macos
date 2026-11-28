import AppKit
import AVFoundation
import CoreImage
import XCTest
@testable import HarnessCore

final class MediaToolsTests: XCTestCase {
    static func textImage(_ lines: [String], size: NSSize = NSSize(width: 900, height: 400)) -> Data {
        let image = NSImage(size: size)
        image.lockFocus()
        NSColor.white.setFill()
        NSRect(origin: .zero, size: size).fill()
        let attributes: [NSAttributedString.Key: Any] = [.font: NSFont.systemFont(ofSize: 44, weight: .medium), .foregroundColor: NSColor.black]
        for (index, line) in lines.enumerated() {
            (line as NSString).draw(at: NSPoint(x: 40, y: size.height - 90 - CGFloat(index) * 80), withAttributes: attributes)
        }
        image.unlockFocus()
        let rep = NSBitmapImageRep(data: image.tiffRepresentation!)!
        return rep.representation(using: .png, properties: [:])!
    }

    static func qrImage(_ payload: String) -> Data {
        let filter = CIFilter(name: "CIQRCodeGenerator")!
        filter.setValue(Data(payload.utf8), forKey: "inputMessage")
        let output = filter.outputImage!.transformed(by: CGAffineTransform(scaleX: 12, y: 12))
        let padded = output.composited(over: CIImage(color: .white).cropped(to: output.extent.insetBy(dx: -60, dy: -60)))
        let context = CIContext()
        let cgImage = context.createCGImage(padded, from: padded.extent)!
        return NSBitmapImageRep(cgImage: cgImage).representation(using: .png, properties: [:])!
    }

    func offMain<T>(_ work: @escaping () throws -> T) throws -> T {
        let done = expectation(description: "off main")
        var outcome: Result<T, Error>?
        DispatchQueue.global().async {
            outcome = Result { try work() }
            done.fulfill()
        }
        wait(for: [done], timeout: 180)
        return try XCTUnwrap(outcome).get()
    }

    static func crc32(_ bytes: [UInt8]) -> UInt32 {
        var crc: UInt32 = 0xFFFF_FFFF
        for byte in bytes {
            crc ^= UInt32(byte)
            for _ in 0 ..< 8 {
                crc = crc & 1 == 1 ? (crc >> 1) ^ 0xEDB8_8320 : crc >> 1
            }
        }
        return ~crc
    }

    static func pngHeader(width: UInt32, height: UInt32) -> Data {
        func be(_ value: UInt32) -> [UInt8] {
            return [UInt8(value >> 24), UInt8((value >> 16) & 0xFF), UInt8((value >> 8) & 0xFF), UInt8(value & 0xFF)]
        }
        let ihdr: [UInt8] = Array("IHDR".utf8) + be(width) + be(height) + [8, 2, 0, 0, 0]
        let idat: [UInt8] = Array("IDAT".utf8) + [0x78, 0x9C, 0x03, 0x00, 0x00, 0x00, 0x00, 0x01]
        let iend: [UInt8] = Array("IEND".utf8)
        var bytes: [UInt8] = [0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A]
        for chunk in [ihdr, idat, iend] {
            bytes += be(UInt32(chunk.count - 4)) + chunk + be(crc32(chunk))
        }
        return Data(bytes)
    }

    func testImagesOverThePixelLimitAreNeverDecoded() throws {
        let started = Date()
        for (width, height) in [(UInt32(100_000), UInt32(100_000)), (7_000, 6_000)] {
            let crafted = MediaToolsTests.pngHeader(width: width, height: height)
            XCTAssertNil(MediaAnalyzer.image(data: crafted), "a \(width)×\(height) header is refused before any decode")
            XCTAssertNil(MediaAnalyzer.analyzeHere(data: crafted, options: MediaAnalyzer.Options()))
        }
        XCTAssertLessThan(Date().timeIntervalSince(started), 2, "nothing was decoded")
        let small = MediaToolsTests.textImage(["Hello"])
        let size = try XCTUnwrap(MediaAnalyzer.pixelSize(data: small))
        let decoded = try XCTUnwrap(MediaAnalyzer.image(data: small))
        XCTAssertEqual(decoded.image.width, size.width, "under the cap an image decodes at full size")
        XCTAssertEqual(decoded.image.height, size.height)
        XCTAssertNil(MediaAnalyzer.image(data: small, limit: size.width * size.height - 1), "one pixel over the cap is refused from the header alone")
        XCTAssertLessThanOrEqual(MediaAnalyzer.pixelLimit, 40_000_000)
        XCTAssertNil(MediaAnalyzer.image(data: Data("not an image".utf8)))
    }

    func testBriefsAreCachedByTheImageItselfNotByItsId() throws {
        let alpha = MediaToolsTests.textImage(["ALPHA 4512"])
        let bravo = MediaToolsTests.textImage(["BRAVO 7788"])
        let first = try XCTUnwrap(try offMain { MediaBriefCache.shared.brief(Upload(id: "guest", name: "image", mimeType: "image/png", data: alpha, date: Date())) })
        let second = try XCTUnwrap(try offMain { MediaBriefCache.shared.brief(Upload(id: "guest", name: "image", mimeType: "image/png", data: bravo, date: Date())) })
        XCTAssertTrue(first.contains("4512"), first)
        XCTAssertTrue(second.contains("7788"), second)
        XCTAssertFalse(second.contains("4512"), "one image's text never shows up for another with the same id")
    }

    func testReviewCardThumbnailsHonourThePixelCap() throws {
        XCTAssertNil(ReviewCard.thumbnail(MediaToolsTests.pngHeader(width: 7_000, height: 7_000), budget: 200_000), "a 7000×7000 header is refused before decoding")
        let small = MediaToolsTests.textImage(["Hello"])
        let size = try XCTUnwrap(MediaAnalyzer.pixelSize(data: small))
        XCTAssertNotNil(ReviewCard.thumbnail(small, budget: 200_000))
        XCTAssertNil(ReviewCard.thumbnail(small, budget: 200_000, limit: size.width * size.height - 1), "the same cap as every other decode")
    }

    func testCatalogHasMediaTools() {
        XCTAssertEqual(ToolCatalog.service("media")?.names, ["analyze_image", "analyze_video", "transcribe_audio", "analyze_text", "translate", "ask_on_device"])
        XCTAssertTrue(ToolCatalog.media.parallel)
        XCTAssertTrue(GuestFiles.harnessMCP.contains("def file_upload"))
        XCTAssertTrue(GuestFiles.soul(config: .default).contains("mcp__media__analyze_image"))
    }

    func testImageTextIsReadInOrder() throws {
        let result = try XCTUnwrap(MediaAnalyzer.analyze(data: MediaToolsTests.textImage(["Invoice 4821", "Total 129.50 EUR", "Привет мир"])))
        let text = try XCTUnwrap(result["text"] as? String)
        let lines = text.components(separatedBy: "\n")
        XCTAssertEqual(lines.count, 3, text)
        XCTAssertTrue(lines[0].contains("Invoice 4821"), text)
        XCTAssertTrue(lines[1].contains("129.50"), text)
        XCTAssertGreaterThanOrEqual(result["width"] as? Int ?? 0, 900)
    }

    func testQRCodeIsDecoded() throws {
        let result = try XCTUnwrap(MediaAnalyzer.analyze(data: MediaToolsTests.qrImage("https://telegram.org/?q=42")))
        let codes = try XCTUnwrap(result["barcodes"] as? [[String: Any]])
        XCTAssertEqual(codes.first?["payload"] as? String, "https://telegram.org/?q=42")
        XCTAssertEqual(codes.first?["type"] as? String, "QR")
        XCTAssertTrue(MediaAnalyzer.brief(result).contains("https://telegram.org/?q=42"))
    }

    func testHandlerAnalyzesImageDataAndBriefsUploads() throws {
        let handler = MediaToolHandler(journal: Journal(url: nil), directory: FileManager.default.temporaryDirectory.appendingPathComponent("media-tests-\(UUID().uuidString)"))
        let data = MediaToolsTests.textImage(["Hello Harness"])
        let body = try JSONSerialization.data(withJSONObject: ["image_data": [["data": data.base64EncodedString(), "name": "shot.png"]]])
        let reply = try offMain { handler.call("analyze_image", body: body) }
        let result = try XCTUnwrap(reply.body["result"] as? [String: Any])
        XCTAssertEqual(result["name"] as? String, "shot.png")
        XCTAssertTrue((result["text"] as? String)?.contains("Hello Harness") == true)

        let upload = UploadStore().add(name: "shot.png", mimeType: "image/png", data: data)
        let briefs = try offMain { MediaAnalyzer.briefs([upload, UploadStore().add(name: "a.txt", mimeType: "text/plain", data: Data("x".utf8))], timeout: 20) }
        XCTAssertEqual(briefs.count, 1)
        XCTAssertTrue(briefs[upload.id]?.contains("Hello Harness") == true)
        let note = UploadStore.note([upload], briefs: briefs)
        XCTAssertTrue(note.contains("Mac Vision: "))
        XCTAssertLessThanOrEqual(briefs[upload.id]!.count, 600 + MediaAnalyzer.cutMark.count)
    }

    func testVideoChunksAndMetadata() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("media-tests-\(UUID().uuidString)")
        let video = directory.appendingPathExtension("mov")
        try MediaToolsTests.writeVideo(to: video, frames: 6, size: CGSize(width: 320, height: 240))
        defer { try? FileManager.default.removeItem(at: video) }
        let data = try Data(contentsOf: video)
        let handler = MediaToolHandler(journal: Journal(url: nil), directory: directory)
        let token = "abcdef0123456789"
        let half = data.count / 2
        for (offset, part) in [(0, data.prefix(half)), (half, data.suffix(from: half))] {
            let body = try JSONSerialization.data(withJSONObject: ["upload": token, "offset": offset, "data": Data(part).base64EncodedString()])
            XCTAssertEqual(handler.call("video_chunk", body: body).body["ok"] as? Bool, true)
        }
        let body = try JSONSerialization.data(withJSONObject: ["upload": token, "name": "clip.mov", "frames": 3])
        let reply = try offMain { handler.call("analyze_video", body: body) }
        let result = try XCTUnwrap(reply.body["result"] as? [String: Any], "\(reply.body)")
        XCTAssertEqual(result["width"] as? Int, 320)
        XCTAssertEqual(result["height"] as? Int, 240)
        XCTAssertEqual(result["has_audio"] as? Bool, false)
        XCTAssertEqual((result["frames"] as? [[String: Any]])?.count, 3)
        XCTAssertGreaterThan(result["duration"] as? Double ?? 0, 2.5)
        XCTAssertEqual(handler.call("video_chunk", body: try JSONSerialization.data(withJSONObject: ["upload": "../x", "offset": 0, "data": ""])).body["ok"] as? Bool, false)
    }

    func testTextInsightFindsLanguageAndNames() {
        let result = OnDeviceAI.analyzeText("Tim Cook flew to Paris to meet engineers from Apple and Google. It was a wonderful, happy trip.")
        XCTAssertEqual(result["language"] as? String, "en")
        let entities = result["entities"] as? [String: [String]] ?? [:]
        XCTAssertTrue(entities["people"]?.contains("Tim Cook") == true, "\(entities)")
        XCTAssertTrue(entities["places"]?.contains("Paris") == true, "\(entities)")
        XCTAssertGreaterThan(result["sentiment"] as? Double ?? -1, 0)
        XCTAssertEqual(OnDeviceAI.language("Привет, как у тебя дела сегодня?"), "ru")
    }

    func testAvailabilityGatedToolsExplainThemselves() throws {
        XCTAssertTrue(ToolCatalog.media.instructions.contains("on-device model"))
        let handler = MediaToolHandler(journal: Journal(url: nil), directory: FileManager.default.temporaryDirectory.appendingPathComponent("media-tests-\(UUID().uuidString)"))
        let askBody = try JSONSerialization.data(withJSONObject: ["prompt": "Reply with the single word: yes"])
        let reply = try offMain { handler.call("ask_on_device", body: askBody) }
        if OnDeviceAI.modelStatus == "available" {
            XCTAssertNotNil((reply.body["result"] as? [String: Any])?["answer"] as? String, "\(reply.body)")
        } else {
            XCTAssertTrue((reply.body["error"] as? String)?.contains("unavailable") == true, "\(reply.body)")
        }
        let translateBody = try JSONSerialization.data(withJSONObject: ["text": "Good morning", "to": "de"])
        let translated = try offMain { handler.call("translate", body: translateBody) }
        if let error = translated.body["error"] as? String {
            XCTAssertTrue(error.contains("Translation") || error.contains("translate"), error)
        } else {
            XCTAssertFalse(((translated.body["result"] as? [String: Any])?["text"] as? String ?? "").isEmpty)
        }
        XCTAssertEqual(handler.call("analyze_text", body: Data("{}".utf8)).body["ok"] as? Bool, false)
    }

    func testSpeechIsTranscribedOnDevice() throws {
        try XCTSkipUnless(OnDeviceAI.speechAvailable, "speech recognition unavailable")
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("speech-\(UUID().uuidString).aiff")
        defer { try? FileManager.default.removeItem(at: url) }
        let say = Process()
        say.executableURL = URL(fileURLWithPath: "/usr/bin/say")
        say.arguments = ["-v", "Samantha", "-o", url.path, "Hello harness, the meeting starts at nine tomorrow."]
        try say.run()
        say.waitUntilExit()
        switch try offMain({ OnDeviceAI.transcribe(url, language: "en-US", timeout: 120) }) {
        case let .success(result):
            let text = (result["text"] as? String ?? "").lowercased()
            XCTAssertTrue(text.contains("meeting"), text)
        case let .failure(error):
            throw XCTSkip("transcription unavailable here: \(error.message)")
        }
    }

    static func writeVideo(to url: URL, frames: Int, size: CGSize) throws {
        try? FileManager.default.removeItem(at: url)
        let writer = try AVAssetWriter(outputURL: url, fileType: .mov)
        let input = AVAssetWriterInput(mediaType: .video, outputSettings: [AVVideoCodecKey: AVVideoCodecType.h264, AVVideoWidthKey: Int(size.width), AVVideoHeightKey: Int(size.height)])
        let adaptor = AVAssetWriterInputPixelBufferAdaptor(assetWriterInput: input, sourcePixelBufferAttributes: [kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32ARGB, kCVPixelBufferWidthKey as String: Int(size.width), kCVPixelBufferHeightKey as String: Int(size.height)])
        writer.add(input)
        writer.startWriting()
        writer.startSession(atSourceTime: .zero)
        for index in 0..<frames {
            while !input.isReadyForMoreMediaData {
                Thread.sleep(forTimeInterval: 0.01)
            }
            var buffer: CVPixelBuffer?
            CVPixelBufferPoolCreatePixelBuffer(nil, adaptor.pixelBufferPool!, &buffer)
            let pixels = buffer!
            CVPixelBufferLockBaseAddress(pixels, [])
            let context = CGContext(data: CVPixelBufferGetBaseAddress(pixels), width: Int(size.width), height: Int(size.height), bitsPerComponent: 8, bytesPerRow: CVPixelBufferGetBytesPerRow(pixels), space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.noneSkipFirst.rawValue)!
            context.setFillColor(CGColor(red: CGFloat(index) / CGFloat(frames), green: 0.4, blue: 0.6, alpha: 1))
            context.fill(CGRect(origin: .zero, size: size))
            CVPixelBufferUnlockBaseAddress(pixels, [])
            adaptor.append(pixels, withPresentationTime: CMTime(value: CMTimeValue(index), timescale: 2))
        }
        input.markAsFinished()
        let done = DispatchSemaphore(value: 0)
        writer.endSession(atSourceTime: CMTime(value: CMTimeValue(frames), timescale: 2))
        writer.finishWriting { done.signal() }
        done.wait()
        if writer.status != .completed {
            throw HarnessFailure(writer.error?.localizedDescription ?? "write failed")
        }
    }
}
