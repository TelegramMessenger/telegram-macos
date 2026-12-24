import AVFoundation
import PlatformServices

struct MacMediaFiles: PlatformMediaFiles {
    private func asset(_ path: String) -> AVURLAsset { AVURLAsset(url: URL(fileURLWithPath: path)) }

    func audio(path: String) -> PlatformAudioFile {
        let asset = asset(path), tags = Self.tags(of: asset), seconds = CMTimeGetSeconds(asset.duration)
        return PlatformAudioFile(duration: seconds.isFinite ? seconds : 0, title: tags.title, performer: tags.performer)
    }

    func artwork(path: String) -> Data? {
        let asset = asset(path)
        return AVMetadataItem.metadataItems(from: asset.commonMetadata, filteredByIdentifier: .commonIdentifierArtwork).first?.dataValue
            ?? asset.availableMetadataFormats.lazy.compactMap { format in
                asset.metadata(forFormat: format).first { $0.commonKey == .commonKeyArtwork }?.dataValue
            }.first
    }

    func video(path: String) -> PlatformVideoFile? {
        let asset = asset(path)
        guard let track = asset.tracks(withMediaType: .video).first else { return nil }
        let size = track.naturalSize.applying(track.preferredTransform)
        return PlatformVideoFile(duration: CMTimeGetSeconds(asset.duration), size: CGSize(width: floor(abs(size.width)), height: floor(abs(size.height))),
                                 hasAudio: !asset.tracks(withMediaType: .audio).isEmpty)
    }

    func firstFrame(path: String, maximumSize: CGSize) -> PlatformImage? {
        let asset = asset(path)
        let generator = AVAssetImageGenerator(asset: asset)
        generator.maximumSize = maximumSize
        generator.appliesPreferredTrackTransform = true
        return (try? generator.copyCGImage(at: CMTime(seconds: 0, preferredTimescale: asset.duration.timescale), actualTime: nil)).map { PlatformImage($0) }
    }

    static func tags(of asset: AVAsset) -> (title: String, performer: String) {
        var title = "", performer = "", fallback = ""
        for format in asset.availableMetadataFormats {
            for item in asset.metadata(forFormat: format) {
                guard let identifier = item.identifier else { continue }
                let value = item.value as? String ?? ""
                switch identifier {
                case .id3MetadataLeadPerformer:
                    performer = value
                case .id3MetadataTitleDescription, .iTunesMetadataSongName, .quickTimeUserDataTrackName, .commonIdentifierTitle:
                    title = value
                case .iTunesMetadataArtist, .quickTimeUserDataArtist, .commonIdentifierArtist:
                    if performer.isEmpty { performer = value }
                default:
                    if identifier.rawValue.hasSuffix("nam") { title = value }
                    if fallback.isEmpty, identifier.rawValue.hasSuffix("aART") || identifier.rawValue.hasSuffix("wrt") { fallback = value }
                }
            }
            if !performer.isEmpty, !title.isEmpty { break }
        }
        return (title, performer.isEmpty ? fallback : performer)
    }
}
