import ImageDecodeXPC
import Foundation
import SwiftSignalKit
import DocumentXPC
import InstantPageCore
import Postbox
import TelegramCore
import TelegramContext

public func markdownWebpage(context: any AccountContextProtocol, file: FileMediaReference) -> Signal<(webPage: TelegramMediaWebpage, fileURL: URL)?, NoError> {
    guard #available(macOS 12.0, *) else {
        return .single(nil)
    }
    return Signal { subscriber in
        guard let path = context.engine.resources.completedResourceStoragePath(id: EngineMediaResource.Id(file.media.resource.id)),
              let data = MediaBoxContent.read(path: path),
              data.count <= DocumentTextPolicy.maximumInputBytes else {
            subscriber.putNext(nil)
            subscriber.putCompletion()
            return EmptyDisposable
        }
        let fileURL = URL(fileURLWithPath: path)
        let imported: Signal<DocumentPreparedMarkdown?, NoError> = Signal { subscriber in
            let request = DocumentClient.fast.importPreparedMarkdown(data: data) { value in
                subscriber.putNext(value)
                subscriber.putCompletion()
            }
            return ActionDisposable { request.cancel() }
        }
        return (imported |> map { value -> (webPage: TelegramMediaWebpage, fileURL: URL)? in
            guard let value, let article = markdownArticle(context: context, prepared: value, documentURL: fileURL, link: nil) else { return nil }
            return (markdownWebpage(article: article, file: file.media, fileURL: fileURL), fileURL)
        }).start(next: { subscriber.putNext($0) }, completed: { subscriber.putCompletion() })
    } |> runOn(Queue.concurrentDefaultQueue())
}

@available(macOS 12.0, *)
public func markdownInstantPage(context: any AccountContextProtocol, text: String, documentURL: URL, link: ((String) -> String?)? = nil) -> Signal<InstantPage?, NoError> {
    return Signal { subscriber in
        guard text.utf8.count <= DocumentTextPolicy.maximumInputBytes else {
            subscriber.putNext(nil)
            subscriber.putCompletion()
            return EmptyDisposable
        }
        let imported: Signal<DocumentPreparedMarkdown?, NoError> = Signal { subscriber in
            let request = DocumentClient.fast.importPreparedMarkdown(data: Data(text.utf8)) { value in
                subscriber.putNext(value)
                subscriber.putCompletion()
            }
            return ActionDisposable { request.cancel() }
        }
        return (imported |> map { value -> InstantPage? in
            value.flatMap { markdownArticle(context: context, prepared: $0, documentURL: documentURL, link: link) }
        }).start(next: { subscriber.putNext($0) }, completed: { subscriber.putCompletion() })
    } |> runOn(Queue.concurrentDefaultQueue())
}

@available(macOS 12.0, *)
private func markdownArticle(context: any AccountContextProtocol, prepared: DocumentPreparedMarkdown, documentURL: URL, link: ((String) -> String?)?) -> InstantPage? {
    guard prepared.markdown.isValid else { return nil }
    let formulas = prepared.formulas.map { formula in
        MarkdownFormulaDescriptor(placeholder: formula.placeholder, latex: formula.latex, block: formula.block) {
            guard let raster = formula.raster, raster.isValid else { return nil }
            return MarkdownFormulaDrawing(size: raster.image.size) { InstantPageFormulaMedia(id: $0, latex: formula.latex, raster: raster) }
        }
    }
    let images = MarkdownArticleImages(
        store: { context.engine.resources.storeResourceData(id: EngineMediaResource.Id($0.id), data: $1) },
        size: { ImageDecodeClient.shared.decodeSynchronously($0, options: ImageDecodeOptions(probeOnly: true))?.originalSize })
    return markdownArticle(from: prepared.markdown, formulas: formulas, documentURL: documentURL, images: images, link: link)
}
