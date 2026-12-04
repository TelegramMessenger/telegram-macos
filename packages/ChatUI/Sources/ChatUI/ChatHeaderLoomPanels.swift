import Cocoa
import InputDataUI
import Localization
import LoomCore
import LoomTelegram
import LoomUI
import SwiftSignalKit
import TelegramContext
import TelegramTheme
import TGUIKit

class ChatHeaderLoomPanelView: Control, ChatHeaderProtocol {
    class var screenId: String { "" }

    class var childControlIds: Set<String> { [] }

    class var rendersInitially: Bool { true }

    let chatInteraction: ChatInteraction
    private(set) var headerState: ChatHeaderState
    private var screen: LoomEmbeddedScreen?
    private var panel: ValuePromise<Value>?
    private var awaitsFirstRender = false
    let images: LoomImageSource?
    private var language = ObjectIdentifier(appCurrentLanguage)
    private(set) var layoutMotion = ChatHeaderLoomMotion.none

    class func makeImages(_ chatInteraction: ChatInteraction) -> LoomImageSource? {
        nil
    }

    func prepare(_ state: ChatHeaderState) {}

    private(set) weak var document: ChatHeaderDocumentView?
    private(set) var documentKey: String = ""

    required init?(_ chatInteraction: ChatInteraction, environment: LoomUIEnvironment, state: ChatHeaderState, frame: NSRect, document: ChatHeaderDocumentView? = nil, documentKey: String? = nil) {
        self.chatInteraction = chatInteraction
        self.headerState = state
        self.images = type(of: self).makeImages(chatInteraction)
        super.init(frame: frame)
        let panelType = type(of: self)
        if let document {
            self.document = document
            self.documentKey = document.attach(self, key: documentKey)
            backgroundColor = .clear
            prepare(state)
            document.set(self, initialRecord(state))
            return
        }
        prepare(state)
        let panel = ValuePromise<Value>(initialRecord(state), ignoreRepeated: true)
        self.panel = panel
        let libraries = ChatHeaderLoomPanels.libraries(chatInteraction, panel: panel.get(), perform: { [weak self] _, action, arguments in
            self?.perform(action, arguments: arguments)
        })
        guard let screen = LoomEmbeddedScreen(
            .bundled(id: panelType.screenId, bundle: .module),
            environment: environment,
            account: nil,
            frame: bounds,
            libraries: libraries,
            images: images ?? (chatInteraction.interactionContext as? LoomUIContextProviding)?.loomImages,
            media: { [weak self] element, _ in self?.media(element) },
            rendersInitially: panelType.rendersInitially
        ) else { return nil }
        self.screen = screen
        awaitsFirstRender = !panelType.rendersInitially
        screen.view.autoresizingMask = [.width, .height]
        addSubview(screen.view)
        backgroundColor = .clear
    }

    required init?(coder: NSCoder) { nil }

    required init(frame frameRect: NSRect) {
        fatalError("init(frame:) has not been implemented")
    }

    class func record(_ state: ChatHeaderState, chatInteraction: ChatInteraction) -> Value {
        .null
    }

    func initialRecord(_ state: ChatHeaderState) -> Value {
        type(of: self).record(state, chatInteraction: chatInteraction)
    }

    func applyPresentation(_ presentation: TelegramPresentationTheme?) {
        screen?.presentationOverride = presentation === theme ? nil : presentation
    }

    override func updateLocalizationAndTheme(theme: PresentationTheme) {
        super.updateLocalizationAndTheme(theme: theme)
        applyPresentation(theme as? TelegramPresentationTheme)
        let current = ObjectIdentifier(appCurrentLanguage)
        guard current != language else { return }
        language = current
        if ChatHeaderLoomPanels.followsHeaderState(type(of: self).screenId) {
            update(with: headerState, animated: false)
        }
    }

    func perform(_ action: LoomChatHeaderAction, arguments: [Value]) {}

    func media(_ element: Element) -> LoomNativeControl? {
        nil
    }

    func push(_ value: Value) {
        if let document {
            document.set(self, value)
        } else {
            panel?.set(value)
            if awaitsFirstRender {
                awaitsFirstRender = false
                screen?.view.updateNow()
            }
        }
    }

    var loomScreen: LoomEmbeddedScreen? {
        document?.screen ?? screen
    }

    var tappedElementId: String?

