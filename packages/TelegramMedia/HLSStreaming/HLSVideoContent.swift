import TelegramCore
import SwiftSignalKit
import Foundation
import RangeSet
import HLSPlayback



internal extension PixelDimensions {
    var size: CGSize {
        return CGSize(width: CGFloat(self.width), height: CGFloat(self.height))
    }
}


public enum HLSVideoContent {
    public static func qualityKey(keys: [Int], initialQuality: UniversalVideoContentVideoQuality?) -> Int? {
        switch initialQuality {
        case let .quality(quality)?:
            func distance(_ key: Int) -> UInt {
                UInt(bitPattern: max(key, quality) &- min(key, quality))
            }
            return keys.min { (distance($0), $0) < (distance($1), $1) }
        case .auto?, nil:
            return HLSLevels.preloadQualityKey(keys: keys)
        }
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
        
        let playlistData: Signal<Range<Int64>?, NoError> = Signal { subscriber in
            var fetchDisposable: Disposable?
            if autofetchPlaylist {
                fetchDisposable = (engine.resources.fetch(reference: fileSet.playlist.resourceReference(fileSet.playlist.media.resource), userLocation: userLocation, userContentType: MediaResourceUserContentType(file: fileSet.playlist.media))
                |> retry(2.0, maxDelay: 30.0, onQueue: Queue.concurrentDefaultQueue())).start()
            }
            let dataDisposable = engine.resources.data(resource: EngineMediaResource(fileSet.playlist.media.resource)).start(next: { data in
                if !data.isComplete {
                    return
                }
                guard let data = data.read(), let text = String(data: data, encoding: .utf8), let playlist = try? HLSMediaPlaylist.parse(text) else {
                    subscriber.putNext(nil)
                    subscriber.putCompletion()
                    return
                }
                subscriber.putNext(playlist.prefixRange(seconds: Double(prefixSeconds)))
                subscriber.putCompletion()
            })
            
            return ActionDisposable {
                fetchDisposable?.dispose()
                dataDisposable.dispose()
            }
        }
        
        return playlistData
        |> map { range -> (FileMediaReference, Range<Int64>)? in
            guard let range else {
                return nil
            }
            return (fileSet.file, range)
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
