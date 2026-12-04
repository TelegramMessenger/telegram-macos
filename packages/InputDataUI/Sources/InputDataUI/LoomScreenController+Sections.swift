import Cocoa
import TGUIKit
import SwiftSignalKit
import TelegramTheme
import LoomCore
import LoomTelegram
import LoomUI

public protocol LoomSectionsBar: TitledBarView {
    var select: ((Int) -> Void)? { get set }
    var titles: [String] { get }
    func set(titles: [String], selected: Int)
    func set(selected: Int, animated: Bool)
    func set(position: CGFloat, animated: Bool)
    func set(label: String?)
    var contentHeight: CGFloat? { get }
    var searchBandStyle: LoomSearchBandStyle? { get }
    func attach(container: NSView)
    func contentFrame(_ frame: NSRect) -> NSRect
    func searchBandFrame(_ strip: NSRect) -> NSRect?
}

public extension LoomSectionsBar {
    var contentHeight: CGFloat? { nil }
    var searchBandStyle: LoomSearchBandStyle? { nil }
    func attach(container: NSView) {}
    func contentFrame(_ frame: NSRect) -> NSRect { frame }
    func searchBandFrame(_ strip: NSRect) -> NSRect? { nil }
}

final class LoomSectionsBarView: TitledBarView, LoomSectionsBar {
    var select: ((Int) -> Void)?
    private(set) var titles: [String] = []
    private var selected = 0
    private var label: String?
    private let state = ValuePromise<Value>(ignoreRepeated: true)
    private var screen: LoomScreenController?
    private let dragBlocker = WindowDragBlocker()

    init(controller: LoomScreenController) {
        super.init(controller: controller)
        let libraries = LoomLibraries([LoomTelegramLibraries.sectionsBar])
        libraries.implementSource("sectionsBar.tabs") { [state] _, _, update in
            let disposable = (state.get() |> deliverOnMainQueue).start(next: update)
            return { disposable.dispose() }
        }
        libraries.implementAction("sectionsBar.select") { [weak self] args, _ in
            guard let index = args.first?.asInt else { return }
            self?.select?(index)
        }
        guard let screen = LoomScreens.make(.bundled(id: "ui.sections", bundle: .module), environment: controller.environment, account: controller.account, libraries: libraries) as? LoomScreenController else { return }
        screen.isEmbeddedPage = true
        screen.loadViewIfNeeded(NSMakeRect(0, 0, 320, 50))
        screen.loomView?.passesThroughUnpainted = true
        self.screen = screen
        addSubview(screen.view)
    }

    required convenience init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    required init(frame frameRect: NSRect) {
        fatalError("init(frame:) has not been implemented")
    }

    func set(titles: [String], selected: Int) {
        self.titles = titles
        self.selected = selected
        publish()
    }

    func set(selected: Int, animated: Bool) {
        self.selected = selected
        publish()
    }

    func set(position: CGFloat, animated: Bool) {}

    func set(label: String?) {
        self.label = label
        publish()
    }

    private func publish() {
        state.set(.record(["titles": .list(titles.map { .string($0) }), "selected": .int(selected), "label": .string(label ?? "")]))
    }

    override func layout() {
        super.layout()
        screen?.view.frame = bounds
        dragBlocker.cover(NSRect(x: 30, y: floor(max(0, bounds.height - 30) / 2), width: max(0, bounds.width - 60), height: 30), in: self)
    }
}

final class LoomSections {
    let container: SectionViewController
    var requested: Int
    var applied: LoomSectionsSpec?
    var ids: [String]?

    init(container: SectionViewController, selected: Int, ids: [String]?) {
        self.container = container
        self.requested = selected
        self.ids = ids
    }
}

enum LoomSectionsAppearance {
    case hidden
    case appearing(Bool)
    case visible
}

extension LoomScreenController {
    var sectionsSlot: String? { meta["sections"]?.asString }

    private var sectionsBottom: CGFloat {
        guard let slot = meta["sectionsBottom"]?.asString, let value = loomView?.runtime.value(of: slot)?.asDouble else { return 0 }
        return max(0, CGFloat(value))
    }

    private func contentBarFrame(_ size: NSSize) -> NSRect? {
        guard let height = contentSectionsBar?.contentHeight else { return nil }
        return NSRect(x: 0, y: containerContentInsets.top, width: size.width, height: height)
    }

    func sectionsSearchBandFrame(_ size: NSSize) -> NSRect? {
        guard let strip = contentBarFrame(size) else { return nil }
        return contentSectionsBar?.searchBandFrame(strip)
    }

    var sectionsContainerInsets: NSEdgeInsets {
        var insets = containerContentInsets
        if contentSectionsBar != nil {
            insets.top = 0
        }
        return insets
    }

