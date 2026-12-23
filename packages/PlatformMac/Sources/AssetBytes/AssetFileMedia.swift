import AVFoundation
import Foundation

public extension AssetFile {
    var duration: Double { urlAsset.duration.seconds }

    func firstFrame(size: CGSize) -> CGImage? { thumbnails(composition: nil).firstFrame(size: size) }

    var tags: [String: String] { audioTags(urlAsset) }

    var artwork: Data? {
        if let data = AVMetadataItem.metadataItems(from: urlAsset.commonMetadata, filteredByIdentifier: .commonIdentifierArtwork).first?.dataValue { return data }
        for format in urlAsset.availableMetadataFormats {
            if let data = urlAsset.metadata(forFormat: format).first(where: { $0.commonKey == .commonKeyArtwork })?.dataValue { return data }
        }
        return nil
    }

    var video: (size: CGSize, hasAudio: Bool)? {
        guard let track = urlAsset.tracks(withMediaType: .video).first else { return nil }
        let size = track.naturalSize.applying(track.preferredTransform)
        return (CGSize(width: floor(abs(size.width)), height: floor(abs(size.height))), urlAsset.tracks(withMediaType: .audio).first != nil)
    }
}

func audioTags(_ asset: AVURLAsset) -> [String: String] {
    var (title, performer, fallback) = ("", "", "")
    for format in asset.availableMetadataFormats {
        for item in asset.metadata(forFormat: format) {
            guard let identifier = item.identifier else { continue }
            let value = item.value as? String ?? ""
            switch identifier {
            case .id3MetadataLeadPerformer:
                performer = value
            case .iTunesMetadataArtist, .quickTimeUserDataArtist, .commonIdentifierArtist:
                if performer.isEmpty { performer = value }
            case .id3MetadataTitleDescription, .iTunesMetadataSongName, .quickTimeUserDataTrackName, .commonIdentifierTitle:
                title = value
            case _ where identifier.rawValue.hasSuffix("aART") || identifier.rawValue.hasSuffix("wrt"):
                if fallback.isEmpty { fallback = value }
            case _ where identifier.rawValue.hasSuffix("nam"):
                title = value
            default:
                break
            }
        }
        if !performer.isEmpty, !title.isEmpty { break }
    }
    return ["performer": performer.isEmpty ? fallback : performer, "title": title]
}
