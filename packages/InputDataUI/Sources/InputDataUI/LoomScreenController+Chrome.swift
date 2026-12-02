import Cocoa
import ColorPalette
import TGUIKit
import KeyboardKey
import TelegramTheme
import LoomCore
import LoomUI

public struct LoomSearchBandStyle {
    let background: NSColor
    let search: SearchTheme?
    let cancel: CGImage
    let cornerRadius: CGFloat

    public init(background: NSColor, search: SearchTheme?, cancel: CGImage, cornerRadius: CGFloat) {
        self.background = background
        self.search = search
        self.cancel = cancel
        self.cornerRadius = cornerRadius
    }
}

final class LoomSearchBand: View {
    static let height: CGFloat = 50

    let searchView = SearchView(frame: NSZeroRect)
    let cancelButton = ImageButton()
    var onCancel: (() -> Void)?
    var onQuery: ((String) -> Void)?

    required init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        addSubview(searchView)
        addSubview(cancelButton)
        cancelButton.set(handler: { [weak self] _ in
            self?.onCancel?()
        }, for: .Click)
        searchView.searchInteractions = SearchInteractions({ [weak self] state, _ in
            self?.onQuery?(state.request)
        }, { [weak self] state in
            self?.onQuery?(state.request)
        })
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    func applyTheme(_ style: LoomSearchBandStyle? = nil) {
        backgroundColor = style?.background ?? theme.colors.background
        border = style == nil ? [.Bottom] : []
        layer?.cornerRadius = style?.cornerRadius ?? 0
        searchView.searchTheme = style?.search
        cancelButton.set(image: style?.cancel ?? theme.icons.chatSearchCancel, for: .Normal)
        _ = cancelButton.sizeToFit()
        needsLayout = true
    }

    func focus() {
        searchView.layout()
        _ = window?.makeFirstResponder(searchView.input)
        searchView.change(state: .Focus, false)
    }

    override func layout() {
        super.layout()
        searchView.setFrameSize(NSMakeSize(max(0, bounds.width - cancelButton.frame.width - 30), 30))
        searchView.centerY(x: 10)
        cancelButton.centerY(x: searchView.frame.maxX + 10)
    }
}

private func field(_ value: Value?, _ key: String) -> Value? {
    if case let .record(record)? = value { return record[key] }
    return nil
}

private struct LoomMenuAnchor {
    weak var view: NSView?
    let event: NSEvent
}

private var loomMenuAnchor: LoomMenuAnchor?

extension LoomView {
    var menuAnchor: (view: NSView, event: NSEvent)? {
        guard let anchor = loomMenuAnchor, let view = anchor.view, view.window === window else { return nil }
        return (view, anchor.event)
    }
}

extension LoomScreenController {
    private var searchSlot: String? { meta["search"]?.asString }
    private var rightButtonSlot: String? { meta["rightButton"]?.asString }
    private var takesKeys: Bool { document.handlers.contains { $0.name == "key" || $0.name == "fieldKey" } }
    private var takesPaste: Bool { document.handlers.contains { $0.name == "paste" } }
    private var takesSwipes: Bool { document.handlers.contains { $0.name == "swipe" } }

    func syncChrome(animated: Bool) {
        syncSearch(animated: animated)
        syncRightButton()
        syncBarButtons()
        syncSections()
    }

    func updateChromeTheme() {
        searchBand?.updateLocalizationAndTheme(theme: theme)
        refreshSearchBandStyle()
        appliedRightButton = nil
        syncRightButton()
        syncBarButtons(force: true)
        syncSectionsBar()
        sections?.container.updateLocalizationAndTheme(theme: theme)
    }

    private func syncSearch(animated: Bool) {
        guard let slot = searchSlot, let view = loomView else { return }
        let shown = view.runtime.value(of: slot)?.isTruthy ?? false
        guard shown != searchShown else { return }
        searchShown = shown
        let band = searchBand ?? makeSearchBand()
        let target = searchBandFrame(shown: shown)
        insetSectionsForSearch(shown)
        if contentSectionsBar?.contentHeight != nil {
            if shown {
                band.frame = target
                band.isHidden = false
                band.layer?.opacity = 1
                if animated {
                    band.layer?.animateAlpha(from: 0, to: 1, duration: 0.2)
                    band.layer?.animatePosition(from: NSPoint(x: target.minX, y: target.minY - 10), to: target.origin, duration: 0.4, timingFunction: .spring)
                }
                band.focus()
            } else {
                band._change(opacity: 0, animated: animated, completion: { [weak self, weak band] completed in
                    if completed, self?.searchShown == false {
                        band?.isHidden = true
                        band?.layer?.opacity = 1
                    }
                })
                band.searchView.cancel(animated)
                reportQuery("")
            }
            return
        }
        if shown {
            band.isHidden = false
            band.change(pos: target.origin, animated: animated)
            band.focus()
        } else {
            band.change(pos: target.origin, animated: animated, completion: { [weak self, weak band] completed in
                if completed, self?.searchShown == false { band?.isHidden = true }
            })
            band.searchView.cancel(animated)
            reportQuery("")
        }
    }

