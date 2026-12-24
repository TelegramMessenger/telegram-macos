import Foundation
import ImageDecodeIsolated
import MediaPlayback
import PlatformServices
import Postbox
import TelegramCore

public struct Attachment {
    public let id: Int64
    public let name: String
    public let bytes: Int64
    public let photo: PixelDimensions?

    struct Video {
        let attribute: TelegramMediaFileAttribute
        let thumbnail: LocalFileMediaResource
        let dimensions: PixelDimensions
    }

    var video: Video?
    public var preview: PixelDimensions? { photo ?? video?.dimensions }
    public var restriction: TelegramChatBannedRightsFlags { photo != nil ? .banSendPhotos : video != nil ? .banSendVideos : .banSendFiles }
    var resources: [LocalFileMediaResource] { [resource, video?.thumbnail].compactMap { $0 } }
    public var resource: LocalFileMediaResource { LocalFileMediaResource(fileId: id, size: bytes) }

    public var media: Media {
        if let photo {
            let picture = TelegramMediaImageRepresentation(dimensions: photo, resource: resource, progressiveSizes: [], immediateThumbnailData: nil)
            return TelegramMediaImage(imageId: MediaId(namespace: Namespaces.Media.LocalImage, id: id), representations: [picture], immediateThumbnailData: nil, reference: nil, partialReference: nil, flags: [])
        }
        let previews = video.map { [TelegramMediaImageRepresentation(dimensions: $0.dimensions, resource: $0.thumbnail, progressiveSizes: [], immediateThumbnailData: nil)] } ?? []
        let attributes: [TelegramMediaFileAttribute] = [.FileName(fileName: name)] + (video.map { [$0.attribute] } ?? [])
        return TelegramMediaFile(fileId: MediaId(namespace: Namespaces.Media.LocalFile, id: id), partialReference: nil, resource: resource, previewRepresentations: previews, videoThumbnails: [], immediateThumbnailData: nil,
                                 mimeType: Self.mimeType(name), size: bytes, attributes: attributes, alternativeRepresentations: [])
    }

    static func mimeType(_ name: String) -> String { types[URL(fileURLWithPath: name).pathExtension.lowercased()] ?? "application/octet-stream" }

    private static let types = [
        "jpg": "image/jpeg", "jpeg": "image/jpeg", "png": "image/png", "webp": "image/webp", "gif": "image/gif", "heic": "image/heic", "bmp": "image/bmp", "tif": "image/tiff", "tiff": "image/tiff", "svg": "image/svg+xml",
        "mp4": "video/mp4", "mov": "video/quicktime", "webm": "video/webm", "mkv": "video/x-matroska", "mp3": "audio/mpeg", "m4a": "audio/mp4", "ogg": "audio/ogg", "flac": "audio/flac", "wav": "audio/x-wav",
        "txt": "text/plain", "csv": "text/csv", "html": "text/html", "json": "application/json", "pdf": "application/pdf", "zip": "application/zip", "rtf": "application/rtf",
        "docx": "application/vnd.openxmlformats-officedocument.wordprocessingml.document", "xlsx": "application/vnd.openxmlformats-officedocument.spreadsheetml.sheet",
        "pptx": "application/vnd.openxmlformats-officedocument.presentationml.presentation",
    ]
}

struct AttachmentMaker {
    static let pictures: Set<String> = ["jpg", "jpeg", "png", "webp"]
    static let pasted = "image.png"

    let box: MediaBox
    let photos: ImageDecodeIsolatedClient
    let videos: () -> IsolatedService
    let folder: URL

    func copy(_ id: Int64) -> URL { folder.appendingPathComponent(String(id)) }

    func make(_ picture: Data?, id: Int64, limit: Int64) -> Result<Attachment, Attachments.Refusal> {
        guard let picture, !picture.isEmpty else { return .failure(.unreadable(Self.pasted)) }
        let file = folder.appendingPathComponent("pasted-\(id)", isDirectory: true).appendingPathComponent(Self.pasted)
        do {
            try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
            try picture.write(to: file)
        } catch {
            drop(file)
            return .failure(.failed(error.localizedDescription))
        }
        let result = make(file, id: id, asPhoto: true, probe: nil, limit: limit)
        if case .failure(.notAPhoto) = result { return result }
        drop(file)
        return result
    }

