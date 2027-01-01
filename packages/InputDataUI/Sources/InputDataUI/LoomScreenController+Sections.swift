import Foundation; import PlatformServices
import Colors
import SwiftSignalKit
import LoomApp
import LoomCore
import LoomTelegram
import LoomUI

public protocol LoomSectionsBarContent: AnyObject {
    var titles: [String] { get }
    func set(titles: [String], selected: Int)
    func set(selected: Int, animated: Bool)
    func set(position: CGFloat, animated: Bool)
    func set(label: String?)
    var contentHeight: CGFloat? { get }
    var searchBandStyle: LoomSearchBandStyle? { get }
    func contentFrame(_ frame: NSRect) -> NSRect
    func searchBandFrame(_ strip: NSRect) -> NSRect?
    func attach(sections: (any LoomPageView)?)
    func barDidLayout(_ frame: NSRect)
    func barScrollWheel(_ event: PlatformInputEvent) -> Bool
    var drawsOutsideBar: Bool { get }
}

public final class LoomSectionsBar {
    public var select: ((Int) -> Void)?
    private var ownTitles: [String] = []
    fileprivate let content: LoomSectionsBarContent?
    private var selected = 0
    private var label: String?
    private let state = ValuePromise<Value>(ignoreRepeated: true)
    private let position = ValuePromise<Value>(.double(0), ignoreRepeated: true)
    private var screen: LoomEmbeddedScreen?
    private lazy var blank = LoomApplicationPage(id: "sections.bar", document: Document(nodes: [Node(kind: .spacer)]), context: LoomUIContext(theme: .light, localize: { $0 }), initialState: [:], frame: .zero, trust: .app)
    public private(set) lazy var view: any LoomPageView = screen?.platformView ?? blank.platformView

    public var titles: [String] { content?.titles ?? ownTitles }
    public var contentHeight: CGFloat? { content?.contentHeight }
    var searchBandStyle: LoomSearchBandStyle? { content?.searchBandStyle }

    init(controller: LoomScreenController, source: LoomScreenSource?, libraries: LoomLibraries? = nil, images: LoomImageSource? = nil, content: LoomSectionsBarContent? = nil, height: CGFloat = 50) {
        self.content = content
        let frame = NSRect(x: 0, y: 0, width: 320, height: height)
        if let source {
            screen = LoomEmbeddedScreen(source, environment: controller.environment, account: controller.account, frame: frame, libraries: libraries ?? ownLibraries(), images: images)
        }
        view.frame = frame
        view.passesThroughUnpainted = true
        view.clipsContent(content?.drawsOutsideBar != true)
        guard let content else { return }
        view.horizontalScrollClaim = { [weak view] point in
            guard let view, !view.isHidden else { return false }
            return view.ownsHorizontalSwipe(atWindowPoint: point, edgeZone: { _ in 0 })
        }
        view.onHostLayout = { [weak content, weak view] in if let view { content?.barDidLayout(view.frame) } }
        view.onHostScrollWheel = { [weak content] in $0.platformEvent.flatMap { content?.barScrollWheel($0) } == true }
    }

    private func ownLibraries() -> LoomLibraries {
        func source(_ promise: ValuePromise<Value>) -> (@escaping (Value) -> Void) -> () -> Void {
            { update in (promise.get() |> deliverOnMainQueue).start(next: update).dispose }
        }
        return LoomTelegramLibraries.sectionControls(tabs: source(state), position: source(position), select: { [weak self] in self?.select?($0) }, setMain: { _ in })
    }

    public func set(titles: [String], selected: Int) {
        if let content { return content.set(titles: titles, selected: selected) }
        ownTitles = titles
        set(selected: selected, animated: false)
    }

    func set(selected: Int, animated: Bool) {
        if let content { return content.set(selected: selected, animated: animated) }
        self.selected = selected
        publish()
        position.set(.double(Double(selected)))
    }

    func set(position: CGFloat, animated: Bool) {
        if let content { return content.set(position: position, animated: animated) }
        self.position.set(.double(Double(position)))
    }

