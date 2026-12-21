import Foundation
import AVFoundation
import CoreGraphics
import IOSurface
import ImageIO
import MediaDecodeXPC

struct MediaDecodeMetadataProbe {
    let values: [Int64]
    let title: String?
    let performer: String?
    let artwork: IOSurface?

    static func tags(_ formats: [[AVMetadataItem]]) -> (String, String) {
        var title = ""
        var artist = ""
        var fallback = ""
        for items in formats {
            for item in items {
                guard let id = item.identifier, let text = item.stringValue else { continue }
                if id == .id3MetadataLeadPerformer { artist = text }
                else if id == .id3MetadataTitleDescription { title = text }
                else if id == .iTunesMetadataArtist || id == .quickTimeUserDataArtist || id == .commonIdentifierArtist {
                    if artist.isEmpty { artist = text }
                } else if id == .iTunesMetadataSongName || id == .quickTimeUserDataTrackName || id == .commonIdentifierTitle {
                    title = text
                } else if id.rawValue.hasSuffix("aART") || id.rawValue.hasSuffix("wrt") {
                    if fallback.isEmpty { fallback = text }
                } else if id.rawValue.hasSuffix("nam") { title = text }
            }
            if !artist.isEmpty, !title.isEmpty { break }
        }
        return (title, artist.isEmpty ? fallback : artist)
    }

    init?(file: FileHandle, fileExtension: String) {
        guard let input = MediaDecodeThumbnailInput(file: file) else { return nil }
        let asset = input.asset(fileExtension: fileExtension)
        let result = withExtendedLifetime(input) { () -> ([Int64], String?, String?, IOSurface?)? in
            let duration = asset.duration.seconds
            let video = asset.tracks(withMediaType: .video).first
            let audio = asset.tracks(withMediaType: .audio).first
            let size = video.map { $0.naturalSize.applying($0.preferredTransform) } ?? .zero
            let numbers = [duration, audio?.timeRange.duration.seconds ?? 0, audio?.timeRange.start.seconds ?? 0,
                           abs(size.width), abs(size.height), Double(video?.nominalFrameRate ?? 0), 0]
            guard numbers.allSatisfy({ $0.isFinite && abs($0) <= Double(MediaDecodeLimits.maximumTimeSeconds) }) else { return nil }
            let formatMetadata = asset.availableMetadataFormats.map { asset.metadata(forFormat: $0) }
            let metadata = formatMetadata.flatMap { $0 }
            let tagValues = Self.tags(formatMetadata)
            let title = tagValues.0.isEmpty ? asset.commonMetadata.first { $0.commonKey == .commonKeyTitle }?.stringValue : tagValues.0
            let artist = tagValues.1
            let data = (asset.commonMetadata + metadata).first { $0.commonKey == .commonKeyArtwork }?.dataValue
            var artwork: IOSurface?
            if let data, data.count <= 8 * 1024 * 1024,
               let source = CGImageSourceCreateWithData(data as CFData, nil),
               let image = CGImageSourceCreateThumbnailAtIndex(source, 0, [kCGImageSourceCreateThumbnailFromImageAlways: true, kCGImageSourceThumbnailMaxPixelSize: 320, kCGImageSourceCreateThumbnailWithTransform: true] as CFDictionary) {
                artwork = MediaDecodeThumbnail.surface(image, colorSpace: CGColorSpace(name: CGColorSpace.sRGB)!)
            }
            return (numbers.map { Int64(bitPattern: $0.bitPattern) } + [video == nil ? 0 : 1, audio == nil ? 0 : 1], title.map { String($0.prefix(1024)) }, String(artist.prefix(1024)), artwork)
        }
        guard let result else { return nil }
        values = result.0; title = result.1; performer = result.2; artwork = result.3
    }
}
