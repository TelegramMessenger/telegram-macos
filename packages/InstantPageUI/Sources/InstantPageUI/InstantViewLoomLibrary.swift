import Cocoa
import InAppSettings
import InputDataUI
import LoomCore
import LoomTelegram
import LoomUI
import SwiftSignalKit
import TelegramContext
import TelegramUtils

enum InstantViewLoomLibrary {
    private static let pageMedia = "instantView:page:"

    static func make(context: any AccountContextProtocol, presentation: InstantViewWindowPresentation) -> LoomScreenConfiguration {
        let stack = presentation.stack
        return LoomScreenConfiguration(
            libraries: libraries(context: context, stack: stack),
            media: media(stack: stack)
        )
    }

    static func media(stack: InstantPageStack) -> LoomNativeControlFactory {
        return { [weak stack] element, _ in
            let name = element.style.image
            guard name.hasPrefix(pageMedia), let stack else { return nil }
            return stack.control(forKey: String(name.dropFirst(pageMedia.count)))
        }
    }

    static func libraries(context: any AccountContextProtocol, stack: InstantPageStack) -> LoomLibraries {
        let libraries = LoomLibraries([LoomTelegramLibraries.instantView])
        let postbox = context.account.postbox

        libraries.implementSource("instantView.reader") { [weak stack] _, _, update in
            let disposable = stack?.reader.get().start(next: update)
            return { disposable?.dispose() }
        }
        libraries.implementSource("instantView.pages") { [weak stack] _, _, update in
            let disposable = stack?.pages.get().start(next: update)
            return { disposable?.dispose() }
        }
        libraries.implementSource("instantView.serif") { _, _, update in
            let disposable = (ivAppearance(postbox: postbox) |> deliverOnMainQueue).start(next: { appearance in
                update(.bool(appearance.fontSerif))
            })
            return { disposable.dispose() }
        }
        libraries.implementAction("instantView.setSerif") { args, _ in
            guard let enabled = args.first, case let .bool(serif) = enabled else { return }
            _ = updateInstantViewAppearanceSettingsInteractively(postbox: postbox, { $0.withUpdatedFontSerif(serif) }).start()
        }
        libraries.implementAction("instantView.push") { [weak stack] args, _ in
            guard let id = args.first?.asString, let stack, stack.pushOffered(id) else { return }
            stack.window?.orderFront(nil)
            stack.window?.deminiaturize(nil)
        }
        libraries.implementAction("instantView.back") { [weak stack] _, _ in
            stack?.back()
        }
        libraries.implementAction("instantView.share") { [weak stack] _, _ in
            guard let stack, let url = stack.currentPageURL, let window = stack.window else { return }
            AppActions.perform(.instantPageShareLink, context, (url, window))
        }
        libraries.implementAction("instantView.openInBrowser") { [weak stack] args, call in
            guard let stack, let url = stack.currentPageURL,
                  let id = stack.currentPageID, let event = args.first?.asString else { return }
            LinkHooks.shared.openExternalLink(url, false)
            call.send(event, [.string(id)])
        }
        libraries.implementAction("instantView.scroll") { [weak stack] args, _ in
            guard let page = stack?.currentArticle else { return }
            switch args.first?.asString {
            case "up": page.scrollPage(direction: .up)
            case "down": page.scrollPage(direction: .down)
            default: break
            }
        }
        libraries.implementSource("instantView.findResult") { [weak stack] _, _, update in
            let disposable = stack?.find.result.get().start(next: update)
            return { disposable?.dispose() }
        }
        libraries.implementAction("instantView.find") { [weak stack] args, _ in
            guard let stack else { return }
            stack.find.find(args.first?.asString ?? "", in: stack.currentArticle?.session.loomView)
        }
        libraries.implementAction("instantView.findNext") { [weak stack] args, _ in
            stack?.find.navigate(backwards: args.first?.isTruthy ?? false)
        }
        libraries.implementAction("instantView.closeFind") { [weak stack] _, _ in
            stack?.find.close()
        }
        libraries.implementAction("instantView.exitFullScreen") { [weak stack] _, _ in
            if let window = stack?.window, window.isFullScreen {
                window.toggleFullScreen(nil)
            }
        }
        return libraries
    }
}
