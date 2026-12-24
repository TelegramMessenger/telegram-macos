import Foundation
import Postbox
import TelegramCore

public enum InlineResultItem {
    public struct Audio {
        public let resource: TelegramMediaResource
        public let title: String?
        public let performer: String?
        public let duration: Double?
        public let file: TelegramMediaFile?
    }

    case image(TelegramMediaImageRepresentation)
    case fallback(String)
    case gif(TelegramMediaFile?)
    case audio(Audio)
    case none

    public init(_ result: ChatContextResult) {
        let fallback: Self = result.title.flatMap { $0.isEmpty ? nil : .fallback($0) } ?? .none
        switch result {
        case let .externalReference(values):
            if let content = values.content, content.mimeType.hasPrefix("audio") {
                self = .audio(Audio(resource: content.resource, title: values.title, performer: values.description, duration: content.duration, file: nil))
            } else if values.content?.mimeType == "video/mp4" {
                self = .gif(nil)
            } else if let thumbnail = values.thumbnail {
                self = .image(TelegramMediaImageRepresentation(dimensions: PixelDimensions(width: 50, height: 50), resource: thumbnail.resource, progressiveSizes: [], immediateThumbnailData: nil, hasVideo: false, isPersonal: false))
            } else if let url = values.url, let host = URL(string: url)?.host, !host.isEmpty {
                self = .fallback(host)
            } else { self = fallback }
        case let .internalReference(values):
            if let file = values.file, file.isMusic || file.isVoice {
                self = .audio(Audio(resource: file.resource, title: values.title, performer: values.description, duration: file.duration, file: file))
            } else if let file = values.file, file.isVideo && file.isAnimated {
                self = .gif(file)
            } else {
                self = (values.image?.representations ?? values.file?.previewRepresentations)?.first.map(Self.image) ?? fallback
            }
        }
    }
}