    func sectionsFrame(_ size: NSSize) -> NSRect {
        guard let bar = contentSectionsBar, let barFrame = contentBarFrame(size) else {
            return NSRect(x: 0, y: 0, width: size.width, height: max(0, size.height - sectionsBottom))
        }
        return bar.contentFrame(NSRect(x: 0, y: barFrame.maxY, width: size.width, height: max(0, size.height - barFrame.maxY - sectionsBottom)))
    }

    func layoutContentSectionsBar(_ size: NSSize) {
        guard let bar = contentSectionsBar, let frame = contentBarFrame(size), bar.frame != frame else { return }
        bar.frame = frame
    }

    private func syncSectionsFrame() {
        guard let state = sections else { return }
        let frame = sectionsFrame(view.bounds.size)
        guard state.container.view.frame != frame else { return }
        ContainedViewLayoutTransition.animated(duration: 0.2, curve: .easeInOut).updateFrame(view: state.container.view, frame: frame)
    }

    private var sectionsValue: Value? {
        guard let slot = sectionsSlot else { return nil }
        return loomView?.runtime.value(of: slot) ?? pending[slot] ?? document.state.first { $0.name == slot }?.initial
    }

    private var sectionsSpec: LoomSectionsSpec? { LoomSectionsSpec.parse(sectionsValue) }

    var hostsSections: Bool { sectionsSlot != nil && (!sectionControllers.isEmpty || sectionControllerProvider != nil) }

    private func sectionItems(_ spec: LoomSectionsSpec) -> [SectionControllerItem]? {
        let controllers: [ViewController]
        if let ids = spec.ids, let provider = sectionControllerProvider {
            let resolved = ids.compactMap(provider)
            guard resolved.count == ids.count else { return nil }
            controllers = resolved
        } else {
            controllers = sectionControllers
        }
        guard !controllers.isEmpty else { return nil }
        return controllers.map { controller in SectionControllerItem(title: { "" }, controller: controller) }
    }

    func installSections() {
        guard sections == nil, hostsSections, let spec = sectionsSpec, let items = sectionItems(spec) else { return }
        let selected = min(spec.selected, items.count - 1)
        let container = SectionViewController(sections: items, selected: selected, hasBar: false)
        container.pagingEnabled = { [weak self] in self?.sectionPagingEnabled?() ?? true }
        container.reusesAdjacentPage = meta["reuseAdjacentSections"]?.isTruthy == true
        let state = LoomSections(container: container, selected: selected, ids: spec.ids)
        sections = state
        container.updateContainerContentInsets(sectionsContainerInsets, transition: .immediate)
        let frame = sectionsFrame(view.bounds.size)
        container.loadViewIfNeeded(frame)
        container.view.frame = frame
        container.view.autoresizingMask = [.width, .height]
        view.addSubview(container.view, positioned: .above, relativeTo: loomView)
        if let bar = contentSectionsBar {
            layoutContentSectionsBar(view.bounds.size)
            view.addSubview(bar, positioned: .above, relativeTo: container.view)
            bar.attach(container: container.view)
        }
        container.selectionUpdateHandler = { [weak self] index in
            self?.sectionDidChange(index)
        }
        container.selectorPositionHandler = { [weak self] position, animated in
            self?.sectionsBar?.set(position: position, animated: animated)
        }
        ready.set(container.ready.get())
        syncSectionsBar(spec)
        switch sectionsAppearance {
        case .hidden:
            break
        case let .appearing(animated):
            container.viewWillAppear(animated)
        case .visible:
            container.viewWillAppear(false)
            container.viewDidAppear(false)
        }
    }

    func makeSectionsBar() -> TitledBarView? {
        guard sectionsSlot != nil else { return nil }
        let bar = sectionsBarFactory?(self) ?? LoomSectionsBarView(controller: self)
        bar.select = { [weak self] index in self?.userSelectedSection(index) }
        if let spec = sectionsSpec {
            bar.set(titles: spec.titles.map { localize($0) }, selected: spec.selected)
            bar.set(label: spec.label.map { localize($0) })
        }
        if bar.contentHeight != nil {
            contentSectionsBar = bar
            return nil
        }
        return bar
    }

    private var sectionsBar: LoomSectionsBar? { centerBarView as? LoomSectionsBar ?? contentSectionsBar }

