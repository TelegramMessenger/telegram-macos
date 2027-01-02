import Foundation
import LoomApp; import LoomCore
import LoomUI

public enum ThemeInk: String, CaseIterable {
    case avatar = "theme.avatar-backdrop"
    case avatarStill = "theme.avatar-still"
    case cameraInset = "theme.camera-inset"
    case editorButton = "theme.editor-button"
    case collectible = "theme.collectible-canvas"
    case bubble = "theme.message-bubble"
    case badge = "theme.text-badge"
    case preview = "theme.media-preview"
    case poll = "theme.poll-percentage"
    case storyCollage = "theme.story-collage"
    case storyLink = "theme.story-link"
    case topicIcon = "theme.topic-icon"
    case fileExtension = "theme.file-extension"
    case qrCode = "theme.qr-code"
    case chatPreview = "theme.chat-preview"
    case monochromeIcon = "theme.monochrome-icon"
    case textPage = "theme.text-page"

    private static let lock = NSLock()
    private static var overrides: [ThemeInk: Document] = [:]
    private static var revision = 0
    private static let documents = Dictionary(uniqueKeysWithValues: allCases.map { item -> (ThemeInk, Document) in
        guard let url = Bundle.module.url(forResource: item.rawValue, withExtension: "loomb", subdirectory: "Loom"),
              let data = try? Data(contentsOf: url), let document = try? Document(data: data, limits: .bundled) else {
            preconditionFailure("Invalid bundled \(item.rawValue) document")
        }
        return (item, document)
    })

    public static func refresh(_ resolver: LoomScreenResolver, contracts: Set<String>) {
        var next: [ThemeInk: Document] = [:]
        for (item, document) in documents where contracts.contains(document.meta["artwork"]?.text ?? "") {
            next[item] = resolver.resolve(id: item.rawValue, bundled: document).0
        }
        lock.withLock {
            overrides = next
            revision &+= 1
        }
    }

    package static var generation: Int { lock.withLock { revision } }

    public func dimensions(state: [String: Value]) -> CGSize? {
        renderIfPossible(state: state, theme: .light) { $0.size }
    }

    public func bitmap(_ source: LoomPixelImage, state: [String: Value]) -> LoomPixelImage? {
        var theme = LoomTheme.light
        theme.imageScale = 1
        guard let space = LoomColorSpace(name: LoomColorSpace.sRGB) else { return nil }
        return renderIfPossible(state: state, theme: theme, images: ["source": source]) { $0.renderedImage(scale: 1, colorSpace: space) }
    }

    public func image(state: [String: Value], theme: LoomTheme, images: [String: LoomPixelImage] = [:], scale: CGFloat) -> LoomPixelImage? {
        renderIfPossible(state: state, theme: theme, images: images) { $0.renderedImage(scale: scale, colorSpace: deviceColorSpace) }
    }

    package func render<Result>(state: [String: Value], theme: LoomTheme, _ make: (LoomPictureDrawing.Page) -> Result?) -> Result {
        renderIfPossible(state: state, theme: theme, make)!
    }

    public func renderIfPossible<Result>(state: [String: Value], theme: LoomTheme, images: [String: LoomPixelImage] = [:], labels: [String: LoomCoreTextBackend.Label] = [:], size: CGSize = CGSize(width: CGFloat.infinity, height: CGFloat.infinity), _ make: (LoomPictureDrawing.Page) -> Result?) -> Result? {
        func render(_ document: Document, trust: LoomTrust) -> Result? {
            let viewport = size.width.isFinite && size.height.isFinite ? size :
                LoomLayerHost(document: document, theme: theme, initialState: state, trust: trust, startsSources: false, rendersInitially: false).fittingSize(for: size)
            let ink = LoomPictureDrawing.Page(document: document, trust: trust)
            ink.prepare(state: state, size: viewport, theme: theme, images: images, labels: labels)
            guard trust == .app || ink.size == size || (ink.size.width <= 512 && ink.size.height <= 512) else { return nil }
            return make(ink)
        }
        let candidate = Self.lock.withLock { Self.overrides[self] }
        return candidate.flatMap { render($0, trust: .user) } ?? render(Self.documents[self]!, trust: .app)
    }
}