    func set(label: String?) {
        if let content { return content.set(label: label) }
        self.label = label
        publish()
    }

    public func removeFromSuperview() { content?.attach(sections: nil); view.removeFromSuperview() }

    private func publish() {
        state.set(.record(["titles": .list(ownTitles.map(Value.string)), "selected": .int(selected), "label": .string(label ?? "")]))
    }
}

public final class ScreenSections {
    public let pager: LoomSections
    public private(set) var pages: [LoomScreenHost]
    public var selected: LoomScreenHost { pages[pager.selectedIndex] }
    public var onSelect: ((Int) -> Void)?
    var requested: Int
    var applied: LoomSectionsSpec?
    var ids: [String]?
    private static let document: Document = {
        guard let document = try? LoomScreenSource.bundled(id: "ui.section-lifecycle", bundle: .module).bundledDocument() else { preconditionFailure("Missing section lifecycle") }
        return document
    }()
    private let plan = Rules(document: ScreenSections.document, trust: .app)
    private let readiness = MetaDisposable()
    private let reuse: Bool
    private var insets = NSEdgeInsets()
    private weak var window: HandlerWindow?
    private var pendingAttached: Value { .bool(plan.value(of: "waiting")?.asInt.map(pager.isAttached) == true) }

    public init(_ items: [LoomScreenHost], selected: Int, frame: NSRect, reuse: Bool = false, enabled: @escaping () -> Bool = { true }) {
        precondition(!items.isEmpty)
        (pages, self.reuse) = (items, reuse)
        pager = LoomSections(frame: frame, count: items.count, selected: selected)
        requested = pager.selectedIndex
        pager.routesWheelExternally = true
        pager.preparePage = { [weak self] in self?.send("mount", $0) }
        pager.requestSelection = { [weak self] in self?.send("select", $0, true) }
        pager.onPageDetach = { [weak self] in self?.send("detach", $0) }
        pager.onSelect = { [weak self] in self?.send("commit", $0) }
        pager.canPage = { [weak self] point in
            guard let self, enabled(), self.selected.supportSwipes, self.window != nil, let root = self.pager.view.window?.contentView else { return false }
            let location = self.pager.view.convert(point, to: nil)
            guard let hit = root.hitTest(root.convert(location, from: nil)), hit.isDescendant(of: self.pager.view),
                  !LoomSwipeTracker.isConsumed(at: location, startingAt: hit, parent: \.superview) else { return false }
            self.send("cancel")
            return true
        }
    }

    deinit { readiness.dispose() }

    public func updateInsets(_ value: NSEdgeInsets) {
        insets = value
        pages.forEach { $0.updateContainerContentInsets(value) }
    }

    public func send(_ event: String, _ index: Int? = nil, _ animated: Bool = false) {
        let i = index ?? pager.selectedIndex
        guard pages.indices.contains(i) else { return }
        run("section", [.string(event), .int(i), .int(pager.selectedIndex), .int(pager.count), .bool(reuse), .bool(pager.isAttached(i)), pendingAttached, .bool(animated)])
    }

    func replace(_ items: [LoomScreenHost], target: Int) {
        run("sectionReset", [.int(pager.selectedIndex), .int(target), .int(items.count), items.firstIndex(of: selected).map(Value.int) ?? .null, pendingAttached], items)
    }

