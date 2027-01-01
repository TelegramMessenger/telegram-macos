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

    private static let mounted = NSMapTable<LoomView, ArticleSlides>.weakToWeakObjects()
    private static let document = try? LoomScreenSource.bundled(id: "chat.article.slides", bundle: .module).bundledDocument()

    private weak var view: LoomView?
    private var medias: [InstantPageMedia] = []
    private var slides: [Int: Slide] = [:]

    private init() {}

    public static func of(_ view: AnyObject?) -> ArticleSlides? { (view as? LoomView).flatMap { mounted.object(forKey: $0) } }

    public static func make(frame: CGRect) -> LoomView? {
        let slides = ArticleSlides()
        guard let document else { return nil }
        let view = LoomView(document: document, context: articleEnvironment.context, initialState: ["w": .int(Int(frame.width)), "h": .int(Int(frame.height))], frame: frame,
                            media: { element, _ in slides.slide(element.style.image) }, trust: .app, rendersInitially: false)
        (view.backgroundToken, view.acceptsFocus) = ("clear", false)
        slides.view = view
        mounted.setObject(slides, forKey: view)
        view.horizontalScrollClaim = { [weak view] _ in view?.value(of: "canPage")?.isTruthy == true }
        return view
    }

    private func slide(_ source: String) -> Slide? {
        Int(source.dropFirst("articleSlide:".count)).flatMap { slides[$0] }
    }

    public var cornerRadius: CGFloat = 8 {
        didSet { view?.set("radius", .double(cornerRadius)) }
    }

    public var currentMedia: InstantPageMedia? {
        guard let page = view?.value(of: "page")?.asInt, medias.indices.contains(page) else { return nil }
        return medias[page]
    }

    public func select(_ index: Int) {
        view?.handle("select", [.int(index)])
        view?.updateNow()
    }

    public func configure(medias next: [InstantPageMedia], context: any AccountContextProtocol, config: Configuration, size: NSSize) {
        var previous = slides
        slides.removeAll()
        medias = next.filter { media in
            guard let (parent, parameters) = config(EngineMedia(media.media), size, media.index, false) else { return false }
            let slide = previous.removeValue(forKey: media.index) ?? ChatMessageContentHooks.makeMediaView(CGRect(origin: .zero, size: size)).map {
                Slide($0.view, $0, followsAncestorMotion: true, clean: { $0.clear() })
            }
            slide?.content.update(with: EngineMedia(media.media), size: size, context: context, parent: parent, parameters: parameters,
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
        view?.handle("configure", [.list(medias.map { .int($0.index) })])
        view?.updateNow()
    }
}
