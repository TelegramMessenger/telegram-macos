import AVFoundation
import Foundation

private var assetFileLoaderKey: UInt8 = 0

public struct AssetFile: ThumbnailAsset {
    public let urlAsset: AVURLAsset

    public init(url: URL, options: [String: Any]? = nil, loader: AssetByteLoader? = nil) {
        let asset = AVURLAsset(url: url, options: options)
        if let loader {
            loader.attach(to: asset)
            objc_setAssociatedObject(asset, &assetFileLoaderKey, loader, .OBJC_ASSOCIATION_RETAIN)
        }
        urlAsset = asset
    }

    public func thumbnails(composition: AVVideoComposition?) -> AssetThumbnails {
        urlAsset.thumbnails(composition: composition)
    }
}

public final class AssetByteLoader: NSObject, AVAssetResourceLoaderDelegate {
    public struct Source {
        let size: Int64
        let read: (_ offset: Int64, _ count: Int) -> Data?

        public init(size: Int64, read: @escaping (_ offset: Int64, _ count: Int) -> Data?) {
            (self.size, self.read) = (size, read)
        }
    }

    private static let chunkSize: Int64 = 512 * 1024
    private static let chunksPerStep = 8
    private let queue: DispatchQueue
    private let contentType: String?
    private let isWholeAvailable: Bool
    private let open: () -> Source?
    private var opened: Source?

    public init(label: String, contentType: String?, isWholeAvailable: Bool = false, open: @escaping () -> Source?) {
        queue = DispatchQueue(label: label, qos: .userInitiated)
        (self.contentType, self.isWholeAvailable, self.open) = (contentType, isWholeAvailable, open)
    }

    public convenience init(label: String, fileExtension: String, source: Source) {
        let type = UTTypeCreatePreferredIdentifierForTag(kUTTagClassFilenameExtension, fileExtension as CFString, nil)?.takeRetainedValue() as String?
        self.init(label: label, contentType: type, isWholeAvailable: true) { source }
    }

    public func attach(to asset: AVURLAsset) {
        asset.resourceLoader.setDelegate(self, queue: queue)
    }

    public func resourceLoader(_ resourceLoader: AVAssetResourceLoader, shouldWaitForLoadingOfRequestedResource request: AVAssetResourceLoadingRequest) -> Bool {
        opened = opened ?? open()
        guard let source = opened else {
            fail(request, NSURLErrorFileDoesNotExist)
            return true
        }
        if let information = request.contentInformationRequest {
            information.contentType = contentType
            information.contentLength = source.size
            information.isByteRangeAccessSupported = true
            if isWholeAvailable, #available(macOS 13.0, *) { information.isEntireLengthAvailableOnDemand = true }
        }
        serve(request, from: source)
        return true
    }

    private func fail(_ request: AVAssetResourceLoadingRequest, _ code: Int) {
        request.finishLoading(with: NSError(domain: NSURLErrorDomain, code: code))
    }

    private func serve(_ request: AVAssetResourceLoadingRequest, from source: Source) {
        guard let data = request.dataRequest else {
            if !request.isCancelled, !request.isFinished { request.finishLoading() }
            return
        }
        guard (0 ... source.size).contains(data.requestedOffset), data.requestedLength >= 0 else { return fail(request, NSURLErrorCannotDecodeContentData) }
        let available = source.size - data.requestedOffset
        let end = data.requestsAllDataToEndOfResource ? source.size : data.requestedOffset + min(available, Int64(data.requestedLength))
        var offset = max(data.requestedOffset, data.currentOffset)
        for _ in 0 ..< Self.chunksPerStep where offset < end {
            guard !request.isCancelled, !request.isFinished else { return }
            let count = Int(min(Self.chunkSize, end - offset))
            guard let chunk = source.read(offset, count), chunk.count == count else { return fail(request, NSURLErrorCannotDecodeContentData) }
            data.respond(with: chunk)
            offset += Int64(count)
        }
        guard !request.isCancelled, !request.isFinished else { return }
        if offset >= end { request.finishLoading() }
        else { queue.async { [weak self] in self?.serve(request, from: source) } }
    }
}

public enum AssetMetadata {
    public static func tracks(in file: AssetFile) -> (duration: Double, audio: (duration: Double, start: Double)?, video: (size: CGSize, frameRate: Double)?) {
        let asset = file.urlAsset
        let video = asset.tracks(withMediaType: .video).first.map { ($0.naturalSize.applying($0.preferredTransform), Double($0.nominalFrameRate)) }
        let audio = asset.tracks(withMediaType: .audio).first?.timeRange
        return (asset.duration.seconds, audio.map { ($0.duration.seconds, $0.start.seconds) }, video)
    }

    public static func commonTags(in file: AssetFile, matching accept: (String) -> Bool) -> (title: String?, artist: String?) {
        let metadata = file.urlAsset.commonMetadata
        func text(_ identifier: AVMetadataIdentifier) -> String? {
            AVMetadataItem.metadataItems(from: metadata, filteredByIdentifier: identifier).lazy.compactMap(\.stringValue).first(where: accept)
        }
        return (text(.commonIdentifierTitle), text(.commonIdentifierArtist))
    }
}
