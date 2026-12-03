import Cocoa
import InputDataUI
import LocalAnimations
import LoomCore
import LoomTelegram
import LoomUI
import SwiftSignalKit
import TelegramContext
import TGUIKit

struct SaveNoticeCaption {
    let text: NSAttributedString
    let onReveal: () -> Void
}

enum SaveModalLoomLibrary {
    static func make(caption: SaveNoticeCaption?) -> LoomLibraries {
        let libraries = LoomLibraries([LoomTelegramLibraries.saveNotice])
        libraries.implementSource("saveNotice.caption") { _, _, update in
            var spans: [Value] = []
            if let attributed = caption?.text {
                attributed.enumerateAttribute(.link, in: NSRange(location: 0, length: attributed.length)) { link, range, _ in
                    var span: [String: Value] = ["text": .string(attributed.attributedSubstring(from: range).string)]
                    if link != nil {
                        span["link"] = .string(String(range.location))
                        span["color"] = .string("#2481cc")
                    }
                    spans.append(.record(span))
                }
            }
            update(.list(spans))
            return {}
        }
        libraries.implementAction("saveNotice.reveal") { args, _ in
            guard let caption, let id = args.first?.asString, let index = Int(id),
                  index >= 0, index < caption.text.length,
                  caption.text.attribute(.link, at: index, effectiveRange: nil) != nil else { return }
            caption.onReveal()
        }
        return libraries
    }

    static func present(for window: Window, context: any AccountContextProtocol, animation: LocalAnimatedSticker, caption: SaveNoticeCaption?, duration: Double) -> Signal<Void, NoError> {
        return Signal<Void, NoError> { [weak window] subscriber in
            var closeNotice: () -> Void = {}
            var native: [String: Any] = [:]
            if let caption {
                native["caption"] = caption
            }
            guard let window, let controller = LoomScreens.controller(
                "gallery.save",
                context: context,
                state: ["animation": .string(animation.rawValue)],
                native: native,
                onResult: { _ in closeNotice() }
            ) as? LoomScreenController else {
                subscriber.putCompletion()
                return EmptyDisposable
            }
            let size = NSSize(width: 200, height: 200)
            controller.loadViewIfNeeded(NSRect(origin: .zero, size: size))
            controller.view.autoresizingMask = []
            //TODOLOOM(K-045)
            guard let notice = LoomModalView.present(
                controller.view,
                size: size,
                for: window,
                style: .init(dim: nil, shadow: false),
                appear: .scaleCenter,
                key: controller.screenId,
                options: [.contentBelowBackground, .redirectMouseAfterClosing]
            ) else {
                subscriber.putCompletion()
                return EmptyDisposable
            }
            closeNotice = { [weak notice] in notice?.close() }
            let timer = (Signal<Void, NoError>.single(()) |> delay(duration, queue: .mainQueue())).start(completed: {
                controller.handle("dismiss")
                subscriber.putCompletion()
            })
            return ActionDisposable {
                timer.dispose()
                Queue.mainQueue().async { controller.handle("dismiss") }
            }
        } |> runOn(.mainQueue())
    }
}

public func showSaveModal(for window: Window, context: any AccountContextProtocol, animation: LocalAnimatedSticker, shouldBlur: Bool = true, text: NSAttributedString? = nil, onReveal: @escaping () -> Void = {}, delay: Double) -> Signal<Void, NoError> {
    let caption = text.map { SaveNoticeCaption(text: $0, onReveal: onReveal) }
    return SaveModalLoomLibrary.present(for: window, context: context, animation: animation, caption: caption, duration: delay)
}
