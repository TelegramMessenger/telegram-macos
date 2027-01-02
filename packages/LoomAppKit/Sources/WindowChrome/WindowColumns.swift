import Foundation
import LoomApp; import LoomUI

public final class WindowColumns {
    public struct Settings {
        let width: () -> CGFloat, setWidth: (CGFloat) -> Void
        let isNarrow: () -> Bool, setNarrow: (Bool) -> Void

        public init(width: @escaping () -> CGFloat, setWidth: @escaping (CGFloat) -> Void, isNarrow: @escaping () -> Bool, setNarrow: @escaping (Bool) -> Void) {
            (self.width, self.setWidth, self.isNarrow, self.setNarrow) = (width, setWidth, isNarrow, setNarrow)
        }
    }

    private static let narrowWidth: CGFloat = 90, listMinimum: CGFloat = 300
    public static let minimumSize = CGSize(width: 380, height: 550)

    public let split: LoomSplit
    public var willChange: ((LoomSplitState) -> Void)?
    public var didChange: ((LoomSplitState) -> Void)?
    public var emptyPage: (() -> LoomScreenHost)?
    public var holdsKeyboard: (LoomPlatformView) -> Bool = { _ in false }
    private var displaced: (field: LoomFocusTarget, host: LoomPlatformView, holder: LoomFocusTarget?)?
    private let settings: Settings
    private let list: () -> LoomScreenHost
    private let content: LoomNavigationHost

    public init(frame: CGRect, list: @escaping () -> LoomScreenHost, content: LoomNavigationHost, settings: Settings) {
        split = LoomSplit(frame: frame)
        (self.list, self.content, self.settings) = (list, content, settings)
        split.canFold = { true }
        split.collapseToSingle = true
        split.columnMinimums = (Self.listMinimum, Self.minimumSize.width)
        split.setRange(min: 650, max: 1250, state: .dual)
    }

    public func start() {
        split.mustMinimisize = settings.isNarrow()
        split.changed = { [weak self] in self?.show($0) }
        split.resized = { [weak self] in
            self?.settings.setWidth($0)
            self?.resizeList()
        }
        split.needsLayout = true
    }

    private func show(_ state: LoomSplitState) {
        let narrow = state == .minimisize && !split.isAutoMinimisize
        if settings.isNarrow() != narrow { settings.setNarrow(narrow) }
        split.mustMinimisize = narrow
        keepKeyboard()
        willChange?(state)
        let list = list()
        switch state {
        case .single:
            if split.contains(pane: list) { split.remove(pane: list) }
        case .dual, .minimisize:
            let width = state == .dual ? settings.width() : Self.narrowWidth
            if let empty = emptyPage?(), content.empty !== empty { content.empty = empty }
            if split.contains(pane: list) {
                split.setWidth(width, of: list)
            } else {
                split.insert(pane: list, min: width, max: width, at: split.fixedPaneCount)
            }
        case .none, .triple:
            return
        }
        if !split.contains(pane: content) {
            split.insert(pane: content, min: Self.minimumSize.width, at: split.fixedPaneCount + (state == .single ? 0 : 1))
        }
        if state == .single, content.empty !== list { content.empty = list }
        if state != .minimisize || !split.isFolding { didChange?(state) }
        DispatchQueue.main.async { [weak self] in self?.returnKeyboard(narrow: state == .single) }
    }

    private func keepKeyboard() {
        var host: LoomPlatformView = split.view
        guard displaced == nil, let field = host.window?.focusTarget, holdsKeyboard(host) else { return }
        while let next = host.subviews.first(where: holdsKeyboard) { host = next }
        displaced = (field, host, nil)
    }

    private func returnKeyboard(narrow: Bool) {
        guard let (field, host, holder) = displaced else { return }
        let taken = split.view.window?.focusTarget
        if host.window == nil && narrow { return displaced = (field, host, holdsKeyboard(split.view) ? taken : nil) }
        displaced = nil
        if !host.isHiddenOrHasHiddenAncestor && (taken == nil || taken === holder) { host.window?.makeFirstResponder(field) }
    }

    public func resizeList() {
        if split.state == .dual { split.setWidth(settings.width(), of: list()) }
    }
}