    func syncSections() {
        if sections == nil, isLoaded(), loomView != nil, sectionControllerProvider != nil {
            installSections()
        }
        syncSectionsFrame()
        guard let state = sections else { return }
        guard let spec = sectionsSpec else {
            if sectionControllerProvider != nil, case let .record(record)? = sectionsValue, record["ids"]?.asList?.isEmpty == true {
                sections = nil
                state.container.viewWillDisappear(false)
                state.container.viewDidDisappear(false)
                state.container.view.removeFromSuperview()
                contentSectionsBar?.removeFromSuperview()
                sectionsBar?.set(titles: [], selected: 0)
            }
            return
        }
        if let ids = spec.ids, ids != state.ids, let previous = state.ids, let items = sectionItems(spec) {
            let target = spec.selected != state.applied?.selected ? spec.selected : LoomSectionsSpec.reselect(previous: previous, selected: state.container.selectedIndex, in: ids)
            state.ids = ids
            state.requested = target
            state.container.update(sections: items, selected: target)
            syncSectionsBar(spec)
            writeSection(target)
            return
        }
        syncSectionsBar(spec)
        let target = min(spec.selected, state.container.sections.count - 1)
        guard target != state.requested else { return }
        state.requested = target
        state.container.select(target, true)
    }

    func syncSectionsBar() {
        guard let spec = sectionsSpec else { return }
        syncSectionsBar(spec, refreshTitles: true)
    }

    private func syncSectionsBar(_ spec: LoomSectionsSpec, refreshTitles: Bool = false) {
        guard let bar = sectionsBar else { return }
        let applied = sections?.applied
        guard refreshTitles || applied != spec else { return }
        let titles = refreshTitles || applied?.titles != spec.titles ? spec.titles.map { localize($0) } : bar.titles
        if bar.titles != titles {
            bar.set(titles: titles, selected: spec.selected)
        } else if applied?.selected != spec.selected {
            bar.set(selected: spec.selected, animated: applied != nil)
        }
        if refreshTitles || applied?.label != spec.label {
            bar.set(label: spec.label.map { localize($0) })
        }
        sections?.applied = spec
    }

    static func isSelectableSection(_ index: Int, providedIds: [String]?, staticCount: Int) -> Bool {
        index >= 0 && index < (providedIds?.count ?? staticCount)
    }

    public func selectSection(id: String) {
        guard let index = sections?.ids?.firstIndex(of: id) else { return }
        userSelectedSection(index)
    }

    public func prepareSection(id: String) {
        guard let sections, let index = sections.ids?.firstIndex(of: id), !NSIsEmptyRect(sections.container.view.bounds) else { return }
        sections.container.prewarmPage(index)
    }

    private func userSelectedSection(_ index: Int) {
        guard let state = sections,
              LoomScreenController.isSelectableSection(index, providedIds: sectionControllerProvider == nil ? nil : state.ids, staticCount: sectionControllers.count) else { return }
        let reselected = state.container.selectedIndex == index
        state.container.select(index, true)
        if reselected, state.requested != index {
            state.requested = index
            writeSection(index)
        }
    }

    private func sectionDidChange(_ index: Int) {
        guard let state = sections else { return }
        state.requested = index
        writeSection(index)
    }

    private func writeSection(_ index: Int) {
        guard let slot = sectionsSlot, let view = loomView, case var .record(current)? = view.runtime.value(of: slot),
              current["selected"]?.asInt != index else { return }
        current["selected"] = .int(index)
        view.runtime.set(slot, .record(current))
        handle("section", [.int(index)])
    }

    func insetSectionsForSearch(_ shown: Bool) {
        guard let state = sections else { return }
        if let bar = contentSectionsBar {
            bar._change(opacity: shown ? 0 : 1, animated: true)
            return
        }
        var insets = containerContentInsets
        if shown {
            insets.top += LoomSearchBand.height
        }
        state.container.updateContainerContentInsets(insets, transition: .animated(duration: 0.2, curve: .easeOut))
    }

    public var selectedSectionIndex: Int? { sections?.container.selectedIndex }

    public var selectedSectionId: String? {
        guard let sections, let ids = sections.ids, ids.indices.contains(sections.container.selectedIndex) else { return nil }
        return ids[sections.container.selectedIndex]
    }

    var sectionsAllowSwipeBack: Bool { sections.map { $0.container.selectedIndex == 0 } ?? true }

    func sectionsWillAppear(_ animated: Bool) {
        sectionsAppearance = .appearing(animated)
        sections?.container.viewWillAppear(animated)
    }

    func sectionsDidAppear(_ animated: Bool) {
        sectionsAppearance = .visible
        sections?.container.viewDidAppear(animated)
    }

    func sectionsWillDisappear(_ animated: Bool) {
        sectionsAppearance = .hidden
        sections?.container.viewWillDisappear(animated)
    }

    func sectionsDidDisappear(_ animated: Bool) { sections?.container.viewDidDisappear(animated) }
}
