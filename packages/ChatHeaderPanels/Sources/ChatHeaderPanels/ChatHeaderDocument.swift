import Foundation
import ChatCore
import InputDataUI
import LoomCore
import LoomTelegram
import LoomUI
import SwiftSignalKit
import TelegramTheme
import PlatformServices; import FoundationUtils

public final class ChatHeaderDocumentView {
    static let barKeys: Set<String> = ["back", "cluster", "title"]
    static let retireDelay: Double = 0.3

    public let view: LoomView
    private let parts = ChatHeaderDocumentParts()
    private var retiringParts: Set<String> = []
    private var skinObserver: Any?
    private var partImages: [String: LoomImageSource] = [:]
    private var records: [String: Value] = [:]
    private var lastPill: LoomRecord?
    private var result: LoomRecord?
    private var lastClusterActions: (Value, LoomRecord)?
    private var stripMetrics: Value = LoomSkinHost.chatMetrics(for: "chat.screen")
    private var showsStatusDots = false
    private let customTitle: Bool
    private weak var backgroundPresentation: TelegramPresentationTheme?
    private var barBackground: Value = .null
    private var pressMonitor: PlatformObservation?
    private var endTrackedPress: (() -> Void)?
    private var selection: Value = .null
    private let selectionDisposable = MetaDisposable()

    public let scene: ChatHeaderScene
    var onBarAction: ((LoomChatHeaderAction) -> Void)?
    var onWindowChange: ((LoomWindowChange) -> Void)?

    init(_ chatInteraction: ChatInteraction, scene: ChatHeaderScene) {
        self.scene = scene
        view = scene.view
        customTitle = chatInteraction.mode.customChatContents != nil
        scene.sources.document = self
        let forward = view.onEmit
        view.onEmit = { [weak self, weak chatInteraction] name, arguments in
            if name == "headerResult", case let .record(record)? = arguments.first {
                self?.result = record
            } else if let action = LoomChatHeaderAction(rawValue: name), let namespace = arguments.first?.asString {
                self?.perform(action, namespace: namespace, arguments: Array(arguments.dropFirst()))
            } else if name == "restartTopic" {
                chatInteraction?.restartTopic()
            } else if name == "dismiss" {
                chatInteraction?.dismissPeerStatusOptions()
            } else if name == "selection", let chatInteraction, let kind = arguments.first?.asString {
                switch kind {
                case "sendNow":
                    if arguments.count == 4, let text = arguments[1].asString, let ok = arguments[2].asString, let failure = arguments[3].asString {
                        chatInteraction.confirmSendSelectionNow(text, ok: ok, failure: failure)
                    }
                case "delete": chatInteraction.deleteSelectedMessages()
                case "forward": chatInteraction.forwardSelectedMessages()
                case "cancel": chatInteraction.update { $0.withoutSelectionState().withUpdatedRepotMode(nil) }
                case "restriction":
                    if let text = arguments.dropFirst().first?.asString, !text.isEmpty { chatInteraction.showRestrictionToast(text) }
                default: break
                }
            } else if name == "panelGlass" {
                self?.pressGlass(arguments)
            } else if name == "trackHeaderPress" {
                self?.trackPress(arguments)
            } else {
                forward?(name, arguments)
            }
        }
        let windowChanged = view.onWindowChange
        view.onWindowChange = { [weak self] change in
            windowChanged?(change)
            guard let self else { return }
            if case let .attachment(window) = change {
                if window == nil { self.stopTrackingPress() }
                else if self.showsStatusDots { _ = self.view.runtime.handle("statusDots", [.bool(true)]) }
            }
            self.onWindowChange?(change)
        }
        if customTitle {
            view.runtime.set("symbols", .list(ChatHeaderPanelsHooks.shared.scrambleSymbols.map(Value.string)))
        }
        if stripMetrics != .record(LoomRecord()) { view.runtime.set("stripMetrics", stripMetrics) }
        skinObserver = NotificationCenter.default.addObserver(forName: LoomSkinHost.changed, object: nil, queue: nil) { [weak self] _ in self?.skinChanged() }
        selectionDisposable.set((chatInteraction.presentationUpdates |> map { Self.selectionValue($0.value) } |> distinctUntilChanged |> deliverOnMainQueue).start(next: { [weak self] value in
            guard let self, value != self.selection else { return }
            self.selection = value
            _ = self.view.runtime.handle("headerSelection", [["selection": value]])
            self.flush()
        }))
    }

