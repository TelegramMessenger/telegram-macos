import TelegramCore
import SwiftSignalKit
import Foundation
import RangeSet

public enum HLSVideoContent {
    public static func qualityKey(keys: [Int], initialQuality: UniversalVideoContentVideoQuality?) -> Int? {
        var picked: [UInt64] = [0, 0]
        if case let .quality(quality)? = initialQuality { picked = [1, quality.word] }
        return hlsAnswer(0, [4] + picked + keys.map(\.word)).numbers.map { Int($0[0]) }
    }

    public typealias Segments = (header: Range<Int64>, segments: [(start: Double, end: Double, bytes: Range<Int64>)])

    public static func segments(engine: TelegramEngine, playlist: FileMediaReference, of file: TelegramMediaFile, userLocation: MediaResourceUserLocation) -> Signal<Segments?, NoError> {
        let fetch = engine.resources.fetch(reference: playlist.resourceReference(playlist.media.resource), userLocation: userLocation, userContentType: MediaResourceUserContentType(file: playlist.media), preferBackgroundReferenceRevalidation: true, continueInBackground: true)
        return bytes(engine: engine, playlist: playlist, fetch: fetch) |> map { segments($0, of: file) }
    }

    private static func bytes(engine: TelegramEngine, playlist: FileMediaReference, fetch: Signal<EngineFetchResourceSourceType, EngineFetchResourceError>) -> Signal<Data, NoError> {
        Signal { subscriber in
            let fetching = (fetch |> retry(2.0, maxDelay: 30.0, onQueue: Queue.concurrentDefaultQueue())).start()
            let reading = engine.resources.data(resource: EngineMediaResource(playlist.media.resource)).start(next: { data in
                if data.isComplete { subscriber.putNext(data.read() ?? Data()) }
            })
            return ActionDisposable { fetching.dispose(); reading.dispose() }
        }
    }

    static func segments(_ playlist: Data, of file: TelegramMediaFile) -> Segments? {
        guard let numbers = hlsAnswer(0, [3, file.fileId.id.word, (file.size ?? 0).word], playlist).numbers else { return nil }
        return (numbers[0] ..< numbers[1], stride(from: 2, to: numbers.count, by: 4).map { (numbers[$0].real, numbers[$0 + 1].real, numbers[$0 + 2] ..< numbers[$0 + 3]) })
    }
    
    public static func minimizedHLSQuality(file: FileMediaReference, initialQuality: UniversalVideoContentVideoQuality? = nil) -> (playlist: FileMediaReference, file: FileMediaReference)? {
        guard let qualitySet = HLSQualitySet(baseFile: file) else {
            return nil
        }
        guard let quality = HLSVideoContent.qualityKey(keys: Array(qualitySet.qualityFiles.keys), initialQuality: initialQuality), let qualityFile = qualitySet.qualityFiles[quality], let playlistFile = qualitySet.playlistFiles[quality] else {
            return nil
        }
        return (playlistFile, qualityFile)
    }
    
    public static func minimizedHLSQualityPreloadData(engine: TelegramEngine, file: FileMediaReference, userLocation: MediaResourceUserLocation, prefixSeconds: Int, autofetchPlaylist: Bool, initialQuality: UniversalVideoContentVideoQuality? = nil) -> Signal<(FileMediaReference, Range<Int64>)?, NoError> {
        guard let fileSet = minimizedHLSQuality(file: file, initialQuality: initialQuality) else {
            return .single(nil)
        }
        
        let fetch = autofetchPlaylist ? engine.resources.fetch(reference: fileSet.playlist.resourceReference(fileSet.playlist.media.resource), userLocation: userLocation, userContentType: MediaResourceUserContentType(file: fileSet.playlist.media)) : .complete()
        return bytes(engine: engine, playlist: fileSet.playlist, fetch: fetch)
        |> take(1)
        |> map { playlist in
            hlsAnswer(0, [2, Double(prefixSeconds).bitPattern], playlist).numbers.map { (fileSet.file, $0[0] ..< $0[1]) }
        }
    }
}

public func fetchedResourceRangeUntilOnDisk(engine: TelegramEngine, resource: EngineMediaResource, range: Range<Int64>, fetch: Signal<EngineFetchResourceSourceType, EngineFetchResourceError>) -> Signal<Never, NoError> {
    let isOnDisk: Signal<Never, EngineFetchResourceError> = engine.resources.resourceRangesStatus(resource: resource)
    |> take(1)
    |> castError(EngineFetchResourceError.self)
    |> mapToSignal { ranges -> Signal<Never, EngineFetchResourceError> in
        return ranges.isSuperset(of: RangeSet(range)) ? .complete() : .fail(.generic)
    }
    return (fetch |> ignoreValues |> then(isOnDisk))
    |> retry(2.0, maxDelay: 30.0, onQueue: Queue.concurrentDefaultQueue())
}

public final class HLSQualitySet {
    public let qualityFiles: [Int: FileMediaReference]
    public let playlistFiles: [Int: FileMediaReference]
    
    public init?(baseFile: FileMediaReference) {
        
        
        func isNativeVideoCodecSupported(videoCodec: String) -> Bool {
            return videoCodec == "h264" || videoCodec == "h265" || videoCodec == "avc" || videoCodec == "hevc"
        }
        
        var qualityFiles: [Int: FileMediaReference] = [:]
        
        for alternativeRepresentation in baseFile.media.alternativeRepresentations {
            let alternativeFile = alternativeRepresentation
            if alternativeFile.mimeType != "application/x-tgstoryboard" && alternativeFile.mimeType != "application/x-tgstoryboardmap" {
                for attribute in alternativeFile.attributes {
                    if case let .Video(_, size, _, _, _, videoCodec, _) = attribute {
                        if let videoCodec, isNativeVideoCodecSupported(videoCodec: videoCodec) {
                            let key = Int(min(size.width, size.height))
                            if let currentFile = qualityFiles[key] {
                                var currentCodec: String?
                                for attribute in currentFile.media.attributes {
                                    if case let .Video(_, _, _, _, _, videoCodec, _) = attribute {
                                        currentCodec = videoCodec
                                    }
                                }
                                if let currentCodec, (currentCodec == "av1" || currentCodec == "av01") {
                                } else {
                                    qualityFiles[key] = baseFile.withMedia(alternativeFile)
                                }
                            } else {
                                qualityFiles[key] = baseFile.withMedia(alternativeFile)
                            }
                        }
                    }
                }
            }
        }
        
        var playlistFiles: [Int: FileMediaReference] = [:]
        for alternativeRepresentation in baseFile.media.alternativeRepresentations {
            let alternativeFile = alternativeRepresentation
            if alternativeFile.mimeType == "application/x-mpegurl" {
                if let fileName = alternativeFile.fileName {
                    if fileName.hasPrefix("mtproto:") {
                        let fileIdString = String(fileName[fileName.index(fileName.startIndex, offsetBy: "mtproto:".count)...])
                        if let fileId = Int64(fileIdString) {
                            for (quality, file) in qualityFiles {
                                if file.media.fileId.id == fileId {
                                    playlistFiles[quality] = baseFile.withMedia(alternativeFile)
                                    break
                                }
                            }
                        }
                    }
                }
            }
        }
        if !playlistFiles.isEmpty && playlistFiles.keys == qualityFiles.keys {
            self.qualityFiles = qualityFiles
            self.playlistFiles = playlistFiles
        } else {
            return nil
        }
    }
}

public func roundToStandardQuality(size: Int) -> Int {
    [360, 480, 720, 1080, 1440, 2160].min(by: { abs($0 - size) < abs($1 - size) }) ?? size
}
