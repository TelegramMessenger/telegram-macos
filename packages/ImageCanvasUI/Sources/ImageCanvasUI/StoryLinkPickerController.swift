import Foundation
import ImageDecodeXPC
import InputDataUI
import LoomCore
import LoomUI
import Postbox
import SwiftSignalKit
import TelegramContext
import TelegramCore
import TelegramMediaImages

public extension AppAction where Input == StoryLinkPreview, Output == (key: String, close: () -> Void)? {
    static var linkPreview: Self { .init("imageCanvas.linkPreview") }
}

public final class StoryLinkPreview: LoomScreenLibrary {
    private let context: any AccountContextProtocol
    private let existing: EditImageCanvasLink?
    private var previews: [String: EditImageCanvasLinkPreview] = [:]
    private var revision = 0
    private var lastImage: ([Value], Value)?
    private var image: (String, LoomPixelImage)?
    private var release: (() -> Void)?

    public init(context: any AccountContextProtocol, existing: EditImageCanvasLink?) {
        self.context = context
        self.existing = existing
    }

    deinit { release?() }

    public func bind(_ screen: inout LoomScreenConfiguration) {
        guard let source = AppActions.perform(.linkPreview, context, self) ?? nil else { return }
        release = source.close
        screen.state["source"] = .string(source.key)
        let images = LoomImagePipeline()
        images.register("storylink:") { [weak self] name, _, _, deliver in
            deliver(self?.image?.0 == name ? self?.image?.1 : nil, true)
            return nil
        }
        screen.images = images
    }

    public func attach(_ screen: LoomScreenController) {
        screen.onPublish = { [weak self, weak screen] value in if let self { _ = screen?.handle("rendered", [render(value)]) } }
    }

    public func close() { release?() }

    public var existingURL: String? {
        guard let existing, existing.preview != nil else { return nil }
        return EditImageCanvasLink(address: existing.url, title: "")?.url
    }

    public func prepare(_ url: String, webpage: TelegramMediaWebpage?) -> Signal<Value, NoError> {
        let preview = existingURL == url ? .single(existing?.preview) : thumbnail(webpage)
        return preview |> deliverOnMainQueue |> map { [weak self] page -> Value in
            guard let self else { return .null }
            revision += 1
            previews[url] = page
            let data = page.map { Value.record(["hasImage": .bool($0.hasImage), "visible": .bool($0.isVisible),
                                                "below": .bool($0.positionBelowText), "large": .bool($0.largeMedia)]) }
            return ["url": .string(url), "revision": .int(revision), "page": data ?? .null]
        }
    }

    private func thumbnail(_ webpage: TelegramMediaWebpage?) -> Signal<EditImageCanvasLinkPreview?, NoError> {
        guard let webpage, case let .Loaded(content) = webpage.content else { return .single(nil) }
        let site = content.websiteName ?? content.displayUrl
        let headline = content.title ?? ""
        let preview = EditImageCanvasLinkPreview(site: site, headline: headline == site ? "" : headline, summary: content.text ?? "")
        let image: TelegramMediaImage?
        if let photo = content.image {
            image = photo
        } else if let file = content.file, let id = file.id, !file.previewRepresentations.isEmpty {
            image = TelegramMediaImage(imageId: id, representations: file.previewRepresentations,
                immediateThumbnailData: file.immediateThumbnailData, reference: nil, partialReference: file.partialReference, flags: [])
        } else {
            image = nil
        }
        guard let image, !image.representations.isEmpty else { return .single(preview) }
        let reference = ImageMediaReference.webPage(webPage: WebpageReference(webpage), media: image)
        let thumbnail = chatWebpageSnippetPhotoData(account: context.account, imageRefence: reference, small: false)
            |> filter { $0 != nil }
            |> take(1)
            |> timeout(8, queue: .mainQueue(), alternate: .single(nil))
            |> deliverOn(Queue(queue: ImageDecodeClient.synchronousQueue))
            |> map { bytes -> EditImageCanvasLinkPreview? in
                guard let bytes else { return preview }
                var updated = preview
                updated.setThumbnail(bytes)
                return updated
            }
        return .single(preview) |> then(thumbnail)

    }

    public func link(_ value: Value?) -> EditImageCanvasLink? {
        guard case let .record(fields)? = value, let address = fields["address"]?.asString,
              var link = EditImageCanvasLink(address: address, title: fields["title"]?.asString ?? "") else { return nil }
        if var preview = previews[link.url] {
            preview.isVisible = fields["visible"] == .bool(true)
            preview.positionBelowText = fields["below"] == .bool(true)
            preview.largeMedia = fields["large"] == .bool(true)
            link.preview = preview
        }
        return link
    }

    private func render(_ value: Value) -> Value {
        guard let args = value.asList, args.count == 2, args[1].asInt == revision else { return .null }
        if let lastImage, lastImage.0 == args { return lastImage.1 }
        guard let link = link(args.first), let page = link.preview,
              let card = link.previewImage(width: 284, dark: existing?.usesDarkPreview ?? false) else { return .null }
        let name = "storylink:" + UUID().uuidString
        image = (name, card)
        let result: Value = ["name": .string(name), "pixelWidth": .int(card.width), "pixelHeight": .int(card.height),
                             "site": .string(page.site), "headline": .string(page.headline), "summary": .string(page.summary)]
        lastImage = (args, result)
        return result
    }
}