    static func selectionValue(_ state: ChatPresentationInterfaceState) -> Value {
        guard let selection = state.selectionState else { return .null }
        return .record(LoomRecord([
            "count": .int(selection.selectedIds.count), "canDelete": .bool(state.canInvokeBasicActions.delete),
            "canForward": .bool(state.canInvokeBasicActions.forward), "canSendNow": .bool(state.canSendSelectionNow), "report": .bool(state.reportMode != nil),
            "peerKind": .string(state.selectionPeerKind), "reason": .string(state.reportMode.map { String(describing: $0.reason) } ?? ""),
        ]))
    }

    private func skinChanged() {
        let next = LoomSkinHost.chatMetrics(for: "chat.screen")
        guard next != stripMetrics else { return }
        stripMetrics = next
        view.runtime.set("stripMetrics", next)
        view.needsLayout = true
    }

    func request(_ name: String, _ facts: LoomRecord) -> LoomRecord? {
        request(name, [.record(facts)])
    }

    private func request(_ name: String, _ arguments: [Value]) -> LoomRecord? {
        defer { result = nil }
        return view.runtime.handle(name, arguments) ? result : nil
    }

    func clusterActions(_ facts: Value) -> LoomRecord? {
        if let (previous, actions) = lastClusterActions, previous == facts {
            return actions
        }
        guard let actions = clusterRequest("actions", ["customActions": facts]) else { return nil }
        lastClusterActions = (facts, actions)
        return actions
    }

    func clusterRequest(_ command: String, _ facts: LoomRecord) -> LoomRecord? {
        guard case let .record(decision)? = request("headerPlan", facts.merging(["clusterCommand": .string(command)]))?["clusterPolicy"] else { return nil }
        return decision
    }

    func setStatusDots(_ active: Bool) {
        guard showsStatusDots != active else { return }
        showsStatusDots = active
        _ = view.runtime.handle("statusDots", [.bool(active)])
    }

    private var batchDepth = 0
    private var batchFlush = false

    func batch(_ body: () -> Void) {
        batchDepth += 1
        body()
        batchDepth -= 1
        guard batchDepth == 0 else { return }
        prunePartImages()
        let flush = batchFlush
        batchFlush = false
        guard flush || view.hasPendingUpdate else { return }
        view.updateNow()
    }

    private func flush() {
        if batchDepth > 0 {
            batchFlush = true
            return
        }
        flushNow()
    }

    func flushNow() {
        prunePartImages()
        view.updateNow()
    }

    func attach(_ part: ChatHeaderLoomPanelView, key: String?) -> String {
        let resolved = parts.attach(part, key: key)
        retiringParts.remove(resolved)
        partImages[resolved] = part.images
        return resolved
    }

    func detach(_ key: String) {
        guard !key.isEmpty, parts[key] == nil else { return }
        if Self.barKeys.contains(key) {
            removePart(key)
        } else {
            retire(key)
        }
    }

    private func prunePartImages() {
        for key in partImages.keys where parts[key] == nil {
            detach(key)
        }
    }

    private func removePart(_ key: String) {
        parts.remove(key)
        partImages[key] = nil
    }

    private func retire(_ key: String) {
        guard retiringParts.insert(key).inserted else { return }
        DispatchQueue.main.asyncAfter(deadline: .now() + Self.retireDelay) { [weak self] in
            guard let self, self.retiringParts.remove(key) != nil, self.parts[key] == nil else { return }
            self.removePart(key)
            guard self.records.removeValue(forKey: key) != nil else { return }
            self.view.runtime.set("parts", .record(self.records))
        }
    }

    func routesImages(_ key: String) -> Bool {
        parts[key] != nil || partImages[key] != nil
    }

    func imageSource(for key: String) -> LoomImageSource? {
        parts[key]?.images ?? partImages[key]
    }

    var imageSources: [LoomImageSource] {
        parts.imageSources
    }

    func media(_ element: Element) -> LoomNativeControl? { parts.media(element) }
    func hostedLayer(_ element: Element) -> LoomHostedLayer? { parts.hostedLayer(element) }

    func set(_ part: ChatHeaderLoomPanelView, _ value: Value) {
        let key = part.documentKey
        guard !key.isEmpty else { return }
        if customTitle && key == "title" {
            _ = view.runtime.handle("setHeaderTitle", [value, .bool(view.window != nil)])
        } else if Self.barKeys.contains(key) {
            view.runtime.set(key, value)
        } else {
            guard records[key] != value else { return }
            records[key] = value
            view.runtime.set("parts", .record(records))
        }
    }

