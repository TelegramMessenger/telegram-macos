import Cocoa
import TGUIKit
import LoomCore
import LoomUI

enum ChatScreenSlot: String, CaseIterable {
    case history
    case chrome
    case monoforum
    case input
    case header
    case overlay

    var media: String {
        "screen:" + rawValue
    }
}

final class ChatScreenSlotView: View {
    private(set) var slot: ChatScreenSlot = .history

    convenience init(slot: ChatScreenSlot) {
        self.init(frame: .zero)
        self.slot = slot
    }

    required init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        backgroundColor = .clear
        layer?.masksToBounds = false
        autoresizesSubviews = false
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func hitTest(_ point: NSPoint) -> NSView? {
        let hit = super.hitTest(point)
        return hit === self ? nil : hit
    }

    var hostView: NSView? {
        var view = superview
        while let current = view, !(current is ChatScreenLoomRootView) {
            view = current.superview
        }
        return view?.superview
    }

    override var nextResponder: NSResponder? {
        get {
            hostView ?? super.nextResponder
        }
        set {
            super.nextResponder = newValue
        }
    }

    override func isAccessibilityElement() -> Bool {
        false
    }
}

final class ChatScreenSlotControl: LoomNativeControl {
    let view: NSView

    init(_ view: NSView) {
        self.view = view
    }

    func update(_ element: Element, theme: LoomTheme, animated: Bool) {}
}

final class ChatScreenLoomRootView: NSView {
    weak var loomView: NSView?

    override var isFlipped: Bool {
        true
    }

    override func hitTest(_ point: NSPoint) -> NSView? {
        let hit = super.hitTest(point)
        if hit === self || (hit != nil && hit === loomView) {
            return nil
        }
        return hit
    }

    override func isAccessibilityElement() -> Bool {
        false
    }
}

#if DEBUG
enum ChatScreenLoomDebug {
    static var slotReattaches = 0
}
#endif

final class ChatScreenSlots {
    private let controls: [ChatScreenSlot: ChatScreenSlotControl]
    let byMedia: [String: ChatScreenSlotControl]
    private var attached = false

    init(chrome: ChatScreenChromeView?) {
        var controls: [ChatScreenSlot: ChatScreenSlotControl] = [:]
        var byMedia: [String: ChatScreenSlotControl] = [:]
        for slot in ChatScreenSlot.allCases {
            let view: NSView
            if slot == .chrome {
                guard let chrome else { continue }
                view = chrome
            } else {
                view = ChatScreenSlotView(slot: slot)
            }
            let control = ChatScreenSlotControl(view)
            controls[slot] = control
            byMedia[slot.media] = control
        }
        self.controls = controls
        self.byMedia = byMedia
    }

    func view(_ slot: ChatScreenSlot) -> NSView? {
        controls[slot]?.view
    }

    var views: [NSView] {
        ChatScreenSlot.allCases.compactMap { controls[$0]?.view }
    }

    func ensure(in loom: NSView, rect: NSRect) {
        for slot in ChatScreenSlot.allCases {
            guard let current = view(slot) else { continue }
            if current.superview !== loom {
                #if DEBUG
                if current.superview != nil || attached {
                    ChatScreenLoomDebug.slotReattaches += 1
                }
                #endif
                loom.addSubview(current)
            }
            if current.frame != rect {
                current.frame = rect
            }
        }
        attached = true
        order(in: loom)
    }

    private func order(in loom: NSView) {
        var previous: NSView?
        for slot in ChatScreenSlot.allCases {
            guard let current = view(slot), current.superview === loom else { continue }
            if let previous {
                let subviews = loom.subviews
                if let lower = subviews.firstIndex(where: { $0 === previous }), let upper = subviews.firstIndex(where: { $0 === current }), upper < lower {
                    loom.addSubview(current, positioned: .above, relativeTo: previous)
                }
            }
            previous = current
        }
    }

    func accessibleSubviews(chrome: NSView?) -> [NSView] {
        var result: [NSView] = []
        for slot in ChatScreenSlot.allCases {
            if slot == .chrome, let chrome {
                result.append(chrome)
            } else {
                result.append(contentsOf: view(slot)?.subviews ?? [])
            }
        }
        return result
    }
}
