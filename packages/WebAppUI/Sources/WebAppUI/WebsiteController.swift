import ImageDecodeXPC; import LoomCore
import Foundation
import WebKit
import LoomUI
import SwiftSignalKit
import TelegramContext
import Strings

private var faviconCache: [String: LoomPixelImage] = [:]

func fetchFavicon(context: any AccountContextProtocol, url: String, size: CGSize) -> Signal<LoomPixelImage?, NoError> {
    if let icon = faviconCache[url] {
        return .single(icon)
    }
    let cacheKey = url
    let proxyServerHost = context.appConfiguration.getStringValue("ton_proxy_address", orElse: "magic.org")
    let mapped = mapTonUrl(url, proxyServerHost: proxyServerHost, context: context)
    return context.engine.resources.httpData(url: mapped)
    |> map(Optional.init)
    |> `catch` { _ -> Signal<Data?, NoError> in .single(nil) }
    |> deliverOn(Queue(queue: ImageDecodeClient.synchronousQueue))
    |> mapToSignal { data -> Signal<LoomPixelImage?, NoError> in
        data.map { BrowserHooks.shared.importFavicon($0, size, System.backingScale, mapped.lowercased().contains(".svg")) } ?? .single(nil)
    }
    |> beforeNext { image in
        guard let image else { return }
        Queue.mainQueue().async {
            if faviconCache.count >= 256 { faviconCache.removeAll() }
            faviconCache[cacheKey] = image
        }
    }
}

func tonProxyUrl(_ url: URL, proxyServerHost: String) -> URL? {
    guard let source = URLComponents(url: url, resolvingAgainstBaseURL: true), let host = source.host, !host.isEmpty else { return nil }
    let mappedHost = host.replacingOccurrences(of: "-", with: "-h").replacingOccurrences(of: ".", with: "-d")
    var mapped = URLComponents(string: "https://\(mappedHost).\(proxyServerHost)")
    mapped?.percentEncodedPath = source.percentEncodedPath
    mapped?.percentEncodedQuery = source.percentEncodedQuery
    return mapped?.url
}

private func mapTonUrl(_ url: String, proxyServerHost: String, context: any AccountContextProtocol) -> String {
    guard case .tonsite = AppActions.perform(.browserClassifyLink, context, url) ?? .other,
          let mapped = URL(string: url).flatMap({ tonProxyUrl($0, proxyServerHost: proxyServerHost) }) else {
        return url
    }
    return mapped.absoluteString
}

final class TonSchemeHandler: NSObject, WKURLSchemeHandler {
    private final class PendingTask {
        public let sourceTask: any WKURLSchemeTask
        public var urlSessionTask: URLSessionTask?
        public let isCompleted = Atomic<Bool>(value: false)

        public init(proxyServerHost: String, sourceTask: any WKURLSchemeTask) {
            self.sourceTask = sourceTask
            let requestUrl = sourceTask.request.url
            guard let mappedUrl = requestUrl.flatMap({ tonProxyUrl($0, proxyServerHost: proxyServerHost) }) else {
                _ = self.isCompleted.swap(true)
                sourceTask.didFailWithError(URLError(.badURL))
                return
            }
            let isCompleted = self.isCompleted
            self.urlSessionTask = URLSession.shared.dataTask(with: URLRequest(url: mappedUrl)) { data, response, error in
                if isCompleted.swap(true) { return }
                if let error {
                    sourceTask.didFailWithError(error)
                } else {
                    if let response {
                        let delivered = (response as? HTTPURLResponse).flatMap { http in
                            requestUrl.flatMap {
                                HTTPURLResponse(url: $0, statusCode: http.statusCode, httpVersion: "HTTP/1.1", headerFields: http.allHeaderFields as? [String: String] ?? [:])
                            }
                        } ?? response
                        sourceTask.didReceive(delivered)
                    }
                    if let data { sourceTask.didReceive(data) }
                    sourceTask.didFinish()
                }
            }
            self.urlSessionTask?.resume()
        }

        public func cancel() {
            guard let urlSessionTask = self.urlSessionTask else { return }
            self.urlSessionTask = nil
            if !self.isCompleted.swap(true), urlSessionTask.state == .running || urlSessionTask.state == .suspended {
                urlSessionTask.cancel()
            }
        }
    }

    private let proxyServerHost: String
    private var pendingTasks: [PendingTask] = []

    init(proxyServerHost: String) {
        self.proxyServerHost = proxyServerHost
    }

    func webView(_ webView: WKWebView, start urlSchemeTask: any WKURLSchemeTask) {
        pendingTasks.append(PendingTask(proxyServerHost: proxyServerHost, sourceTask: urlSchemeTask))
    }

    func webView(_ webView: WKWebView, stop urlSchemeTask: any WKURLSchemeTask) {
        if let index = pendingTasks.firstIndex(where: { $0.sourceTask === urlSchemeTask }) {
            pendingTasks.remove(at: index).cancel()
        }
    }
}

let videoSource = """
function disableWebkitEnterFullscreen(videoElement) {
  if (videoElement && videoElement.webkitEnterFullscreen) {
    Object.defineProperty(videoElement, 'webkitEnterFullscreen', { value: undefined });
  }
}
function disableFullscreenOnExistingVideos() {
  document.querySelectorAll('video').forEach(disableWebkitEnterFullscreen);
}
function handleMutations(mutations) {
  mutations.forEach((mutation) => {
    if (mutation.addedNodes && mutation.addedNodes.length > 0) {
      mutation.addedNodes.forEach((newNode) => {
        if (newNode.tagName === 'VIDEO') { disableWebkitEnterFullscreen(newNode); }
        if (newNode.querySelectorAll) { newNode.querySelectorAll('video').forEach(disableWebkitEnterFullscreen); }
      });
    }
  });
}
disableFullscreenOnExistingVideos();
const observer = new MutationObserver(handleMutations);
observer.observe(document.body, { childList: true, subtree: true });
function disconnectObserver() { observer.disconnect(); }
"""
