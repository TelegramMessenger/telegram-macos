import Foundation
import AVFoundation
import CoreServices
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
    if let mimeType = mimeType, !mimeType.isEmpty, let uti = UTTypeCreatePreferredIdentifierForTag(kUTTagClassMIMEType, mimeType as CFString, nil)?.takeRetainedValue() as String?, !uti.hasPrefix("dyn.") {
        return uti
    }
    if let pathExtension = pathExtension, !pathExtension.isEmpty, let uti = UTTypeCreatePreferredIdentifierForTag(kUTTagClassFilenameExtension, pathExtension as CFString, nil)?.takeRetainedValue() as String?, !uti.hasPrefix("dyn.") {
        return uti
    }
    return AVFileType.mp4.rawValue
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

public func videoFileScrubberThumbs(path: String, size: CGSize, count: Int) -> Signal<([CGImage], Bool), NoError> {
    return generateVideoScrubberThumbs(for: AVURLAsset(url: URL(fileURLWithPath: path)), composition: nil, size: size, count: count, gradually: true, blur: true)
}
