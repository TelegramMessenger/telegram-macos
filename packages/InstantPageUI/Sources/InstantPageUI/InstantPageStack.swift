import Foundation
import InputDataUI
import LoomAppKit
import LoomCore
import LoomUI
import Postbox
import SwiftSignalKit

final class InstantPageStack {
    final class Page {
        let webPageId: MediaId
        let values: [String: Value]
        let controller: LoomScreenController
        let article: InstantPageArticle?
        fileprivate(set) var key = ""

        init(webPageId: MediaId, values: [String: Value], controller: LoomScreenController, article: InstantPageArticle? = nil) {
            self.webPageId = webPageId
            self.values = values
            self.controller = controller
            self.article = article
        }
    }

    let find = InstantPageFind(projection: ArticleIdentifiers.findProjection)
    var onStackChanged: ((_ back: Bool, _ title: String) -> Void)?
    var pageSizeProvider: (() -> CGSize)?
    weak var window: Window?
    private weak var screen: LoomScreenController?
    private var pages: [String: Page] = [:]
    private var order: [String]
    private var nextKey = 0
    private var waiting: String?
    private var hostDidAppear = false
    private var awaitsInitialAppearance = false
    private var initialAppearanceAnimated = false
    private let readiness = MetaDisposable()

    init(root: Page) {
        order = []
        order = [register(root)]
    }

    deinit {
        readiness.dispose()
    }

    var stack: [Page] {
        order.compactMap { pages[$0] }
    }

    var current: Page? {
        stack.last
    }

    var media: LoomNativeControlFactory {
        { [weak self] element, _ in
            let prefix = "instantView:page:"
            let name = element.style.image
            guard name.hasPrefix(prefix), let self, let page = self.pages[String(name.dropFirst(prefix.count))] else { return nil }
            self.prepare(page)
            return InstantPageStackPageControl(controller: page.controller)
        }
    }

    func attach(_ screen: LoomScreenController) {
        self.screen = screen
        screen.onPublish = { [weak self] value in self?.perform(value) }
        screen.onStateUpdate = { [weak self] in self?.flushInitialAppearance() }
        screen.loomView?.nativesFollowPaintOrder = true
        find.onResult = { [weak self] in self?.send("findResult", .record(LoomRecord($0))) }
        if let current {
            prepare(current)
            offer(current)
        }
    }

    func push(_ page: Page) {
        if let waiting, waiting != page.key, !order.contains(waiting) { pages[waiting] = nil }
        waiting = page.key.isEmpty ? register(page) : page.key
        prepare(page)
        readiness.set((page.controller.ready.get() |> filter { $0 } |> take(1) |> deliverOnMainQueue).start(next: { [weak self] _ in
            self?.readiness.set(nil)
            self?.waiting = nil
            self?.offer(page)
        }))
    }

    func back() {
        send("back")
    }

    func viewWillAppear(_ animated: Bool) {
        send("shown", true)
        guard let page = current else { return }
        prepare(page)
        page.controller.viewWillAppear(animated)
        awaitsInitialAppearance = true
        initialAppearanceAnimated = animated
    }

    func viewDidAppear() {
        hostDidAppear = true
        flushInitialAppearance()
    }

    func viewWillDisappear(_ animated: Bool) {
        awaitsInitialAppearance = false
        hostDidAppear = false
        current?.controller.viewWillDisappear(animated)
    }

    func viewDidDisappear(_ animated: Bool) {
        send("shown", false)
        current?.controller.viewDidDisappear(animated)
    }

    func stop() {
        readiness.set(nil)
        screen?.onStateUpdate = nil
        find.close()
    }

    private func register(_ page: Page) -> String {
        nextKey += 1
        page.key = "p\(nextKey)"
        pages[page.key] = page
        page.article?.onProgress = { [weak self, key = page.key] in self?.send("pageProgress", .string(key), $0) }
        page.controller.onScroll = { [weak self, key = page.key] y, _ in self?.send("pageScrolled", .string(key), .double(Double(y))) }
        return page.key
    }

    private func offer(_ page: Page) {
        send("openPage", .record(LoomRecord(page.values.merging(["key": .string(page.key)]) { $1 })))
    }

    private func send(_ name: String, _ arguments: Value...) {
        _ = screen?.handle(name, arguments)
    }

    private func prepare(_ page: Page) {
        page.controller.loadViewIfNeeded(CGRect(origin: .zero, size: pageSizeProvider?() ?? CGSize(width: 720, height: 550)))
    }

    private func flushInitialAppearance() {
        guard awaitsInitialAppearance, hostDidAppear, let page = current, page.controller.isLoaded(), page.controller.view.window != nil else { return }
        awaitsInitialAppearance = false
        page.controller.viewDidAppear(initialAppearanceAnimated)
    }

    private func perform(_ value: Value) {
        guard let command = value.asList, let name = command.first?.asString else { return }
        let argument = command.dropFirst().first ?? .null
        let moving = command.dropFirst().compactMap { $0.asString.flatMap { pages[$0]?.controller } }
        switch name {
        case "stack":
            guard command.count == 5, let keys = argument.asList else { return }
            order = keys.compactMap(\.asString)
            window?.title = command[4].text
            window?.setAccessibilityTitle(command[4].text)
            onStackChanged?(command[2].isTruthy, command[3].text)
        case "leave":
            awaitsInitialAppearance = false
            moving.first?.viewWillDisappear(true)
            moving.last?.viewWillAppear(true)
        case "arrive":
            moving.first?.viewDidDisappear(true)
            moving.last?.viewDidAppear(true)
            _ = moving.last?.becomeFirstResponder()
        case "removed": moving.first?.didRemovedFromStack()
        case "release": pages[argument.text] = nil
        case "scroll": _ = current?.controller.handle("scrollPage", [argument])
        case "find": find.find(argument.text, in: current?.controller.loomView)
        case "findSelect": if let index = argument.asInt { find.select(index) }
        case "closeFind": find.close()
        default: break
        }
    }
}

private final class InstantPageStackPageControl: LoomHostProvider {
    private let controller: LoomScreenController

    var nativeHost: LoomHost { controller.view }

    var followsAncestorMotion: Bool { true }

    init(controller: LoomScreenController) {
        self.controller = controller
        view.autoresizingMask = []
    }

    func update(_ element: Element, theme: LoomTheme, animated: Bool) {
        view.layer?.backgroundColor = theme.colors["background"]
    }
}
