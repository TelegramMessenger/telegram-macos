import Foundation
import AVFoundation
import CoreImage
import CoreVideo
import ImageIO
import CoreServices
import MediaDecodeFFmpeg

public struct MediaDecodeVideoFrame { public let pixelBuffer: CVPixelBuffer }
public struct MediaDecodeInfo { public let displayTransform: CGAffineTransform; public let sampleAspectRatio: Double }
enum PixelFailure: Error { case stage(String) }
func pixels(_ image: CGImage) -> [UInt8] {
    var data = [UInt8](repeating: 0, count: image.width * image.height * 4)
    data.withUnsafeMutableBytes { bytes in
        let context = CGContext(data: bytes.baseAddress, width: image.width, height: image.height, bitsPerComponent: 8, bytesPerRow: image.width * 4, space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        context.draw(image, in: CGRect(x: 0, y: 0, width: image.width, height: image.height))
    }
    return data
}
var failures = 0
for path in CommandLine.arguments.dropFirst() {
    do {
        try autoreleasepool {
            let file = try FileHandle(forReadingFrom: URL(fileURLWithPath: path))
            defer { file.closeFile() }
            guard let serviceDecoder = MDDecoderOpenThumbnailInput(Unmanaged.passUnretained(file).toOpaque(), Int64(file.seekToEndOfFile()), { context, offset, bytes, count in
                guard let context, let bytes else { return -1 }
                return Int32(pread(Unmanaged<FileHandle>.fromOpaque(context).takeUnretainedValue().fileDescriptor, bytes, Int(count), offset))
            }) else { throw PixelFailure.stage("service open") }
            var sourceSize = CGSize.zero
            let serviceSurface = MediaDecodeThumbnail.renderFirstFrame(decoder: serviceDecoder, maximumSize: CGSize(width: 800, height: 800), colorSpace: { _, size in sourceSize = size })
            guard serviceSurface != nil || ProcessInfo.processInfo.environment["MEDIA_BACKEND_SKIP_SURFACE_TESTS"] == "1",
                  sourceSize.width > 0, sourceSize.height > 0 else { throw PixelFailure.stage("service preview and source dimensions") }
            guard let decoder = MDDecoderOpenThumbnailInput(Unmanaged.passUnretained(file).toOpaque(), Int64(file.seekToEndOfFile()), { context, offset, bytes, count in
                guard let context, let bytes else { return -1 }
                return Int32(pread(Unmanaged<FileHandle>.fromOpaque(context).takeUnretainedValue().fileDescriptor, bytes, Int(count), offset))
            }) else { throw PixelFailure.stage("FFmpeg open") }
            var frame = MDDecodedFrame()
            defer { MDDecodedFrameRelease(&frame) }
            let status = MDDecoderRead(decoder, &frame)
            let metadata = MDDecoderGetInfo(decoder)
            MDDecoderClose(decoder)
            guard status == MDDecodeFrame, let buffer = frame.pixelBuffer?.takeUnretainedValue() else { throw PixelFailure.stage("FFmpeg first frame") }
            print("decoded attachments", URL(fileURLWithPath: path).lastPathComponent, CVBufferGetAttachments(buffer, .shouldPropagate) as Any)
            let transform = CGAffineTransform(a: metadata.transformA, b: metadata.transformB, c: metadata.transformC, d: metadata.transformD, tx: metadata.transformTX, ty: metadata.transformTY)
            guard let image = MediaDecodeImages.firstFrameImage(buffer, transform: transform, aspect: metadata.sampleAspectRatio, maximumSize: CGSize(width: 800, height: 800)) else { throw PixelFailure.stage("RGB render") }
            let asset = AVURLAsset(url: URL(fileURLWithPath: path))
            let generator = AVAssetImageGenerator(asset: asset)
            generator.appliesPreferredTrackTransform = true
            generator.maximumSize = CGSize(width: 800, height: 800)
            var actualTime = CMTime.zero
            let baseline: CGImage
            if let directory = ProcessInfo.processInfo.environment["MEDIA_THUMBNAIL_BASELINE_DIR"] {
                let names = ["h264": "h264", "hevc": "hevc", "h264-rotated": "rotated", "mpeg4": "gif-mp4", "prores": "prores", "h264-trimmed": "trimmed", "mjpeg": "mjpeg"]
                let name = names[URL(fileURLWithPath: path).deletingPathExtension().lastPathComponent]!
                let url = URL(fileURLWithPath: directory).appendingPathComponent("thumbnail-" + name + "-baseline.png")
                guard let source = CGImageSourceCreateWithURL(url as CFURL, nil), let image = CGImageSourceCreateImageAtIndex(source, 0, nil) else { throw PixelFailure.stage("signed baseline artifact") }
                baseline = image
            } else {
                baseline = try generator.copyCGImage(at: .zero, actualTime: &actualTime)
            }
            print(URL(fileURLWithPath: path).lastPathComponent, "baseline", baseline.width, baseline.height, baseline.colorSpace as Any, "time", CMTimeGetSeconds(actualTime), "isolated", image.width, image.height, image.colorSpace as Any, "time", Double(frame.pts) / Double(frame.timescale), "transform", transform)
            if let directory = ProcessInfo.processInfo.environment["MEDIA_THUMBNAIL_DIAGNOSTICS"] {
                try FileManager.default.createDirectory(atPath: directory, withIntermediateDirectories: true)
                for (kind, rendered) in [("baseline", baseline), ("isolated", image)] {
                    let url = URL(fileURLWithPath: directory).appendingPathComponent(URL(fileURLWithPath: path).lastPathComponent + "-" + kind + ".png")
                    if let destination = CGImageDestinationCreateWithURL(url as CFURL, kUTTypePNG, 1, nil) {
                        CGImageDestinationAddImage(destination, rendered, nil)
                        _ = CGImageDestinationFinalize(destination)
                    }
                }
            }
            guard image.width == baseline.width, image.height == baseline.height else { throw PixelFailure.stage("dimensions") }
            let left = pixels(baseline), right = pixels(image)
            let deltas = zip(left, right).map { abs(Double($0) - Double($1)) }
            let mean = deltas.reduce(0, +) / Double(deltas.count)
            let maximum = deltas.max()!
            let squared = deltas.reduce(0) { $0 + $1 * $1 } / Double(deltas.count)
            let psnr = squared == 0 ? 1000 : 10 * log10(255 * 255 / squared)
            let ssim = mediaLabThumbnailSSIM(left, right, width: image.width, height: image.height)
            print("MAE", mean, "max", maximum, "PSNR", psnr, "SSIM", ssim)
            if psnr < 35 || !ssim.isFinite || ssim < 0.97 { failures += 1 }
        }
    } catch {
        print(path, "failed:", error)
        failures += 1
    }
    fflush(stdout)
}
exit(failures == 0 ? 0 : 1)
