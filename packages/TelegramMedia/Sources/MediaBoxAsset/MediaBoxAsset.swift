import Foundation
import AVFoundation
import Postbox
import SwiftSignalKit
import TelegramMediaImages

private var mediaBoxAssetLoaderKey: UInt8 = 0

final class MediaBoxAssetResourceLoader: NSObject, AVAssetResourceLoaderDelegate {
    let path: String
    let contentType: String
    let queue = DispatchQueue(label: "org.telegram.MediaBoxAssetResourceLoader", qos: .userInitiated)
    private var cachedReader: MediaBoxFileReader?
    private static let chunkSize = 512 * 1024
    private static let chunksPerStep = 8

    init(path: String, contentType: String) {
        self.path = path
        self.contentType = contentType
    }

    private func reader() -> MediaBoxFileReader? {
        if let cachedReader = self.cachedReader {
            return cachedReader
        }
        let reader = MediaBoxContent.reader(path: self.path)
        self.cachedReader = reader
        return reader
    }

    func resourceLoader(_ resourceLoader: AVAssetResourceLoader, shouldWaitForLoadingOfRequestedResource loadingRequest: AVAssetResourceLoadingRequest) -> Bool {
        guard let reader = self.reader() else {
            loadingRequest.finishLoading(with: NSError(domain: NSURLErrorDomain, code: NSURLErrorFileDoesNotExist, userInfo: nil))
            return true
        }
        if let information = loadingRequest.contentInformationRequest {
            information.contentType = self.contentType
            information.contentLength = reader.contentSize
            information.isByteRangeAccessSupported = true
        }
        guard let dataRequest = loadingRequest.dataRequest else {
            loadingRequest.finishLoading()
            return true
        }
        let offset = dataRequest.currentOffset != 0 ? dataRequest.currentOffset : dataRequest.requestedOffset
        let end: Int64
        if dataRequest.requestsAllDataToEndOfResource {
            end = reader.contentSize
        } else {
            end = min(reader.contentSize, dataRequest.requestedOffset + Int64(dataRequest.requestedLength))
        }
        self.serve(loadingRequest, dataRequest: dataRequest, reader: reader, from: offset, to: end)
        return true
    }

    private func serve(_ loadingRequest: AVAssetResourceLoadingRequest, dataRequest: AVAssetResourceLoadingDataRequest, reader: MediaBoxFileReader, from start: Int64, to end: Int64) {
        var offset = start
        let stepEnd = min(end, start + Int64(MediaBoxAssetResourceLoader.chunkSize * MediaBoxAssetResourceLoader.chunksPerStep))
        while offset < stepEnd {
            if loadingRequest.isCancelled || loadingRequest.isFinished {
                return
            }
            let count = Int(min(Int64(MediaBoxAssetResourceLoader.chunkSize), stepEnd - offset))
            var chunk = Data(count: count)
            let readCount = chunk.withUnsafeMutableBytes { bytes -> Int in
                return reader.read(bytes.baseAddress!, count: count, at: offset)
            }
            if readCount != count {
                loadingRequest.finishLoading(with: NSError(domain: NSURLErrorDomain, code: NSURLErrorCannotDecodeContentData, userInfo: nil))
                return
            }
            dataRequest.respond(with: chunk)
            offset += Int64(count)
        }
        if offset >= end {
            if !loadingRequest.isCancelled && !loadingRequest.isFinished {
                loadingRequest.finishLoading()
            }
            return
        }
        self.queue.async { [weak self] in
            self?.serve(loadingRequest, dataRequest: dataRequest, reader: reader, from: offset, to: end)
        }
    }
}

