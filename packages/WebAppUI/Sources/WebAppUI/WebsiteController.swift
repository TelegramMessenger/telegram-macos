import DocumentXPC
import ImageDecodeXPC; import LoomCore
import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif
import LoomUI
import PlatformServices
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
        data.map { importFavicon($0, size: size, allowSVG: mapped.lowercased().contains(".svg")) } ?? .single(nil)
    }
    |> beforeNext { image in
        guard let image else { return }
        Queue.mainQueue().async {
            if faviconCache.count >= 256 { faviconCache.removeAll() }
            faviconCache[cacheKey] = image
        }
    }
}

private func importFavicon(_ data: Data, size: CGSize, allowSVG: Bool) -> Signal<LoomPixelImage?, NoError> {
    Signal { subscriber in
        let importer = DocumentImageImport(faviconSize: size, scale: System.backingScale, allowSVG: allowSVG, client: .fast, preview: { $0.makeImage()?.cgImage })
        importer.load(data) { image in
            subscriber.putNext(image)
            subscriber.putCompletion()
        }
        return ActionDisposable { importer.cancel() }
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

func tonSiteLoader(proxyServerHost: String, session: URLSession = .shared) -> PlatformWebViewSetup.Loader {
    { url, reply in
        guard let mapped = tonProxyUrl(url, proxyServerHost: proxyServerHost) else {
            reply(.failure(URLError(.badURL)))
            return nil
        }
        let task = session.dataTask(with: URLRequest(url: mapped)) { data, response, error in
            guard error == nil, let response = response as? HTTPURLResponse else { return reply(.failure(error ?? URLError(.badServerResponse))) }
            reply(.success(PlatformWebResponse(status: response.statusCode, headers: response.allHeaderFields as? [String: String] ?? [:], body: data ?? Data())))
        }
        task.resume()
        return PlatformBlockObservation(task.cancel)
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
