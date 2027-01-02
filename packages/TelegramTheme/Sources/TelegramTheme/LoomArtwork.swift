import Foundation
import LoomApp; import LoomCore
import LoomUI
import PlatformServices
import SwiftSignalKit

public enum LoomArtwork {
    private struct Prepared {
        let document: Document
        let trust: LoomTrust
        let day: LoomTheme
        let night: LoomTheme
    }

    private static let lock = NSLock()
    private static var prepared: [String: Prepared] = [:]
    private static var resolver: LoomScreenResolver?
    private static var style: ((String, LoomUIContext, Document, LoomScreenOrigin) -> LoomUIContext)?
    private static var isDark: () -> Bool = { false }

    public static func install(_ resolver: LoomScreenResolver, isDark: @escaping () -> Bool, style: @escaping (String, LoomUIContext, Document, LoomScreenOrigin) -> LoomUIContext) {
        self.resolver = resolver
        self.style = style
        lock.lock()
        self.isDark = isDark
        prepared.removeAll()
        lock.unlock()
    }

    private static func resolve(_ id: String, _ document: Document) -> Prepared {
        lock.lock()
        let cached = prepared[id]
        lock.unlock()
        if let cached { return cached }
        let builtin = Prepared(document: document, trust: .app, day: .light, night: .dark)
        guard Thread.isMainThread, let resolver, let style else { return builtin }
        let (resolved, origin) = resolver.resolve(id: id, bundled: document)
        let trust: LoomTrust
        switch origin {
        case .skin, .override, .userPrelude: trust = .user
        case .userPreludeFallback: return builtin
        default: trust = .app
        }
        func styled(_ theme: LoomTheme) -> LoomTheme {
            style(id, LoomUIContext(theme: theme, localize: { $0 }), resolved, origin).theme
        }
        let value = Prepared(document: resolved, trust: trust, day: styled(.light), night: styled(.dark))
        lock.lock()
        prepared[id] = value
        lock.unlock()
        return value
    }

    public static func host(_ id: String, document: Document, state: [String: Value], size: CGSize, scale: CGFloat, images: LoomImageSource? = nil, rendersInitially: Bool = true, hostTextRegistry: LoomHostText? = nil, colors: [String: LoomColor] = [:]) -> LoomLayerHost {
        let value = resolve(id, document)
        lock.lock()
        let dark = isDark
        lock.unlock()
        var theme = dark() ? value.night : value.day
        theme.colors.merge(colors) { _, next in next }
        let context = LoomUIContext(theme: theme, localize: { $0 })
        return LoomLayerHost(document: value.document, context: context, initialState: state, size: size, images: images, trust: value.trust, scale: scale, startsSources: false, rendersInitially: rendersInitially, hostTextRegistry: hostTextRegistry)
    }

    private static let documents = PlatformCache<NSString, DocumentBox>()
    private final class DocumentBox {
        let document: Document
        let idle = Atomic<[LoomPictureDrawing.Page]>(value: [])
        init(_ document: Document) { self.document = document }
    }

    public static func document(_ id: String, bundle: Bundle) -> Document? { box(id, bundle: bundle)?.document }

    private static func box(_ id: String, bundle: Bundle) -> DocumentBox? {
        let key = (bundle.bundlePath + "/" + id) as NSString
        if let cached = documents.object(forKey: key) { return cached }
        guard let url = bundle.url(forResource: id, withExtension: "loomb", subdirectory: "Loom"),
              let data = try? Data(contentsOf: url), let document = try? Document(data: data, limits: .bundled) else { return nil }
        let box = DocumentBox(document)
        documents.setObject(box, forKey: key)
        return box
    }

    public static func drawing(_ id: String, bundle: Bundle, state: [String: Value], size: CGSize, images: [String: LoomPixelImage] = [:], scale: CGFloat, space: LoomColorSpace, over previous: LoomPixelImage? = nil, clearing: [String: Value] = [:]) -> LoomPixelImage? {
        guard let box = box(id, bundle: bundle) else { return nil }
        var known: LoomPictureDrawing.Page?
        _ = box.idle.modify { known = $0.last; return Array($0.dropLast()) }
        let ink = known ?? LoomPictureDrawing.Page(document: box.document)
        ink.prepare(state: state, size: size, theme: .light, images: images)
        defer {
            if !images.isEmpty { ink.prepare(state: clearing, size: size, theme: .light) }
            _ = box.idle.modify { Array($0.prefix(1)) + [ink] }
        }
        return ink.renderedImage(scale: scale, colorSpace: space, over: previous)
    }

    public static func image(of host: LoomLayerHost, space: LoomColorSpace) -> LoomPixelImage? {
        #if canImport(QuartzCore) && !LOOM_PORTABLE
        return LoomLayerSnapshot.image(of: host, space: space)
        #else
        return host.view.snapshotImage(scale: host.scale)
        #endif
    }

    public static func image(_ id: String, bundle: Bundle, state: [String: Value], colors: [String: LoomColor] = [:], images: LoomImageSource? = nil, scale: CGFloat, space: LoomColorSpace) -> LoomPixelImage? {
        guard let document = document(id, bundle: bundle) else { return nil }
        let host = host(id, document: document, state: state, size: .zero, scale: scale, images: images, rendersInitially: false, colors: colors)
        func render(_ host: LoomLayerHost) -> LoomPixelImage? {
            host.sizesToFit = true
            host.updateNow()
            return image(of: host, space: space)
        }
        if let output = render(host) { return output }
        var theme = LoomTheme.light
        theme.colors.merge(colors) { _, next in next }
        return render(LoomLayerHost(document: document, theme: theme, initialState: state, images: images, trust: .app, scale: scale, startsSources: false, rendersInitially: false))
    }
}
