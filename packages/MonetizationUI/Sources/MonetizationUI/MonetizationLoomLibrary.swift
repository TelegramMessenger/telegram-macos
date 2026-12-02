import Cocoa
import ChatModeTypes
import InputDataUI
import LoomCore
import LoomTelegram
import LoomUI
import Postbox
import SwiftSignalKit
import TelegramContext
import TelegramTheme
import TGUIKit

public enum MonetizationLoomLibrary {
    public static func make(context: (any AccountContextProtocol)? = nil, message: Message? = nil, interactions: (any ChatInteractionProtocol)? = nil) -> LoomLibraries {
        let libraries = LoomLibraries([LoomTelegramLibraries.monetization])
        libraries.implement("monetization.adInfoSpans") { args in
            let markdown = LoomMarkdown.parse(args.first?.text ?? "")
            let text = markdown.string as NSString
            var spans: [Value] = []
            var offset = 0
            for (range, target) in markdown.links {
                let start = min(range.location, text.length)
                let end = min(NSMaxRange(range), text.length)
                if offset < start {
                    spans.append(.string(text.substring(with: NSRange(location: offset, length: start - offset))))
                }
                if start < end {
                    spans.append(.record(["text": .string(text.substring(with: NSRange(location: start, length: end - start))), "link": .string(target), "size": .int(14), "weight": .string("medium")]))
                }
                offset = max(offset, end)
            }
            if offset < text.length {
                spans.append(.string(text.substring(from: offset)))
            }
            return .list(spans)
        }
        let request = AdMenuRequest()
        libraries.implementAction("monetization.showAdMenu") { [weak context, weak interactions] _, call in
            guard let context, let message, let interactions,
                  let view = call.origin as? LoomView, let anchor = view.activeElement,
                  let screen = LoomScreenController.owner(of: view), screen.account === context,
                  let host = screen.hostModal else { return }
            let items = (AppActions.perform(.monetizationAdMenuItems, context, (message, interactions)) ?? .single([])) |> take(1) |> deliverOnMainQueue
            request.disposable.set(items.start(next: { [weak view, weak host, weak anchor] items in
                guard let view, let anchor, view.activeElement === anchor, let host, let window = host.modal?.window,
                      activeModalControllers(for: window).last === host else { return }
                view.showMenu(items)
            }))
        }
        return libraries
    }

    public static func buttonTheme() -> ModalViewController.Theme {
        let background = theme.colors.background
        return .init(background: background, grayForeground: background, activeBackground: background, listBackground: background)
    }

    private final class AdMenuRequest {
        let disposable = MetaDisposable()

        deinit {
            disposable.dispose()
        }
    }
}
