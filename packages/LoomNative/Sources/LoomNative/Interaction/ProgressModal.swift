import AppKit
import SwiftSignalKit

public enum ProgressModalExternal {
    public static var presentLegacyText: ((Window, String, String?, String?, PresentationTheme, Bool, ((String) -> Void)?) -> (() -> Void))?

    public static var presentProgress: ((Window, Disposable) -> (() -> Void)?)?
    public static var presentSuccess: ((Window, CGImage, NSColor) -> (() -> Void)?)?
    public static var presentText: ((Window, String, String?, String?, PresentationTheme, Bool, ((String) -> Void)?) -> (() -> Void)?)?
}

public func showModalProgress<T, E>(signal:Signal<T,E>, for window:Window, disposeAfterComplete: Bool = true, timeout: Double = 1.0, shouldPresent: @escaping () -> Bool = { true }) -> Signal<T,E> {
    return Signal { subscriber in
        var signal = signal |> deliverOnMainQueue
        let beforeDisposable = DisposableSet()
        var closeModal: (() -> Void)?
        var finished = false
        let dismiss: () -> Void = {
            let run = {
                guard !finished else { return }
                finished = true
                let close = closeModal
                closeModal = nil
                close?()
            }
            if Thread.isMainThread {
                run()
            } else {
                Queue.mainQueue().async(run)
            }
        }
        func presentation(after delay: Double) -> Signal<Void, Void> {
            return (Signal<Void, Void>.single(Void()) |> SwiftSignalKit.delay(delay, queue: Queue.mainQueue()))
            |> mapToSignal { _ -> Signal<Void, Void> in
                if shouldPresent() {
                    return .single(Void())
                }
                return presentation(after: 0.25)
            }
        }
        let beforeModal: Signal<Void, Void> = presentation(after: timeout)
        beforeDisposable.add(beforeModal.startStandalone(completed: { [weak window] in
            guard !finished, let window else { return }
            closeModal = ProgressModalExternal.presentProgress?(window, beforeDisposable)
        }))
        signal = signal |> afterDisposed {
            dismiss()
        }
        beforeDisposable.add(signal.start(next: { next in
            subscriber.putNext(next)
        }, error: { error in
            subscriber.putError(error)
            if disposeAfterComplete {
                beforeDisposable.dispose()
            }
            dismiss()
        }, completed: {
            subscriber.putCompletion()
            if disposeAfterComplete {
                beforeDisposable.dispose()
            }
            dismiss()
        }))
        return beforeDisposable
    }
}

public func showModalSuccess(for window: Window, icon: CGImage, background: NSColor = presentation.colors.background, delay _delay: Double) -> Signal<Void, NoError> {
    guard let closeModal = ProgressModalExternal.presentSuccess?(window, icon, background) else {
        return .complete()
    }
    return Signal<Void, NoError>({ _ -> Disposable in
        return ActionDisposable {
            if Thread.isMainThread {
                closeModal()
            } else {
                Queue.mainQueue().async { closeModal() }
            }
        }
    }) |> timeout(_delay, queue: Queue.mainQueue(), alternate: Signal<Void, NoError>({ subscriber -> Disposable in
        closeModal()
        subscriber.putCompletion()
        return EmptyDisposable
    }))
}


private final class ProgressTextNotice {
    private static let active = NSMapTable<Window, NSHashTable<ProgressTextNotice>>.weakToStrongObjects()

    private let replacesTextNotices: Bool
    private var close: (() -> Void)?

    init(close: @escaping () -> Void, replacesTextNotices: Bool) {
        self.close = close
        self.replacesTextNotices = replacesTextNotices
    }

    func register(in window: Window) {
        let notices = Self.active.object(forKey: window) ?? NSHashTable<ProgressTextNotice>.weakObjects()
        let replaced = notices.allObjects.filter { replacesTextNotices || $0.replacesTextNotices }
        for notice in replaced {
            notices.remove(notice)
        }
        notices.add(self)
        Self.active.setObject(notices, forKey: window)
        for notice in replaced {
            notice.dismiss()
        }
    }

    func dismiss() {
        let close = self.close
        self.close = nil
        close?()
    }
}

public func showModalText(for window: Window, text: String, title: String? = nil, button: String? = nil, theme: PresentationTheme = presentation, forceDark: Bool = false, onPresented: ((@escaping () -> Void) -> Void)? = nil, callback:((String)->Void)? = nil) {
    showModalText(for: window, text: text, title: title, button: button, theme: theme, forceDark: forceDark, presentLoom: {
        ProgressModalExternal.presentText?(window, text, title, button, theme, forceDark, callback)
    }, onPresented: onPresented, callback: callback)
}

public func showModalText(for window: Window, text: String, title: String? = nil, button: String? = nil, theme: PresentationTheme = presentation, forceDark: Bool = false, presentLoom: () -> (() -> Void)?, replacesTextNotices: Bool = false, onPresented: ((@escaping () -> Void) -> Void)? = nil, callback:((String)->Void)? = nil) {
    let words = (text + " " + (title ?? "")).trimmingCharacters(in: CharacterSet.alphanumerics.inverted)
    let msPerChar: TimeInterval = 60 / 180 / 6
    let showTime = max(min(msPerChar * TimeInterval(words.length), 10), 5)

    guard let close = presentLoom() ?? ProgressModalExternal.presentLegacyText?(window, text, title, button, theme, forceDark, callback) else {
        return
    }
    let notice = ProgressTextNotice(close: close, replacesTextNotices: replacesTextNotices)
    notice.register(in: window)
    onPresented?(close)

    let signal = Signal<Void, NoError>({ _ in
        EmptyDisposable
    }) |> timeout(showTime, queue: Queue.mainQueue(), alternate: Signal<Void, NoError>({ subscriber -> Disposable in
        notice.dismiss()
        subscriber.putCompletion()
        return EmptyDisposable
    }))
    _ = signal.start()
}
