import CoreGraphics
import CoreMedia
import CoreVideo
import Foundation
import ImageDecodeServer
import ImageDecodeXPC
import Postbox
import SwiftSignalKit
import TelegramCore
import TelegramMediaPlayer
import XCTest
@testable import TelegramMedia

private let testTempBoxOnce: Void = {
    TempBox.initializeShared(basePath: NSTemporaryDirectory() + "TelegramMediaTests-" + UUID().uuidString, processType: "tests", launchSpecificId: Int64.random(in: 0 ... Int64.max))
}()
func ensureTestTempBox() { _ = testTempBoxOnce }

func waitUntil(timeout: Double = 5, _ condition: () -> Bool) -> Bool {
    let deadline = Date().addingTimeInterval(timeout)
    while !condition(), Date() < deadline { RunLoop.main.run(until: Date().addingTimeInterval(0.01)) }
    return condition()
}

final class TestImageDecodeXPC {
    private let service = ImageDecodeService()
    private let listener = NSXPCListener.anonymous()
    private let previousClient: ImageDecodeClient?
    let client: ImageDecodeClient
    init(installShared: Bool = false, cachesResults: Bool = true) {
        service.requiresSandbox = false; listener.delegate = service; listener.resume()
        let endpoint = listener.endpoint
        client = ImageDecodeClient(cachesResults: cachesResults) { NSXPCConnection(listenerEndpoint: endpoint) }
        previousClient = installShared ? ImageDecodeClient.shared : nil
        if installShared { ImageDecodeClient.install(client) }
    }
    func invalidate() {
        if let previousClient { ImageDecodeClient.install(previousClient) }
        service.invalidateAll(); listener.invalidate()
    }
}

func makeTestFile(id: Int64 = 1, namespace: Int32 = 0, mimeType: String = "application/octet-stream", size: Int64? = 1024, preview: [TelegramMediaImageRepresentation] = [], attributes: [TelegramMediaFileAttribute] = [], alternatives: [TelegramMediaFile] = []) -> TelegramMediaFile {
    TelegramMediaFile(fileId: MediaId(namespace: namespace, id: id), partialReference: nil, resource: LocalFileMediaResource(fileId: id), previewRepresentations: preview, videoThumbnails: [], immediateThumbnailData: nil, mimeType: mimeType, size: size, attributes: attributes, alternativeRepresentations: alternatives)
}

func makeSolidCGImage(width: Int = 16, height: Int = 16, red: CGFloat = 1, green: CGFloat = 0, blue: CGFloat = 0, space: CGColorSpace = CGColorSpaceCreateDeviceRGB(), bitmapInfo: UInt32 = CGImageAlphaInfo.premultipliedLast.rawValue) -> CGImage {
    let ctx = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width * 4, space: space, bitmapInfo: bitmapInfo)!
    ctx.setFillColor(red: red, green: green, blue: blue, alpha: 1)
    ctx.fill(CGRect(x: 0, y: 0, width: width, height: height))
    return ctx.makeImage()!
}

func makeTestVideoSampleBuffer(width: Int = 32, height: Int = 32, start: CMTime = .zero, duration: CMTime = CMTime(value: 1, timescale: 30)) throws -> CMSampleBuffer {
    var image: CVPixelBuffer?, format: CMVideoFormatDescription?, sample: CMSampleBuffer?
    XCTAssertEqual(CVPixelBufferCreate(nil, width, height, kCVPixelFormatType_32BGRA, nil, &image), kCVReturnSuccess)
    let buffer = try XCTUnwrap(image)
    XCTAssertEqual(CMVideoFormatDescriptionCreateForImageBuffer(allocator: nil, imageBuffer: buffer, formatDescriptionOut: &format), noErr)
    var timing = CMSampleTimingInfo(duration: duration, presentationTimeStamp: start, decodeTimeStamp: .invalid)
    XCTAssertEqual(CMSampleBufferCreateReadyWithImageBuffer(allocator: nil, imageBuffer: buffer, formatDescription: try XCTUnwrap(format), sampleTiming: &timing, sampleBufferOut: &sample), noErr)
    return try XCTUnwrap(sample)
}

final class StubPlayerSource: ChunkMediaPlayerSourceImpl {
    let parts = ValuePipe<ChunkMediaPlayerPartsState>()
    private let usePipe: Bool
    var partsState: Signal<ChunkMediaPlayerPartsState, NoError> { usePipe ? parts.signal() : .single(.init(duration: 30, content: .parts([]))) }
    var seeks: [(id: Int, position: Double)] = [], playingPositions: [Double] = []
    var updateCount = 0, isPlaying = false
    var lastSeekTimestamp: Double?, lastPosition: Double?
    init(usePipe: Bool = false) { self.usePipe = usePipe }
    func seek(id: Int, position: Double) { seeks.append((id, position)) }
    func updatePlaybackState(seekTimestamp: Double, position: Double, isPlaying: Bool) {
        updateCount += 1; self.isPlaying = isPlaying
        if isPlaying { playingPositions.append(position) }
        lastSeekTimestamp = seekTimestamp; lastPosition = position
    }
}
