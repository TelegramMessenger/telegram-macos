import CLoomMedia
import Foundation
import ImageDecodeHelperCore
import ImageDecodeIsolated
import IsolatedProcess
import PlatformServices

#if !os(macOS)
let core = ImageDecodeHelperCore(decoder: { request in
    let input = request.input
    let media = client_media_open(Array(input), input.count)
    guard media != 0 else { return nil }
    defer { loom_media_close(media) }
    let width = Int(loom_media_width(media)), height = Int(loom_media_height(media))
    let count = Int(loom_media_frame_count(media))
    guard request.accepts(frameCount: count), (1 ... DecodedImage.maximumEdge).contains(width),
          (1 ... DecodedImage.maximumEdge).contains(height), width * height <= DecodedImage.maximumPixels else { return nil }
    let seconds: Double
    switch request.frame {
    case let .milliseconds(time): seconds = Double(time) / 1000
    case let .index(index): seconds = loom_media_frame_start(media, UInt32(index))
    }
    var pixels = [UInt8](repeating: 0, count: width * height * 4)
    guard client_media_frame(media, seconds, &pixels, pixels.count) else { return nil }
    return DecodedImage(width: width, height: height, pixels: pixels, frameCount: count)
}, photo: { input, edge in
    var width: UInt32 = 0, height: UInt32 = 0, jpeg = [UInt8](repeating: 0, count: EncodedPhoto.maximumBytes)
    let count = client_media_photo(Array(input), input.count, UInt32(edge), &width, &height, &jpeg, jpeg.count)
    guard count != 0 else { return .failure(.unsupportedInput) }
    guard jpeg.indices.contains(count - 1) else { return .failure(.resourceLimit) }
    return EncodedPhoto(width: Int(width), height: Int(height), jpeg: Data(jpeg.prefix(count))).map { .success($0) } ?? .failure(.resourceLimit)
})
ProcessIsolatedHelper.run(.imageDecode) { request, isCancelled in core.answer(request, isCancelled: isCancelled) }
#endif
