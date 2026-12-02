import Cocoa
import ImageDecodeXPC
import SwiftSignalKit
import TelegramCore
import Postbox
import TelegramContext
import TelegramMediaUtils
import LoomCore
import LoomTelegram
import LoomUI

public enum StoryLinkLoomLibrary {
    public static func url(_ address: String) -> String {
        EditImageCanvasLink(address: address, title: "")?.url ?? ""
    }

    public static func record(_ preview: EditImageCanvasLinkPreview?, url: String, revision: Int) -> Value {
        guard let preview else { return .record(["url": .string(url), "found": .bool(false), "revision": .int(revision)]) }
        return .record([
            "url": .string(url),
            "found": .bool(true),
            "site": .string(preview.site),
            "headline": .string(preview.headline),
            "summary": .string(preview.summary),
            "hasImage": .bool(preview.hasImage),
            "visible": .bool(preview.isVisible),
            "below": .bool(preview.positionBelowText),
            "large": .bool(preview.largeMedia),
            "revision": .int(revision),
        ])
    }

    public static func link(address: String, title: String, preview: EditImageCanvasLinkPreview?, visible: Bool, below: Bool, large: Bool) -> EditImageCanvasLink? {
        guard var link = EditImageCanvasLink(address: address, title: title) else { return nil }
        if var preview {
            preview.isVisible = visible
            preview.positionBelowText = below
            preview.largeMedia = large
            link.preview = preview
        }
        return link
    }

    public static func make(context: any AccountContextProtocol, existing: EditImageCanvasLink?, completion: @escaping (EditImageCanvasLink) -> Void) -> (libraries: LoomLibraries, images: LoomImageSource) {
        let libraries = LoomLibraries([LoomTelegramLibraries.storyLink])
        let images = LoomImagePipeline()
        let account = context.account
        let dark = existing?.usesDarkPreview ?? false
        let initialURL = existing.map { url($0.url) } ?? ""
        let initialPreview = existing?.preview
        var previews: [String: EditImageCanvasLinkPreview] = [:]
        var rendered: [String: CGImage] = [:]
        var revision = 0
        var imageSerial = 0
        var lastImage: (key: String, value: Value)?
        var completed = false

        images.register("storylink:") { name, _, _, deliver in
            deliver(rendered[name], true)
            return nil
        }

        libraries.implement("storyLink.url") { args in
            .string(url(args.first?.text ?? ""))
        }

        libraries.implementSource("storyLink.preview") { args, _, update in
            let target = args.first?.text ?? ""
            guard !target.isEmpty else {
                update(.null)
                return {}
            }
            func publish(_ preview: EditImageCanvasLinkPreview?) {
                revision += 1
                if let preview { previews[target] = preview } else { previews.removeValue(forKey: target) }
                update(record(preview, url: target, revision: revision))
            }
            if target == initialURL, let initialPreview {
                publish(initialPreview)
                return {}
            }
            let signal = .single(target) |> delay(0.45, queue: .mainQueue()) |> mapToSignal { target in
                storyLinkWebpagePreview(account: account, url: target)
            } |> deliverOnMainQueue
            let disposable = signal.start(next: { preview in
                publish(preview)
            })
            return { disposable.dispose() }
        }

        libraries.implement("storyLink.image") { args in
            guard args.count >= 6 else { return .null }
            let address = args[0].text
            let key = [address, args[1].text, args[2].text, args[3].text, args[4].text, args[5].text].joined(separator: "\u{1}")
            if let last = lastImage, last.key == key { return last.value }
            guard let preview = previews[url(address)],
                  let link = link(address: address, title: args[1].text, preview: preview, visible: args[2].isTruthy, below: args[3].isTruthy, large: args[4].isTruthy),
                  let image = link.previewImage(width: 284, dark: dark) else {
                lastImage = (key, .null)
                return .null
            }
            imageSerial += 1
            let name = "storylink:\(imageSerial)"
            rendered = [name: image]
            let label = [preview.site, preview.headline, preview.summary].filter { !$0.isEmpty }.joined(separator: ". ")
            let value: Value = .record(["name": .string(name), "width": .int(image.width / 2), "height": .int(image.height / 2), "label": .string(label)])
            lastImage = (key, value)
            return value
        }

        libraries.implementAction("storyLink.done") { args, _ in
            guard args.count >= 5, !completed else { return }
            let address = args[0].text
            guard let link = link(address: address, title: args[1].text, preview: previews[url(address)], visible: args[2].isTruthy, below: args[3].isTruthy, large: args[4].isTruthy) else { return }
            completed = true
            completion(link)
        }

        return (libraries, images)
    }
}

private func storyLinkWebpagePreview(account: Account, url: String) -> Signal<EditImageCanvasLinkPreview?, NoError> {
    return webpagePreview(account: account, urls: [url])
        |> filter { $0 != .progress }
        |> take(1)
        |> timeout(8, queue: .mainQueue(), alternate: .single(.result(nil)))
        |> mapToSignal { result -> Signal<EditImageCanvasLinkPreview?, NoError> in
            guard case let .result(resolved?) = result, case let .Loaded(content) = resolved.webpage.content else { return .single(nil) }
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
            let reference = ImageMediaReference.webPage(webPage: WebpageReference(resolved.webpage), media: image)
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
}