    private func run(_ handler: String, _ args: [Value], _ items: [LoomScreenHost] = []) {
        guard case let .record(result)? = plan.run(handler, args, reading: "plan") else { return }
        for case let .record(step) in result["steps"]?.asList ?? [] {
            guard let i = step["page"]?.asInt else { continue }
            let animated = step["animated"]?.isTruthy == true
            switch step["action"]?.asString {
            case "load":
                if !NSEdgeInsetsEqual(pages[i].containerContentInsets, insets) { pages[i].updateContainerContentInsets(insets) }
                pages[i].loadViewIfNeeded(pager.bounds)
            case "willShow": pages[i].viewWillAppear(animated)
            case "didShow": pages[i].viewDidAppear(animated)
            case "willHide": pages[i].viewWillDisappear(animated)
            case "didHide": pages[i].viewDidDisappear(animated)
            case "mount": pager.setContent(pages[i].view, at: i)
            case "warm":
                pages[i].view.frame = pager.bounds
                pages[i].view.isHidden = true
                pager.view.addSubview(pages[i].view, positioned: .below, relativeTo: selected.view)
            case "clear": pages[i].view.removeFromSuperview(); pages[i].view.isHidden = false
            case "restore": pages[i].view.isHidden = false
            case "notify": onSelect?(i)
            case "cancel": readiness.set(nil)
            case "wait":
                readiness.set((pages[i].ready.get() |> filter { $0 } |> take(1) |> deliverOnMainQueue).start(next: { [weak self] _ in
                    guard let self else { return }
                    self.run("sectionReady", [.int(i), .bool(animated), .bool(Platform.current.accessibility.reduceMotion), .bool(self.reuse), .bool((self.pager.view.window as? PlatformWindow)?.isExposed == true)])
                }))
            case "select": pager.select(i, animated: animated)
            case "stop": pager.cancelPaging()
            case "request": send("select", i)
            case "position": pager.onPosition?(CGFloat(i), false)
            case "reset":
                let detach = pager.onPageDetach
                pager.onPageDetach = nil
                pages = items
                pager.reset(count: items.count, selected: i)
                pager.onPageDetach = detach
            default: preconditionFailure()
            }
        }
    }

    public func appear(_ animated: Bool, on page: LoomScreenHost?, onTab: ((Bool, Int) -> Void)? = nil) {
        send("visible", nil, animated)
        window = pager.view.window as? HandlerWindow
        window?.set(.Tab, nil, with: pager.view, priority: .high) { [weak self, weak page] event in
            guard let self, let window, LoomModals.recordsKey(event, for: pager.view), page.map({ window.hasFocus(in: $0.view) }) == true || !window.hasTextResponder && window.contentHost.map(window.hasFocus(in:)) != true else { return .rejected }
            onTab?(event.modifiers.intersection([.shift, .control, .option, .command]) == .shift, pager.selectedIndex) ?? send("tab", nil, true); return .invoked
        }
        window?.set(.scroll, with: pager.view, priority: .modal) { [weak pager] in pager?.handleScrollEvent($0) == true ? .invoked : .rejected }
    }

    public func leave(_ animated: Bool) {
        window?.removeAllHandlers(for: pager.view)
        window = nil
        send("leaving", nil, animated)
    }
}

enum LoomSectionsAppearance { case hidden, appearing(Bool), visible }

extension LoomScreenController {
    var sectionsSlot: String? { meta["sections"]?.asString }
    private var sectionsValue: Value? { sectionsSlot.flatMap(slotValue) }
    private var sectionsSpec: LoomSectionsSpec? { LoomSectionsSpec.parse(sectionsValue) }
    var hostsSections: Bool { sectionsSlot != nil && (!sectionControllers.isEmpty || sectionControllerProvider != nil) }
    var contentSectionsBar: LoomSectionsBar? { contentBarFrame(.zero) == nil ? nil : sectionsBar }
    var sizingTab: LoomScreenController? { sectionControllerProvider == nil ? sections?.selected as? LoomScreenController : nil }

    func contentBarFrame(_ size: NSSize) -> NSRect? {
        if let bar = sectionsBar, bar.content == nil { return navigationController?.hidesBarChrome(of: self) == true ? NSRect(x: 0, y: contentTopInset, width: size.width, height: bar.view.frame.height) : nil }
        return sectionsBar?.contentHeight.map { NSRect(x: 0, y: containerContentInsets.top, width: size.width, height: $0) }
    }

    func sectionsSearchBandFrame(_ size: NSSize) -> NSRect? { contentBarFrame(size).flatMap { contentSectionsBar?.content?.searchBandFrame($0) } }

    var sectionsContainerInsets: NSEdgeInsets {
        var insets = containerContentInsets
        if contentSectionsBar != nil { insets.top = 0 }
        return insets
    }

