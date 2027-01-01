import PlatformServices; import ColorPalette; import LoomCore
import Foundation
import InputDataUI
import TelegramTheme
import SwiftSignalKit
public protocol HostedRowOwner: AnyObject {
    var rowOwnerWidth: CGFloat { get }
    func rowOwnerReload(_ item: HostedRowItem, animated: Bool, presentAsNew: Bool)
    func rowOwnerNoteHeight(of item: HostedRowItem, animated: Bool)
    func rowOwnerView(for item: HostedRowItem, makeIfNecessary: Bool) -> HostedRowView?
}

open class HostedRowItem {

    public weak var owner: HostedRowOwner? {
        didSet {
            ownerDidUpdate()
        }
    }
    public let initialSize: NSSize

    open func ownerDidUpdate() {
    }

    open var isSelectable: Bool { true }

    open var canBeAnchor: Bool {
        return true
    }

    open func resizeAnchor(previous: HostedRowItem) -> HostedRowResizeAnchor? {
        return nil
    }

    open var animatable: Bool {
        return true
    }

    open var ignoreAtInitialization: Bool {
        return false
    }

    open var instantlyResize: Bool {
        return false
    }

    open private(set) var height: CGFloat = 60

    open var backdorColor: PlatformColor {
        return presentation.colors.background
    }

    public var oldWidth: CGFloat = 0
    public var premeasuredWidth: CGFloat?

    private var _stableIdValue: AnyHashable = 0

    open var width: CGFloat {
        if Thread.isMainThread, let owner, owner.rowOwnerWidth > 0 {
            return owner.rowOwnerWidth
        } else if oldWidth == 0 {
            return initialSize.width
        }
        return oldWidth
    }

    open var stableId: AnyHashable {
        return _stableIdValue
    }

    open var index: Int {
        if let _index = _index {
            return _index
        } else {
            return -1
        }
    }

    public var _index: Int? = nil

    public init(_ initialSize: NSSize) {
        self.initialSize = initialSize
    }

    public init(_ initialSize: NSSize, stableId: AnyHashable) {
        self.initialSize = initialSize
        _stableIdValue = stableId
    }

    public var menuPresentation: ColorPalette { presentation.colors }

    open var menuAdditionView: Signal<PlatformWindow?, NoError> {
        return .single(nil)
    }

    open var menuSideView: Signal<PlatformWindow?, NoError> {
        return .single(nil)
    }

    open func menuItems(in location: NSPoint) -> Signal<[ContextMenuItem], NoError> {
        return .single([])
    }

    public func redraw(animated: Bool = false, presentAsNew: Bool = false) -> Void {
        if index != -1, let owner {
            owner.rowOwnerReload(self, animated: animated, presentAsNew: presentAsNew)
        }
    }

    public func noteHeightOfRow(animated: Bool = false) {
        if self.index != -1, let owner {
            owner.rowOwnerNoteHeight(of: self, animated: animated)
        }
    }

    open func canMultiselectTextIn(_: NSPoint) -> Bool {
        return view != nil
    }

    open var accessibilityLabel: String? {
        return nil
    }

    open var accessibilityValue: String? {
        return nil
    }

    open var accessibilityCustomActions: [PlatformAccessibilityAction]? {
        return nil
    }

    open var accessibilityRole: PlatformAccessibilityRole? {
        return nil
    }

    open var accessibilityHelp: String? {
        return nil
    }

    open var accessibilityIsEnabled: Bool {
        return true
    }

    open var accessibilityIncludesChildren: Bool {
        return true
    }

    open var accessibilityToggleState: Bool? {
        return nil
    }

    open var accessibilityIsSelected: Bool {
        return false
    }

    open var accessibilityIsSpacer: Bool {
        return false
    }

    open var accessibilityHasContent: Bool {
        return accessibilityLabel != nil
    }

    open var accessibilityIsAdjustable: Bool {
        return accessibilityRole == .slider || accessibilityRole == .incrementor
    }

    open func accessibilityPerformIncrement() -> Bool {
        return false
    }

    open func accessibilityPerformDecrement() -> Bool {
        return false
    }

    open func accessibilityPerformPress() -> Bool {
        return false
    }

    open var allowsBackgroundHit: Bool { true }

    open func viewClass() -> AnyClass {
        return HostedRowView.self
    }

    public var hostsRowView: Bool {
        ObjectIdentifier(viewClass()) == ObjectIdentifier(HostedRowView.self)
    }

    open var view: HostedRowView? {
        assert(Thread.isMainThread)
        if let owner {
            return owner.rowOwnerView(for: self, makeIfNecessary: false)
        }
        return nil
    }

    @discardableResult open func makeSize(_ width: CGFloat = CGFloat.greatestFiniteMagnitude, oldWidth: CGFloat = 0) -> Bool {
        self.oldWidth = width
        return true
    }
}

extension HostedRowItem {
    private var accessibilityStateReplacesValue: Bool {
        guard accessibilityToggleState != nil else {
            return false
        }
        switch accessibilityRole {
        case .checkBox?, .radioButton?:
            return true
        default:
            return false
        }
    }

    public var accessibilitySpokenLabel: String? {
        guard accessibilityStateReplacesValue, let value = accessibilityValue, !value.isEmpty else {
            return accessibilityLabel.map(String.spokenLabel)
        }
        guard let label = accessibilityLabel, !label.isEmpty else {
            return String.spokenLabel(value)
        }
        return String.spokenLabel("\(label), \(value)")
    }

    public var accessibilitySpokenValue: Any? {
        if accessibilityStateReplacesValue, let toggle = accessibilityToggleState {
            return NSNumber(value: toggle ? 1 : 0)
        }
        if let value = accessibilityValue {
            return String.spokenLabel(value)
        }
        if accessibilityRole == .staticText {
            return accessibilityLabel.map(String.spokenLabel)
        }
        if let toggle = accessibilityToggleState {
            return NSNumber(value: toggle ? 1 : 0)
        }
        return nil
    }

    public var spoken: Value {
        guard accessibilityHasContent, !accessibilityIsSpacer else { return .null }
        return .record(["label": .string(accessibilitySpokenLabel ?? ""), "role": accessibilityRole.map { .string($0.rawValue) } ?? .null,
                        "value": (accessibilitySpokenValue as? String).map(Value.string) ?? (accessibilitySpokenValue as? NSNumber).map { .int($0.intValue) } ?? .null, "help": accessibilityHelp.map(Value.string) ?? .null,
                        "selected": .bool(accessibilityIsSelected), "actions": .list((accessibilityCustomActions ?? []).map { .string($0.name) })])
    }

    public func performSpoken(_ action: String, _ values: [Value]) {
        if action == "press" { _ = accessibilityPerformPress() }
        if action == "action", let index = values.first?.asInt, let actions = accessibilityCustomActions, actions.indices.contains(index) { _ = actions[index].perform() }
    }
}