func mediaBoxAssetContentType(pathExtension: String?, mimeType: String? = nil) -> String {
    func identifier(_ tag: String) -> String? {
        switch tag.lowercased() {
        case "mov", "qt", "video/quicktime": return "com.apple.quicktime-movie"
        case "mp4", "video/mp4": return "public.mpeg-4"
        case "m4v", "video/x-m4v": return "com.apple.m4v-video"
        case "m4a", "audio/x-m4a": return "com.apple.m4a-audio"
        case "m4b": return "com.apple.protected-mpeg-4-audio-b"
        case "m4r": return "com.apple.mpeg-4-ringtone"
        case "audio/mp4": return "public.mpeg-4-audio"
        case "mp3", "audio/mpeg", "audio/mp3", "audio/x-mpeg": return "public.mp3"
        case "mp2": return "public.mp2"
        case "wav", "audio/wav", "audio/x-wav", "audio/vnd.wave": return "com.microsoft.waveform-audio"
        case "aac", "adts", "audio/aac", "audio/x-aac": return "public.aac-audio"
        case "aiff", "aif", "audio/aiff", "audio/x-aiff": return "public.aiff-audio"
        case "aifc": return "public.aifc-audio"
        case "au", "snd", "audio/basic": return "public.au-audio"
        case "amr", "audio/amr": return "org.3gpp.adaptive-multi-rate-audio"
        case "ac3", "audio/ac3": return "public.ac3-audio"
        case "eac3": return "public.enhanced-ac3-audio"
        case "caf": return "com.apple.coreaudio-format"
        case "flac", "audio/flac": return "org.xiph.flac"
        case "ogg", "opus", "audio/ogg": return "org.xiph.ogg-audio"
        case "webm", "video/webm": return "org.webmproject.webm"
        case "3gp", "video/3gpp", "audio/3gpp": return "public.3gpp"
        case "3g2", "video/3gpp2": return "public.3gpp2"
        case "mpeg", "mpg", "video/mpeg": return "public.mpeg"
        case "ts": return "public.mpeg-2-transport-stream"
        case "m3u8", "application/vnd.apple.mpegurl": return "public.m3u-playlist"
        case "avi", "video/avi", "video/x-msvideo": return "public.avi"
        case "application/octet-stream": return "public.data"
        default: return nil
        }
    }
    if let mimeType, mimeType.contains("/"), let type = identifier(mimeType) { return type }
    if let pathExtension, !pathExtension.contains("/"), let type = identifier(pathExtension) { return type }
    return "public.mpeg-4"
}

public func mediaBoxAsset(path: String, pathExtension: String, mimeType: String? = nil, options: [String: Any]? = nil) -> AVURLAsset {
    let file = URL(fileURLWithPath: path)
    if !file.pathExtension.isEmpty, !MediaBoxContent.isProtected(path: path) {
        return AVURLAsset(url: file, options: options)
    }
    var components = URLComponents()
    components.scheme = "tgmediabox"
    components.host = "local"
    components.path = (path.hasPrefix("/") ? path : "/" + path) + (pathExtension.isEmpty ? "" : "." + pathExtension)
    let url = components.url ?? URL(string: "tgmediabox://local/file.\(pathExtension)")!
    let asset = AVURLAsset(url: url, options: options)
    let loader = MediaBoxAssetResourceLoader(path: path, contentType: mediaBoxAssetContentType(pathExtension: pathExtension, mimeType: mimeType))
    asset.resourceLoader.setDelegate(loader, queue: loader.queue)
    objc_setAssociatedObject(asset, &mediaBoxAssetLoaderKey, loader, .OBJC_ASSOCIATION_RETAIN)
    return asset
}

func mediaBoxFirstFrame(path: String, maximumSize: CGSize) -> CGImage? {
    let asset = mediaBoxAsset(path: path, pathExtension: "mov")
    let generator = AVAssetImageGenerator(asset: asset)
    generator.maximumSize = maximumSize
    generator.appliesPreferredTrackTransform = true
    let time = CMTime(seconds: 0, preferredTimescale: asset.duration.timescale)
    return try? generator.copyCGImage(at: time, actualTime: nil)
}

public func videoFileScrubberThumbs(path: String, size: CGSize, count: Int) -> Signal<([CGImage], Bool), NoError> {
    return generateVideoScrubberThumbs(for: AVURLAsset(url: URL(fileURLWithPath: path)), composition: nil, size: size, count: count, gradually: true, blur: true)
}
