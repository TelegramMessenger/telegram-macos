import Cocoa
import LockdownMode
import LoomCore
import TelegramTheme
import WidgetRenderXPC
import WidgetSandbox

public final class HTMLWidgetSnapshot {
    public static var previewHostFactory: ((String, WidgetTheme, CGFloat, WidgetHost.Options, Renderer) -> WidgetHost?)?
    private struct Request {
        let html: String
        let data: String?
        let width: CGFloat
        let height: CGFloat
        let appearance: HTMLBubbleAppearance
        let locale: String
        let completion: (CGImage?, CGSize) -> Void
    }

    private static var pending: [Request] = []
    private static var active: HTMLWidgetSnapshot?
    private static let maxPendingBytes = 8 << 20
    private static var pendingBytes = 0

    public static func render(html: String, data: String?, width: Int32, height: Int32, presentation: TelegramPresentationTheme, locale: String,
                              completion: @escaping (CGImage?, CGSize) -> Void) {
        precondition(Thread.isMainThread)
        let htmlBytes = html.utf8.count
        let dataBytes = data?.utf8.count ?? 0
        guard LoomPlatform.supportsUntrustedContent, LockdownMode.effectiveRule(for: .miniApps, scope: .extended) != .never,
              htmlBytes > 0, htmlBytes <= HTMLWidgetPayload.maximumHTMLSize, dataBytes <= 64 * 1024,
              pending.count < 64, htmlBytes + dataBytes <= maxPendingBytes - pendingBytes else {
            DispatchQueue.main.async { completion(nil, .zero) }
            return
        }
        pendingBytes += htmlBytes + dataBytes
        pending.append(Request(html: html, data: data, width: width > 0 ? CGFloat(max(1, min(width, 600))) : 360,
                               height: height > 0 ? CGFloat(min(height, 1536)) : 1536,
                               appearance: HTMLBubbleStyle.appearance(theme: presentation, incoming: false), locale: locale, completion: completion))
        startNext()
    }

    private static func startNext() {
        guard active == nil, !pending.isEmpty else { return }
        let request = pending.removeFirst()
        pendingBytes -= request.html.utf8.count + (request.data?.utf8.count ?? 0)
        let snapshot = HTMLWidgetSnapshot()
        active = snapshot
        snapshot.completion = request.completion
        DispatchQueue.main.async { [weak snapshot] in snapshot?.start(request) }
    }

    private var host: WidgetHost?
    private var renderer: RemoteWidgetRenderer?
    private var completion: ((CGImage?, CGSize) -> Void)?

    private func start(_ request: Request) {
        let scheme = request.appearance.dark ? "dark" : "light"
        guard let renderer = TwidgetRemoteRendering.make(theme: scheme, width: request.width) as? RemoteWidgetRenderer else {
            finish(nil)
            return
        }
        renderer.preparesOffscreen = true
        var options = WidgetHost.Options()
        options.context.preview = true
        options.data = WidgetData(chatData: request.data)
        options.locale = HTMLWidgetContext.bcp47(request.locale)
        options.maximumHeight = request.height
        options.asyncValidation = true
        options.sharedValidatorThread = true
        options.startBeforeRendererReady = true
        options.features = HTMLBubbleState.sandboxFeatures
        options.policy = .strict
        options.visible = false
        guard let host = Self.previewHostFactory?(request.html, request.appearance.widgetTheme, request.width, options, renderer) else {
            renderer.destroy()
            finish(nil)
            return
        }
        self.host = host
        self.renderer = renderer
        renderer.onDied = { [weak self] _ in
            DispatchQueue.main.async { [weak self] in self?.finish(nil) }
        }
        renderer.onFrame = { [weak self] _ in self?.scheduleCapture() }
        host.onChange = { [weak self] _ in self?.scheduleCapture() }
        DispatchQueue.main.asyncAfter(deadline: .now() + 12) { [weak self] in self?.finish(nil) }
    }

    private var captureScheduled = false

    private func scheduleCapture() {
        guard !captureScheduled else { return }
        captureScheduled = true
        DispatchQueue.main.async { [weak self] in
            self?.captureScheduled = false
            self?.capture()
        }
    }

    private func capture() {
        guard let host, let renderer else { return }
        let diagnostics = host.diagnostics
        if diagnostics.dead != nil {
            finish(nil)
            return
        }
        let height = ceil(diagnostics.height)
        guard diagnostics.loaded, diagnostics.rendered, diagnostics.firstContentMs != nil,
              height >= 1, height <= 1536 else { return }
        let size = CGSize(width: host.view.frame.width, height: height)
        if host.view.frame.size != size {
            host.view.setFrameSize(size)
        }
        guard let image = renderer.snapshot(), image.size == size,
              let bitmap = image.cgImage(forProposedRect: nil, context: nil, hints: nil),
              let space = bitmap.colorSpace, let data = bitmap.dataProvider?.data,
              let provider = CGDataProvider(data: data),
              let content = CGImage(width: bitmap.width, height: bitmap.height, bitsPerComponent: bitmap.bitsPerComponent,
                                    bitsPerPixel: bitmap.bitsPerPixel, bytesPerRow: bitmap.bytesPerRow, space: space,
                                    bitmapInfo: bitmap.bitmapInfo, provider: provider, decode: nil, shouldInterpolate: true, intent: bitmap.renderingIntent) else { return }
        finish((content, size))
    }

    private func finish(_ result: (CGImage, CGSize)?) {
        guard let completion else { return }
        self.completion = nil
        host?.onChange = nil
        host?.destroy()
        host = nil
        renderer = nil
        Self.active = nil
        completion(result?.0, result?.1 ?? .zero)
        Self.startNext()
    }
}