    var menuAnchor: View {
        guard let document else { return self }
        if let tappedElementId, let anchor = document.anchor(for: tappedElementId, slot: ChatHeaderDocumentView.menuSlot(documentKey)) as? View {
            return anchor
        }
        return document
    }

    deinit {
        if !documentKey.isEmpty {
            let key = documentKey
            let document = self.document
            DispatchQueue.main.async { [weak document] in
                document?.detach(key)
            }
        }
    }

    private weak var pressTarget: NSView?
    private var pressStretchesGlass = false

    override func hitTest(_ point: NSPoint) -> NSView? {
        guard let hit = super.hitTest(point) else { return nil }
        guard interactiveGlassView != nil, let content = screen?.view, hit !== self, hit === content || hit.isDescendant(of: content) else { return hit }
        pressTarget = hit
        return self
    }

    private var pressedChild: String?

    private func childControl(at event: NSEvent) -> String? {
        guard let loomView = loomScreen?.view else { return nil }
        let point = loomView.convert(event.locationInWindow, from: nil)
        let ids = type(of: self).childControlIds
        return loomView.deepestElement(at: point, where: { ids.contains($0.style.id) })?.style.id
    }

    func childPressDidChange(_ id: String, pressed: Bool) {}

    func menuEvent() -> NSEvent? {
        if let event = loomScreen?.view.menuEvent {
            return event
        }
        let window = menuAnchor.window
        if let event = NSApp.currentEvent, event.window === window, [.leftMouseDown, .leftMouseUp, .rightMouseDown, .rightMouseUp].contains(event.type) {
            return event
        }
        guard let window else { return nil }
        return NSEvent.mouseEvent(with: .leftMouseDown, location: window.mouseLocationOutsideOfEventStream, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1)
    }

    override func mouseDown(with event: NSEvent) {
        pressedChild = childControl(at: event)
        pressStretchesGlass = pressedChild == nil
        if pressStretchesGlass {
            super.mouseDown(with: event)
        }
        if let pressedChild {
            childPressDidChange(pressedChild, pressed: true)
        }
        pressTarget?.mouseDown(with: event)
    }

    override func mouseDragged(with event: NSEvent) {
        if pressStretchesGlass {
            super.mouseDragged(with: event)
        }
        if let pressedChild {
            childPressDidChange(pressedChild, pressed: childControl(at: event) == pressedChild)
        }
        pressTarget?.mouseDragged(with: event)
    }

    override func mouseUp(with event: NSEvent) {
        if pressStretchesGlass {
            super.mouseUp(with: event)
            pressStretchesGlass = false
        }
        if let pressedChild {
            self.pressedChild = nil
            childPressDidChange(pressedChild, pressed: false)
        }
        pressTarget?.mouseUp(with: event)
    }

    private var forwardingRightMouse = false

    override func rightMouseDown(with event: NSEvent) {
        guard !forwardingRightMouse, let target = pressTarget else {
            super.rightMouseDown(with: event)
            return
        }
        forwardingRightMouse = true
        target.rightMouseDown(with: event)
        forwardingRightMouse = false
    }

    override func rightMouseUp(with event: NSEvent) {
        guard !forwardingRightMouse, let target = pressTarget else {
            super.rightMouseUp(with: event)
            return
        }
        forwardingRightMouse = true
        target.rightMouseUp(with: event)
        forwardingRightMouse = false
    }

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool {
        pressTarget?.acceptsFirstMouse(for: event) ?? super.acceptsFirstMouse(for: event)
    }

    func update(with state: ChatHeaderState, animated: Bool) {
        headerState = state
        prepare(state)
        push(stateRecord())
    }

    func stateRecord() -> Value {
        let sized = frame.width > 0 ? sizeRecord(frame.size) : nil
        return sized ?? type(of: self).record(headerState, chatInteraction: chatInteraction)
    }

    func remove(animated: Bool) {}

    func measure(_ width: CGFloat) {}

    func sizeRecord(_ size: NSSize) -> Value? {
        nil
    }

    func updateLayout(size: NSSize, transition: ContainedViewLayoutTransition) {
        layoutMotion = ChatHeaderLoomMotion(transition)
        if let value = sizeRecord(size) {
            push(value)
        }
        layoutMotion = .none
        if let view = screen?.view {
            transition.updateFrame(view: view, frame: NSRect(origin: .zero, size: size))
        }
    }

    override func layout() {
        super.layout()
        if let value = sizeRecord(frame.size) {
            push(value)
        }
        screen?.view.frame = bounds
    }
}