    func sectionsFrame(_ size: NSSize) -> NSRect {
        let top = contentBarFrame(size)?.maxY ?? 0
        let frame = NSRect(x: 0, y: top, width: size.width, height: max(0, size.height - top - max(0, meta["sectionsBottom"]?.asString.flatMap(slotValue)?.asDouble ?? 0)))
        return contentSectionsBar?.content?.contentFrame(frame) ?? frame
    }

    func layoutSections(_ size: NSSize) {
        sections?.pager.view.frame = sectionsFrame(size)
        if let bar = contentSectionsBar, let frame = contentBarFrame(size), bar.view.frame != frame { bar.view.frame = frame }
    }

    private func syncSectionsFrame() {
        guard let state = sections else { return }
        let frame = sectionsFrame(view.bounds.size)
        if state.pager.view.frame != frame { LoomViewSlot(state.pager.view).move(to: frame, curve: LoomCurve(kind: .timing("easeInEaseOut"), duration: 0.2, delay: 0)) }
    }

    private func sectionItems(_ spec: LoomSectionsSpec) -> [LoomScreenHost]? {
        if let ids = spec.ids, let provider = sectionControllerProvider {
            let resolved = ids.compactMap(provider)
            return !resolved.isEmpty && resolved.count == ids.count ? resolved : nil
        }
        return sectionControllers.isEmpty ? nil : sectionControllers
    }

    func installSections() {
        guard sections == nil, hostsSections, let spec = sectionsSpec, let items = sectionItems(spec) else { return }
        let state = ScreenSections(items, selected: min(spec.selected, items.count - 1), frame: sectionsFrame(view.bounds.size), reuse: meta["reuseAdjacentSections"]?.isTruthy == true) { [weak self] in
            self?.sectionPagingAllowed ?? true
        }
        state.ids = spec.ids
        sections = state
        for case let page as LoomScreenController in items where contentSectionsBar != nil && sizingTab != nil { (page.isEmbeddedPage, page.onContentHeight) = (true, { [weak self] _ in self.map { $0.onContentHeight?($0.listHeight) } }) }
        state.updateInsets(sectionsContainerInsets)
        let container = state.pager
        container.view.update(context: environment.context)
        container.view.backgroundToken = "background"
        state.send("mount")
        container.view.autoresizingMask = [.width, .height]
        view.addSubview(container.view, positioned: .above, relativeTo: platformView)
        if let bar = contentSectionsBar {
            layoutSections(view.bounds.size)
            view.addSubview(bar.view, positioned: .above, relativeTo: container.view)
            bar.content?.attach(sections: container.view)
        }
        state.onSelect = { [weak self] in self?.writeSection($0) }
        container.onPosition = { [weak self] in self?.sectionsBar?.set(position: $0, animated: $1) }
        ready.set(state.selected.ready.get())
        syncSectionsBar(spec)
        switch sectionsAppearance {
        case .hidden: break
        case let .appearing(animated): state.send("willShow", nil, animated)
        case .visible: state.send("willShow"); state.appear(false, on: self)
        }
    }

    public func makeSectionsBar(source: LoomScreenSource?, libraries: LoomLibraries? = nil, images: LoomImageSource? = nil, content: LoomSectionsBarContent? = nil, height: CGFloat = 50) -> LoomSectionsBar {
        LoomSectionsBar(controller: self, source: source, libraries: libraries, images: images, content: content, height: height)
    }

    func makeSectionsBar() -> (any LoomPageView)? {
        guard sectionsSlot != nil else { return nil }
        let bar = sectionsBarFactory?(self) ?? makeSectionsBar(source: .bundled(id: "ui.sections", bundle: .module))
        bar.select = { [weak self] in self?.userSelectedSection($0) }
        if let spec = sectionsSpec {
            bar.set(titles: spec.titles.map(localize), selected: spec.selected)
            bar.set(label: spec.label.map(localize))
        }
        sectionsBar = bar
        return contentSectionsBar == nil ? bar.view : nil
    }

