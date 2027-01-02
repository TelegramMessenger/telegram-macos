import Foundation; import ChatCore
import PlatformServices
import InstantPageRendering
import LoomUI
import InputDataUI
import TelegramContext
import TelegramCore

public final class ArticleSlides {
    private typealias Slide = ArticleAttachment<any ChatMediaHostView>
    public typealias Configuration = (EngineMedia, CGSize, Int, Bool) -> (parent: EngineMessage, parameters: ChatMediaLayoutParameters)?

    private static let document = try? LoomScreenSource.bundled(id: "chat.article.slides", bundle: .module).bundledDocument()

    private(set) var page: LoomApplicationPage!
    private var medias: [InstantPageMedia] = []
    private var slides: [Int: Slide] = [:]

    public var view: any LoomPageView { page.platformView }

    public init?(frame: CGRect) {
        guard let document = Self.document else { return nil }
        page = LoomApplicationPage(id: "chat.article.slides", document: document, context: articleEnvironment.context, initialState: ["w": .int(Int(frame.width)), "h": .int(Int(frame.height))],
                                   frame: frame, media: { [weak self] element, _ in self?.slide(element.style.image) }, trust: .app)
        guard page.platformView != nil else { return nil }
        (view.backgroundToken, view.acceptsFocus) = ("clear", false)
        view.horizontalScrollClaim = { [weak page] _ in page?.value(of: "canPage")?.isTruthy == true }
        page.startSources()
    }

    private func slide(_ source: String) -> Slide? {
        Int(source.dropFirst("articleSlide:".count)).flatMap { slides[$0] }
    }

    public var cornerRadius: CGFloat = 8 {
        didSet { page.set(["radius": .double(cornerRadius)]) }
    }

    public var currentMedia: InstantPageMedia? {
        guard let index = page.value(of: "page")?.asInt, medias.indices.contains(index) else { return nil }
        return medias[index]
    }

    public func select(_ index: Int) {
        page.handle("select", [.int(index)])
        view.updateNow()
    }

    public func configure(medias next: [InstantPageMedia], context: any AccountContextProtocol, config: Configuration, size: NSSize) {
        var previous = slides
        slides.removeAll()
        medias = next.filter { media in
            let value = EngineMedia(media.media)
            guard let (parent, parameters) = config(value, size, media.index, false) else { return false }
            let slide = previous.removeValue(forKey: media.index) ?? ChatMessageContentHooks.makeMediaView(CGRect(origin: .zero, size: size)).map {
                Slide($0.view, $0, followsAncestorMotion: true, clean: { $0.clear() })
            }
            slide?.content.update(with: value, size: size, context: context, parent: parent, parameters: parameters,
                                  spoiler: parameters.forceSpoiler, payAmount: nil, squareCorners: cornerRadius <= 0, isFile: false)
            slide?.content.view.setFrameSize(size)
            slides[media.index] = slide
            return true
        }
        previous.values.forEach(remove)
        publish()
    }

    public func clean() {
        let previous = slides
        medias = []
        slides.removeAll()
        publish()
        previous.values.forEach(remove)
    }

    private func remove(_ slide: Slide) {
        slide.content.clear()
        slide.content.view.removeFromSuperview()
    }

    private func publish() {
        page.handle("configure", [.list(medias.map { .int($0.index) }), .list(slides.keys.map { .int($0) })])
        view.updateNow()
    }
}
