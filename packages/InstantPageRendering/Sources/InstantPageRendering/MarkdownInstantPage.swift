import Foundation
import SwiftSignalKit
import DocumentXPC
import TelegramCore
import TelegramContext

public func markdownWebpage(context: any AccountContextProtocol, file: FileMediaReference) -> Signal<(webPage: TelegramMediaWebpage, fileURL: URL)?, NoError> {
    guard #available(macOS 12.0, *) else {
        return .single(nil)
    }
    return Signal { subscriber in
        guard let path = context.engine.resources.completedResourceStoragePath(id: EngineMediaResource.Id(file.media.resource.id)),
              let data = EngineMediaResource.ResourceData(path: path, availableSize: file.media.size ?? 0, isComplete: true).read() else {
            subscriber.putNext(nil)
            subscriber.putCompletion()
            return EmptyDisposable
        }
        let fileURL = URL(fileURLWithPath: path)
        return markdownArticle(data, documentURL: fileURL, link: nil).start(next: { article in
            subscriber.putNext(article.map { ($0.webpage(file: file.media, fileURL: fileURL), fileURL) })
        }, completed: { subscriber.putCompletion() })
    } |> runOn(Queue.concurrentDefaultQueue())
}

@available(macOS 12.0, *)
public func markdownInstantPage(text: String, documentURL: URL, link: ((String) -> String?)? = nil) -> Signal<InstantPage?, NoError> {
    markdownArticle(Data(text.utf8), documentURL: documentURL, link: link) |> map { $0?.page } |> runOn(Queue.concurrentDefaultQueue())
}

@available(macOS 12.0, *)
private func markdownArticle(_ source: Data, documentURL: URL, link: ((String) -> String?)?) -> Signal<MarkdownArticle?, NoError> {
    Signal { subscriber in
        guard source.count <= DocumentTextPolicy.maximumInputBytes else {
            subscriber.putNext(nil)
            subscriber.putCompletion()
            return EmptyDisposable
        }
        let request = DocumentClient.fast.importMarkdownArticle(data: source) { article in
            subscriber.putNext(article.flatMap { MarkdownArticle.read($0, documentURL: documentURL, link: link) })
            subscriber.putCompletion()
        }
        return ActionDisposable { request.cancel() }
    }
}