    func syncSections() {
        if sections == nil, isLoaded(), platformView != nil, sectionControllerProvider != nil { installSections() }
        syncSectionsFrame()
        guard let state = sections else { return }
        guard let spec = sectionsSpec else {
            if sectionControllerProvider != nil, case let .record(record)? = sectionsValue, record["ids"]?.asList?.isEmpty == true {
                sections = nil
                state.leave(false)
                state.send("hidden")
                state.pager.view.removeFromSuperview()
                contentSectionsBar?.removeFromSuperview()
                sectionsBar?.set(titles: [], selected: 0)
            }
            return
        }
        if let ids = spec.ids, ids != state.ids, let previous = state.ids, let items = sectionItems(spec) {
            let target = spec.selected != state.applied?.selected ? spec.selected : LoomSectionsSpec.reselect(previous: previous, selected: state.pager.selectedIndex, in: ids)
            (state.ids, state.requested) = (ids, target)
            state.replace(items, target: target)
            syncSectionsBar(spec)
            writeSection(target)
            return
        }
        syncSectionsBar(spec)
        let target = min(spec.selected, state.pages.count - 1)
        guard target != state.requested else { return }
        state.requested = target
        state.send("select", target, true)
    }

    func syncSectionsBar() { if let spec = sectionsSpec { syncSectionsBar(spec, refreshTitles: true) } }

    private func syncSectionsBar(_ spec: LoomSectionsSpec, refreshTitles: Bool = false) {
        guard let bar = sectionsBar else { return }
        let applied = sections?.applied
        guard refreshTitles || applied != spec else { return }
        let titles = refreshTitles || applied?.titles != spec.titles ? spec.titles.map(localize) : bar.titles
        if bar.titles != titles { bar.set(titles: titles, selected: spec.selected) }
        else if applied?.selected != spec.selected { bar.set(selected: spec.selected, animated: applied != nil) }
        if refreshTitles || applied?.label != spec.label { bar.set(label: spec.label.map(localize)) }
        sections?.applied = spec
    }

    private func userSelectedSection(_ index: Int) {
        guard let state = sections, state.pages.indices.contains(index) else { return }
        state.send("select", index, true)
        if state.pager.selectedIndex == index, state.requested != index { writeSection(index) }
    }

    private func writeSection(_ index: Int) {
        sections?.requested = index
        guard let slot = sectionsSlot, case let .record(current)? = slotValue(slot), current["selected"]?.asInt != index else { return }
        set(slot, LoomSectionsSpec.selecting(index, in: .record(current)))
        handle("section", [.int(index)])
    }

    func insetSectionsForSearch(_ shown: Bool, animated: Bool = true) {
        guard let state = sections else { return }
        if let bar = contentSectionsBar { _ = bar.view.handleTaking("search", [.bool(shown), .bool(animated)]); return }
        var insets = containerContentInsets
        if shown { insets.top += searchBand?.height ?? 0 }
        state.updateInsets(insets)
    }

    public var selectedSectionId: String? {
        guard let sections, let ids = sections.ids, ids.indices.contains(sections.pager.selectedIndex) else { return nil }
        return ids[sections.pager.selectedIndex]
    }

    func sectionsWillAppear(_ animated: Bool) { sectionsAppearance = .appearing(animated); sections?.send("willShow", nil, animated) }
    func sectionsDidAppear(_ animated: Bool) { sectionsAppearance = .visible; sections?.appear(animated, on: self) }
    func sectionsWillDisappear(_ animated: Bool) { sectionsAppearance = .hidden; sections?.leave(animated) }
}

public struct LoomPageClip: Equatable {
    public var top: CGFloat
    public var cornerRadius: CGFloat

    public init(top: CGFloat, cornerRadius: CGFloat) {
        (self.top, self.cornerRadius) = (top, cornerRadius)
    }
}

extension LoomScreenController {
    public var clipsContent: Bool {
        get { Hosts.current.clipsContent(view) }
        set { view.clipsContent(newValue) }
    }

    func applyPageClip() { Hosts.current.clip(view, below: pageClip.map { ($0.top, $0.cornerRadius) }) }
}