    func drop(_ pasted: URL) {
        let holder = pasted.deletingLastPathComponent()
        if holder.deletingLastPathComponent().path == folder.path { try? FileManager.default.removeItem(at: holder) }
    }

    func make(_ file: URL, id: Int64, asPhoto: Bool, probe: VideoProbe?, limit: Int64) -> Result<Attachment, Attachments.Refusal> {
        let name = file.lastPathComponent, source = file.followingLinks
        guard let size = Self.size(source), size > 0, FileManager.default.isReadableFile(atPath: source.path) else { return .failure(.unreadable(name)) }
        if asPhoto, Self.pictures.contains(file.pathExtension.lowercased()) {
            guard size <= ImageDecodeRequest.maximumInputBytes else { return .failure(.notAPhoto(file)) }
            guard let data = try? Data(contentsOf: source) else { return .failure(.unreadable(name)) }
            switch encoded(data) {
            case let .success(photo):
                return stored(id, limit) { try photo.jpeg.write(to: $0) }.map { Attachment(id: id, name: name, bytes: $0, photo: PixelDimensions(width: Int32(photo.width), height: Int32(photo.height))) }
            case .failure(.rejected(.unsupportedInput)): break
            case .failure: return .failure(.notAPhoto(file))
            }
        }
        guard size <= limit else { return .failure(.tooLarge(limit)) }
        return stored(id, limit) { try FileManager.default.copyItem(at: source, to: $0) }.map { bytes in
            var made = Attachment(id: id, name: name, bytes: bytes, photo: nil)
            if let probe, !probe.isCancelled, let preview = probe.inspect(copy(id), size: bytes, service: videos()),
               case let .success(count) = stored(-id, 128 << 10, { try preview.jpeg.write(to: $0) }) {
                let size = PixelDimensions(width: preview.width, height: preview.height)
                let attribute = TelegramMediaFileAttribute.Video(duration: preview.duration, size: size, flags: preview.streamable ? [.supportsStreaming] : [], preloadSize: nil, coverTime: nil, videoCodec: "h264")
                made.video = Attachment.Video(attribute: attribute, thumbnail: LocalFileMediaResource(fileId: -id, size: count), dimensions: PixelDimensions(width: preview.thumbnailWidth, height: preview.thumbnailHeight))
            }
            return made
        }
    }

    func discard(_ made: Attachment) {
        for resource in made.resources { try? FileManager.default.removeItem(at: copy(resource.fileId)) }
    }

    private func stored(_ id: Int64, _ limit: Int64, _ write: (URL) throws -> Void) -> Result<Int64, Attachments.Refusal> {
        let copy = copy(id)
        var refusal: Attachments.Refusal
        do {
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
            try write(copy)
            try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: copy.path)
            let bytes = Self.size(copy) ?? 0
            if bytes > 0, bytes <= limit { return .success(bytes) }
            refusal = bytes > limit ? .tooLarge(limit) : .failed(CocoaError(.fileReadCorruptFile).localizedDescription)
        } catch {
            refusal = .failed(error.localizedDescription)
        }
        try? FileManager.default.removeItem(at: copy)
        return .failure(refusal)
    }

    private func encoded(_ data: Data) -> Result<EncodedPhoto, IsolatedServiceError> {
        let done = DispatchSemaphore(value: 0)
        var outcome = Result<EncodedPhoto, IsolatedServiceError>.failure(.unavailable)
        photos.photo(data) {
            outcome = $0
            done.signal()
        }
        done.wait()
        return outcome
    }

    private static func size(_ file: URL) -> Int64? {
        guard let facts = try? FileManager.default.attributesOfItem(atPath: file.path), facts[.type] as? FileAttributeType == .typeRegular else { return nil }
        return (facts[.size] as? NSNumber)?.int64Value
    }
}