    private func makeSearchBand() -> LoomSearchBand {
        let band = LoomSearchBand(frame: searchBandFrame(shown: false))
        band.cancelButton.setAccessibilityLabel(localize("VoiceOver.Common.Close"))
        band.applyTheme(contentSectionsBar?.searchBandStyle)
        band.searchView.isLoading = searchIsLoading
        band.isHidden = true
        band.onQuery = { [weak self] query in
            guard let self = self, self.searchShown else { return }
            self.reportQuery(query)
        }
        band.onCancel = { [weak self] in
            guard let self = self, let slot = self.searchSlot else { return }
            self.set(slot, .bool(false))
            self.reportQuery("", force: true)
        }
        view.addSubview(band, positioned: .above, relativeTo: contentSectionsBar ?? sections?.container.view ?? loomView)
        searchBand = band
        return band
    }

    func layoutSearchBand() {
        searchBand?.frame = searchBandFrame(shown: searchShown)
    }

    private func searchBandFrame(shown: Bool) -> NSRect {
        let frame = sectionsSearchBandFrame(view.bounds.size) ?? NSRect(x: 0, y: contentTopInset, width: view.bounds.width, height: LoomSearchBand.height)
        return shown ? frame : frame.offsetBy(dx: 0, dy: -frame.height)
    }

    public func refreshSearchBandStyle() {
        searchBand?.applyTheme(contentSectionsBar?.searchBandStyle)
    }

    private func reportQuery(_ query: String, force: Bool = false) {
        guard force || query != reportedQuery else { return }
        reportedQuery = query
        handle("search", [.string(query)])
    }

    func makeRightButton() -> BarView? {
        guard let slot = rightButtonSlot else { return nil }
        let spec = loomView?.runtime.value(of: slot) ?? document.state.first { $0.name == slot }?.initial ?? .null
        guard let image = environment.context.theme.images?(field(spec, "image")?.text ?? "") else { return nil }
        let bar = ImageBarView(controller: self, image)
        bar.button.set(handler: { [weak self, weak bar] _ in
            guard let self = self, let button = bar?.button else { return }
            self.rightButtonClicked(button)
        }, for: .Click)
        appliedRightButton = nil
        apply(spec, to: bar)
        return bar
    }

    private func syncRightButton() {
        guard let slot = rightButtonSlot, let spec = loomView?.runtime.value(of: slot), let bar = rightBarView as? ImageBarView else { return }
        apply(spec, to: bar)
    }

    private func apply(_ spec: Value, to bar: ImageBarView) {
        guard spec != appliedRightButton else { return }
        let previous = appliedRightButton
        appliedRightButton = spec
        if previous == nil || field(previous, "image") != field(spec, "image"), let image = environment.context.theme.images?(field(spec, "image")?.text ?? "") {
            bar.set(image: image)
        }
        bar.button.setAccessibilityLabel(field(spec, "label").map { localize($0.text) })
        bar.button.isHidden = field(spec, "hidden")?.isTruthy ?? false
    }

    private func rightButtonClicked(_ button: NSView) {
        handleAnchored("rightButton", to: button)
    }

    func handleAnchored(_ name: String, _ arguments: [Value] = [], to view: NSView?) {
        guard let view, let event = NSApp.currentEvent else {
            handle(name, arguments)
            return
        }
        loomMenuAnchor = LoomMenuAnchor(view: view, event: event)
        handle(name, arguments)
        loomMenuAnchor = nil
    }

    public func passKey() {
        loomView?.passEvent()
    }

    func runKey(_ name: String, send: Bool = false) -> Bool {
        guard takesKeys, let view = loomView else { return false }
        if view.fieldKey(name, send: send) { return true }
        return view.handleTaking("key", [.string(name), LoomView.keyModifiers(NSApp.currentEvent?.modifierFlags ?? [])])
    }

