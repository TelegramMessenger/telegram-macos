import Foundation
import LoomCore
import LoomTelegram
import SwiftSignalKit

struct WebPage {
    struct Loaded {
        let url: String
        let websiteName: String?
    }

    enum Content {
        case Loaded(Loaded)
        case pending
    }

    let content: Content
}

final class InstantPageArticle {
    enum Direction {
        case up, down
    }

    let stackIdentifier: String
    let webPage: WebPage
    let stackIsScrolled: Bool
    let stackProgress: Signal<CGFloat, NoError>

    init(id: String, site: String?, url: String?, scrolled: Bool, progress: CGFloat) {
        stackIdentifier = id
        webPage = WebPage(content: url.map { .Loaded(.init(url: $0, websiteName: site)) } ?? .pending)
        stackIsScrolled = scrolled
        stackProgress = .single(progress)
    }

    var stackWindowTitle: String { defaultBarTitle }
    func stackObserveScroll(_ handler: ((Bool) -> Void)?) {}
    func scrollPage(direction: Direction) {}
}

final class InstantPageStack {
    struct Page {
        let article: InstantPageArticle
    }

    let reader = ValuePromise<Value>(ignoreRepeated: true)
    let pages: ValuePromise<Value>
    let progress = MetaDisposable()
    var stack: [Page]
    let window: Window?
    var values: [String: Value]
    weak var observedArticle: InstantPageArticle?
    var onCurrentChanged: ((InstantPageArticle) -> Void)?

    init(depth: Int, site: String?, url: String?, mounts: Value, scrolled: Bool,
         loadProgress: CGFloat, windowed: Bool, fullScreen: Bool, spaceScroll: Bool) {
        stack = (0..<depth).map { index in
            Page(article: InstantPageArticle(id: "0:\(index + 1)", site: site, url: url,
                                             scrolled: scrolled, progress: loadProgress))
        }
        pages = ValuePromise(mounts, ignoreRepeated: true)
        values = ["fullScreen": .bool(fullScreen), "spaceScroll": .bool(spaceScroll)]
        window = windowed ? Window(isFullScreen: fullScreen) : nil
        window?.onExitFullScreen = { [weak self] in self?.update(["fullScreen": .bool(false)]) }
        observeActivePage()
    }

    deinit {
        progress.dispose()
    }

    func pushOffered(_ id: String) -> Bool { false }

    func back() {
        guard stack.count > 1 else { return }
        stack.removeLast()
        observeActivePage()
    }
}

final class Window {
    var title = ""
    var isFullScreen: Bool
    var onExitFullScreen: (() -> Void)?

    init(isFullScreen: Bool) {
        self.isFullScreen = isFullScreen
    }

    func setAccessibilityTitle(_ title: String) {}
    func orderFront(_ sender: Any?) {}
    func deminiaturize(_ sender: Any?) {}

    func toggleFullScreen(_ sender: Any?) {
        isFullScreen = false
        onExitFullScreen?()
    }
}

struct InstantViewAppearance: Equatable {
    let fontSerif: Bool

    func withUpdatedFontSerif(_ value: Bool) -> InstantViewAppearance {
        InstantViewAppearance(fontSerif: value)
    }
}

final class Postbox {
    let appearance: ValuePromise<InstantViewAppearance>
    var current: InstantViewAppearance

    init(serif: Bool) {
        current = InstantViewAppearance(fontSerif: serif)
        appearance = ValuePromise(current)
    }
}

func ivAppearance(postbox: Postbox) -> Signal<InstantViewAppearance, NoError> {
    postbox.appearance.get()
}

func updateInstantViewAppearanceSettingsInteractively(
    postbox: Postbox, _ update: (InstantViewAppearance) -> InstantViewAppearance
) -> Signal<Void, NoError> {
    postbox.current = update(postbox.current)
    postbox.appearance.set(postbox.current)
    return .single(())
}

protocol AccountContextProtocol {
    var account: Account { get }
    func share(_ url: String)
}

struct Account {
    let postbox: Postbox
    let stack: InstantPageStack
}

struct FixtureContext: AccountContextProtocol {
    let account: Account
    let share: (String) -> Void

    func share(_ url: String) { share(url) }
}

enum AppActions {
    enum Action {
        case instantPageShareLink
    }

    static func perform(_ action: Action, _ context: any AccountContextProtocol, _ input: (String, Window)) {
        context.share(input.0)
    }
}

struct LinkHooks {
    static let shared = LinkHooks()
    func openExternalLink(_ url: String, _ confirm: Bool) {}
}
