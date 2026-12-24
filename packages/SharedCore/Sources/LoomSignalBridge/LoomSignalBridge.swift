import Foundation; import IdentifiedEquatable
import LoomCore; import LoomUI; import SwiftSignalKit

extension HandlerPriority: ValueComparable { public func isValueLess(than rhs: HandlerPriority) -> Bool { rawValue < rhs.rawValue } }

public protocol HostedPage: AnyObject { var pageHost: LoomHost { get } }

public protocol PageStripSource: AnyObject {
    func pageIdentifier(for object: Any) -> String
    func pageFrame(for object: Any) -> CGRect
    func makePage(for identifier: String) -> HostedPage
    func prepare(_ page: HostedPage, for object: Any)
    func pageTransitionBegan()
    func pageSelectionChanged(to index: Int)
    func pageTransitionEnded()
}

public protocol PageStrip: AnyObject {
    var selectedPage: HostedPage? { get }
    var arrangedObjects: [Any] { get set }
    var selectedIndex: Int { get set }
    func install(in host: LoomHost, source: PageStripSource, cacheLimit: Int)
    func invalidatePage(_ identifier: String)
    func animateSelection(to index: Int)
    func completeTransition()
}

public protocol LoomPageFocusing: AnyObject { func firstResponder() -> LoomFocusTarget? }

public extension LoomSpinnerBinding {
    func hold() -> Disposable { ActionDisposable(action: holdToken()) }
    func bind(_ work: Disposable) { bindCancel { work.dispose() } }
    func track<T, E>(_ signal: Signal<T, E>, delay: Double) -> Signal<T, E> {
        delayedProgress(signal, after: delay, immediate: delay == 0) { _ in self.hold() }
    }
}

public func delayedProgress<T, E>(_ signal: Signal<T, E>, after delay: Double, immediate: Bool = false, show: @escaping (@escaping () -> Void) -> Disposable?) -> Signal<T, E> {
    Signal { subscriber in
        let work = MetaDisposable(), presentation = MetaDisposable()
        let present = { presentation.set(show { work.dispose(); presentation.dispose() }) }
        let start: Disposable = (immediate && Thread.isMainThread) ? { present(); return EmptyDisposable }() : (Signal<Void, NoError>.single(()) |> SwiftSignalKit.delay(delay, queue: .mainQueue())).startStandalone(next: present)
        let finish = { start.dispose(); presentation.dispose() }
        work.set((signal |> deliverOnMainQueue).start(next: subscriber.putNext, error: { finish(); subscriber.putError($0) }, completed: { finish(); subscriber.putCompletion() }))
        return ActionDisposable { finish(); work.dispose() }
    }
}

#if os(macOS)
public func deliverOnImageDisplayQueue<T, E>(_ signal: Signal<T, E>) -> Signal<T, E> {
    Signal { subscriber in
        signal.start(next: { v in LoomImagePipeline.deliverOnMain { subscriber.putNext(v) } },
                     error: { e in LoomImagePipeline.deliverOnMain { subscriber.putError(e) } },
                     completed: { LoomImagePipeline.deliverOnMain { subscriber.putCompletion() } })
    }
}

public extension ImageDataTransformation {
    func rendered(_ arguments: TransformImageArguments) -> Signal<TransformImageResult, NoError> {
        Signal { [self] subscriber in
            let request = render(arguments) { result in
                if let result { subscriber.putNext(result) }
                subscriber.putCompletion()
            }
            return ActionDisposable { request.cancel() }
        }
    }
}

public extension LoomImageLoad {
    func display(_ images: Signal<LoomPixelImage?, NoError>) {
        load { update in
            let sub = (images |> deliverOnImageDisplayQueue).start(next: { update($0, false) })
            return LoomImageRequest { sub.dispose() }
        }
    }

    func display(_ signal: Signal<ImageDataTransformation, NoError>, arguments: TransformImageArguments, cached: Signal<TransformImageResult?, NoError> = .single(nil), clear: Bool = true, animate: Bool = false, cacheImage: @escaping (TransformImageResult) -> Void = { _ in }) {
        let protected = preventsCapture
        load { update in
            let results = (protected ? .single(nil) : cached) |> take(1) |> mapToSignal { cached -> Signal<TransformImageResult, NoError> in
                if clear || cached?.image != nil { update(cached?.image, false) }
                if cached?.highQuality == true, cached?.image != nil { return .complete() }
                return signal |> mapToSignal { $0.rendered(arguments) }
            }
            let sub = (results |> deliverOnImageDisplayQueue).start(next: { result in
                guard let image = result.image else { return }
                if !protected { cacheImage(result) }
                update(image, animate)
            })
            return LoomImageRequest { sub.dispose() }
        }
    }
}
#endif