    func installSwipeHandler() {
        guard takesSwipes, let window = window else { return }
        window.set(mouseHandler: { [weak self] event in
            guard let self, let direction = LoomScreenController.swipeDirection(deltaX: event.deltaX), let view = self.loomView else { return .rejected }
            return view.handleTaking("swipe", [.int(direction)]) ? .invoked : .rejected
        }, with: self, for: .swipe, priority: .modal)
    }

    static func swipeDirection(deltaX: CGFloat) -> Int? {
        if deltaX > 0 { return -1 }
        if deltaX < 0 { return 1 }
        return nil
    }

    func removeSwipeHandler() {
        guard takesSwipes, let window = window else { return }
        window.remove(object: self, for: .swipe)
    }

    func installPasteHandler() {
        guard takesPaste, pasteWindow == nil, let window = window else { return }
        let previous = window.pastehandler
        pasteWindow = window
        previousPasteHandler = previous
        window.pastehandler = { [weak self] in
            if let self, let view = self.loomView, let text = NSPasteboard.general.string(forType: .string), view.paste(text) {
                return true
            }
            return previous?() ?? false
        }
    }

    func removePasteHandler() {
        guard let window = pasteWindow else { return }
        window.pastehandler = previousPasteHandler
        pasteWindow = nil
        previousPasteHandler = nil
    }

    func installKeyHandlers() {
        guard let window = window else { return }
        if !takesKeys, document.hasKeyFields {
            for key in LoomScreenController.keyFieldKeys {
                window.set(handler: { [weak self] _ in
                    self?.passToKeyField(key) ?? .rejected
                }, with: self, for: key, priority: .modal, modifierFlags: nil)
            }
        }
        guard takesKeys else { return }
        window.set(handler: { [weak self] _ in
            guard let self = self else { return .rejected }
            return self.runKey("delete") ? .invoked : .rejected
        }, with: self, for: .Delete, priority: .medium, modifierFlags: nil)
        window.set(handler: { [weak self] _ in
            guard let self = self else { return .rejected }
            return self.runKey("search") ? .invoked : .rejected
        }, with: self, for: .F, priority: .medium, modifierFlags: [.command])
        for (key, name) in LoomScreenController.navigationKeys {
            window.set(handler: { [weak self] _ in
                guard let self = self else { return .rejected }
                return self.runKey(name) ? .invoked : self.passToKeyField(key)
            }, with: self, for: key, priority: .modal, modifierFlags: nil)
        }
        for (key, name) in LoomScreenController.commandKeys {
            window.set(handler: { [weak self] _ in
                guard let self = self else { return .rejected }
                return self.runKey(name) ? .invoked : .rejected
            }, with: self, for: key, priority: .modal, modifierFlags: [.command])
        }
    }

    func removeKeyHandlers() {
        guard let window = window else { return }
        if !takesKeys, document.hasKeyFields {
            for key in LoomScreenController.keyFieldKeys {
                window.remove(object: self, for: key)
            }
        }
        guard takesKeys else { return }
        window.remove(object: self, for: .Delete)
        window.remove(object: self, for: .F, modifierFlags: [.command], forceCheckFlags: true)
        for (key, _) in LoomScreenController.navigationKeys {
            window.remove(object: self, for: key)
        }
        for (key, _) in LoomScreenController.commandKeys {
            window.remove(object: self, for: key, modifierFlags: [.command], forceCheckFlags: true)
        }
    }

    private func passToKeyField(_ key: KeyboardKey) -> KeyHandlerResult {
        loomView?.keyFieldTakes(key.rawValue) == true ? .invokeNext : .rejected
    }

    private static let keyFieldKeys: [KeyboardKey] = LoomView.keyFieldKeyCodes.compactMap { KeyboardKey(rawValue: $0) }

    private static let navigationKeys: [(KeyboardKey, String)] = [(.UpArrow, "up"), (.DownArrow, "down"), (.LeftArrow, "left"), (.RightArrow, "right"), (.Tab, "tab"), (.PageUp, "pageUp"), (.PageDown, "pageDown"), (.Home, "home"), (.End, "end")]
    private static let commandDigitKeys: [(KeyboardKey, String)] = {
        let digits: [KeyboardKey] = [.Zero, .One, .Two, .Three, .Four, .Five, .Six, .Seven, .Eight, .Nine]
        return digits.enumerated().map { index, key in (key, "cmd\(index)") }
    }()
    private static let commandLetterKeys: [(KeyboardKey, String)] = [(.R, "cmdR"), (.T, "cmdT")]
    private static let commandKeys: [(KeyboardKey, String)] = commandDigitKeys + commandLetterKeys
}
