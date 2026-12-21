import CoreGraphics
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

public final class StoryLinkPreview {
    private let account: Account
    private let existing: EditImageCanvasLink?
    private var previews: [String: EditImageCanvasLinkPreview] = [:]
    private var revision = 0
    private var lastImage: ([Value], Value)?
    private var image: (String, CGImage)?
    fileprivate var close: (() -> Void)?

    fileprivate init(account: Account, existing: EditImageCanvasLink?) {
        self.account = account
        self.existing = existing
    }

    deinit { close?() }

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
        let thumbnail = chatWebpageSnippetPhotoData(account: account, imageRefence: reference, small: false)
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

    fileprivate func link(_ value: Value?) -> EditImageCanvasLink? {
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

    fileprivate func images() -> LoomImagePipeline {
        let images = LoomImagePipeline()
        images.register("storylink:") { [weak self] name, _, _, deliver in
            deliver(self?.image?.0 == name ? self?.image?.1 : nil, true)
            return nil
        }
        return images
    }

    fileprivate func render(_ value: Value) -> Value {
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

public func StoryLinkPickerController(context: any AccountContextProtocol, existing: EditImageCanvasLink?, completion: @escaping (EditImageCanvasLink) -> Void) -> LoomPresentable? {
    let preview = StoryLinkPreview(account: context.account, existing: existing)
    guard let environment = (context as? LoomUIContextProviding)?.loomUI,
          let source = AppActions.perform(.linkPreview, context, preview) ?? nil else { return nil }
    preview.close = source.close
    let controller = LoomScreens.make(.bundled(id: "media.story_link", bundle: .module), environment: environment, account: context,
        state: ["source": .string(source.key), "address": .string(existing?.url ?? ""), "label": .string(existing?.title ?? "")],
        images: preview.images(), onResult: { value in
            if let link = preview.link(value) { completion(link) }
        }, onClose: source.close)
    guard let screen = (controller as? LoomScreenModal)?.screen else { return nil }
    screen.onPublish = { [weak screen] value in _ = screen?.handle("rendered", [preview.render(value)]) }
    return controller
}
