import Cocoa
import LoomCore
import LoomTelegram
import LoomUI
import SwiftSignalKit

enum NewsHomeLoomLibrary {
    static let headerHeight: CGFloat = 136
    static let searchTop: CGFloat = 90

    static var pageCornerRadius: CGFloat {
        if #available(macOS 26.0, *) {
            return 20
        }
        return 8
    }

    struct Actions {
        let selectTab: (Int) -> Void
        let reloadFeed: () -> Void
        let markAllRead: () -> Void
        let setMode: (NewsDisplayMode) -> Void
        let search: (String) -> Void
        let searchState: (Bool, Bool) -> Void
        let searchResponder: (Bool) -> Void
    }

    static func record(mode: NewsDisplayMode) -> Value {
        .record(["mode": .int(mode.rawValue)])
    }

    static func initialState() -> [String: Value] {
        ["radius": .double(Double(pageCornerRadius)), "searchTop": .double(Double(searchTop)), "headerHeight": .double(Double(headerHeight))]
    }

    static func make(state: Signal<Value, NoError>, actions: Actions, feeds: NewsHomeFeeds) -> (libraries: LoomLibraries, media: LoomNativeControlFactory, layers: LoomHostedLayerFactory, images: LoomImageSource) {
        let libraries = LoomTelegramLibraries.registry()
        libraries.implementSource("newsHome.state") { _, _, update in
            let disposable = (state |> deliverOnMainQueue).start(next: update)
            return { disposable.dispose() }
        }
        libraries.implementAction("newsHome.selectTab") { args, _ in
            guard let index = args.first?.asInt, index == 0 || index == 1 else { return }
            actions.selectTab(index)
        }
        libraries.implementAction("newsHome.reloadFeed") { _, _ in
            actions.reloadFeed()
        }
        libraries.implementAction("newsHome.markAllRead") { _, _ in
            actions.markAllRead()
        }
        libraries.implementAction("newsHome.setMode") { args, _ in
            guard let raw = args.first?.asInt, let mode = NewsDisplayMode(rawValue: raw) else { return }
            actions.setMode(mode)
        }
        libraries.implementAction("newsHome.search") { args, _ in
            actions.search(args.first?.text ?? "")
        }
        libraries.implementAction("newsHome.searchState") { args, _ in
            actions.searchState(args.first?.isTruthy ?? false, args.count > 1 && args[1].isTruthy)
        }
        libraries.implementAction("newsHome.searchResponder") { args, _ in
            actions.searchResponder(args.first?.isTruthy ?? false)
        }
        var pinch = NewsPinchState()
        libraries.implementAction("newsHome.pinchBegin") { _, _ in
            pinch = NewsPinchState()
        }
        libraries.implementAction("newsHome.pinchStep") { args, _ in
            guard let ratio = args.first?.asDouble, let mode = pinch.update(ratio: CGFloat(ratio)) else { return }
            actions.setMode(mode)
        }
        libraries.implement("newsHome.pinchScale") { args in
            guard !NewsMorphMotion.reducesMotion, let ratio = args.first?.asDouble else { return .double(1) }
            return .double(Double(NewsPinchState.feedbackScale(ratio: CGFloat(ratio))))
        }
        feeds.register(into: libraries)
        return (libraries, feeds.media, NewsRefreshDropMedia.layers, feeds.imageSource)
    }
}
