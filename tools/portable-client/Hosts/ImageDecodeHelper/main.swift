import CLoomMedia
import Foundation
import ImageDecodeHelperCore
import ImageDecodeIsolated
import IsolatedProcess
import PlatformServices

#if !os(macOS)
let core = ImageDecodeHelperCore { input, seconds in
    let media = client_media_open(Array(input), input.count)
    guard media != 0 else { return nil }
    defer { loom_media_close(media) }
    let width = Int(loom_media_width(media)), height = Int(loom_media_height(media))
    guard width > 0, height > 0, width * height <= DecodedImage.maximumPixels else { return nil }
    var pixels = [UInt8](repeating: 0, count: width * height * 4)
    guard client_media_frame(media, seconds, &pixels, pixels.count) else { return nil }
    return DecodedImage(width: width, height: height, pixels: pixels)
}
ProcessIsolatedHelper.run(.imageDecode) { request, isCancelled in core.answer(request, isCancelled: isCancelled) }
#endif