    func updatePillStatus(_ status: String) {
        guard let lastPill else { return }
        updatePill(lastPill.merging(["value": .string(status)]))
        if view.hasPendingUpdate {
            if batchDepth > 0 {
                batchFlush = true
            } else {
                view.updateNow()
            }
        }
    }

    private func updatePill(_ pill: LoomRecord) {
        guard lastPill != pill else { return }
        lastPill = pill
        view.runtime.set("pillAX", .record(pill))
    }

    func claims(_ point: NSPoint) -> Bool {
        request("headerClaims", [.double(point.x), .double(point.y)])?["claims"]?.isTruthy == true
    }

    func look(_ presentation: TelegramPresentationTheme) -> Value {
        if backgroundPresentation !== presentation {
            backgroundPresentation = presentation
            barBackground = LoomColorComponents.rgbaList(presentation.colors.background.sRGB)
        }
        return ["background": barBackground, "chatTheme": .bool(presentation !== theme), "dark": .bool(presentation.colors.isDark)]
    }

    func placed(pill: LoomRecord) {
        updatePill(pill)
        if view.hasPendingUpdate { flush() }
    }

    func prepareRemoval(animated: Bool) {
        if request("headerRemoval", [.bool(animated)])?["flush"]?.isTruthy == true { flushNow() }
    }

    private func perform(_ action: LoomChatHeaderAction, namespace: String, arguments: [Value]) {
        guard namespace.last == "|" else { return }
        let key = String(namespace.dropLast())
        if key == "bar" {
            onBarAction?(action)
        } else if let part = parts[key] {
            part.tappedElementId = pointerElementId(key: key)
            part.perform(action, arguments: arguments)
        }
    }

    private func pointerElementId(key: String) -> String? {
        guard let window = view.window else { return nil }
        let point = view.convert(window.mouseLocationOutsideOfEventStream, from: nil)
        guard view.bounds.contains(point) else { return nil }
        let prefix = key + "|"
        return view.deepestElement(at: point, where: { $0.style.id.hasPrefix(prefix) })?.style.id
    }

    private func pressGlass(_ arguments: [Value]) {
        guard arguments.count == 4, let id = arguments[0].asString, let phase = arguments[1].asString,
              let dx = arguments[2].asFiniteDouble, let dy = arguments[3].asFiniteDouble,
              let element = view.element(id: id) else { return }
        let transform = phase == "release" ? nil : LoomView.glassPressTransform(size: element.frame.size, stretch: CGPoint(x: dx, y: dy))
        view.pressGlass(id: id, transform: transform, motion: phase == "release" ? .liftOff : phase == "lift" ? .liftOn : .immediate)
    }

    private func trackPress(_ arguments: [Value]) {
        guard arguments.count == 3, let kind = arguments[0].asString, let id = arguments[1].asString else { return }
        stopTrackingPress(notify: false)
        guard arguments[2].isTruthy, let window = view.window, let down = Platform.current.input.currentEvent,
              down.hostWindow === window, down.kind == .mouseDown else { return }
        let start = view.convert(down.locationInWindow, from: nil)
        endTrackedPress = { [weak self] in
            if kind == "call" {
                self?.view.handle("groupCallPressed", [.string(id), false])
            } else {
                self?.view.handle("headerPress", [.string(id), .string(kind), false])
            }
        }
        pressMonitor = Platform.current.input.monitorLocal([.mouseDragged, .mouseUp]) { [weak self, weak window] event in
            guard let self else { return event }
            if event.kind == .mouseUp || self.view.window !== window {
                self.stopTrackingPress()
            } else if event.hostWindow === window {
                let point = self.view.convert(event.locationInWindow, from: nil)
                if kind == "call" {
                    let target = self.view.deepestElement(at: point) {
                        $0.style.id == id + "open" || $0.style.id == id + "join" || $0.style.id == id + "timer"
                    }?.style.id ?? ""
                    self.view.handle("groupCallDrag", [.string(id), .string(target)])
                } else {
                    self.view.handle("headerDrag", [.string(id), .double(point.x - start.x), .double(point.y - start.y), false])
                }
            }
            return event
        }
    }

    private func stopTrackingPress(notify: Bool = true) {
        if let pressMonitor { pressMonitor.cancel() }
        pressMonitor = nil
        let end = endTrackedPress
        endTrackedPress = nil
        if notify { end?() }
    }

    deinit {
        skinObserver.map(NotificationCenter.default.removeObserver)
        stopTrackingPress(notify: false)
        selectionDisposable.dispose()
    }
}
