import Foundation
import InputDataUI
import LocalAgent
import LoomCore
import LoomTelegram
import LoomTelegramAPI
import LoomUI
import PlatformServices
import Postbox
import SwiftSignalKit
import TelegramContext
import TelegramCore
import TelegramCoreBackend
import TelegramUtils

struct AIAssistantTabPresentation: Encodable {
    var floatingAvailable: Bool, floatingShown: Bool, bottomInset: CGFloat
    static func live(bottomInset: CGFloat = 0) -> Self { Self(floatingAvailable: AIFloatingAssistant.isAvailable, floatingShown: AIFloatingAssistant.isShown, bottomInset: bottomInset) }
    var record: Value { (try? LoomValueEncoder.encode(self)) ?? .null }
}

private struct AIAssistantSidebarDrag {
    let section: String, frame: CGRect, startY: CGFloat?
    private(set) var geometry: Value = .null
    mutating func update(in view: LoomView, dy: CGFloat, visible: [String], call: LoomCall) {
        let headers: [Value] = visible.compactMap { k in view.element(id: "section:" + k).map { let r = view.rect(of: $0); return .record(["key": .string(k), "top": .double(r.minY), "middle": .double(r.midY)]) } }
        let endY = view.element(id: "sidebar-end").map { view.rect(of: $0).minY }
        geometry = .record(["section": .string(section), "top": .double(frame.minY), "width": .double(frame.width), "height": .double(frame.height), "startY": .double(startY ?? frame.midY), "dy": .double(dy), "headers": .list(headers), "endY": endY.map { Value.double(Double($0)) } ?? .null])
        call.send("sectionDrag", [geometry])
    }
}

final class AIAssistantSidebarHost: LoomBoundLibrary, LoomPageBackend {
    let context: any AccountContextProtocol, chats: AIAssistantChats, images: any LoomPeerAvatarSource
    var animatedAvatars: [String: (LocalAgentAvatar, TelegramMediaFile)] = [:]
    var onAvatarFinished: ((String) -> Void)?
    var sidebarState: AIAssistantSidebarState?
    var editDisposable = MetaDisposable()
    private var drag: AIAssistantSidebarDrag?

    init?(_ arguments: LoomScreenArguments) {
        guard let context = arguments.context else { return nil }
        let chats = AIAssistantChats.shared(context: context)
        chats.pruneEmptyChats()
        self.context = context; self.chats = chats
        let symbolImages = AIAssistantSidebarSymbols.shared.imageSource(fallback: (context as? LoomUIContextProviding)?.loomImages)
        self.images = LoomPeerAvatars.make(account: context.account, fallback: symbolImages, placeholderFont: { _ in .avatar(8) })
    }
    deinit { editDisposable.dispose() }

    func bind(_ screen: inout LoomScreenConfiguration) {
        screen.state["collapsed"] = .list(AIAssistantSidebar.collapsedProjects.map(Value.string))
        screen.state["savedOrder"] = .list(AIAssistantSidebar.savedSectionOrder.map(Value.string))
        screen.layers = { [weak self] in self?.layer(for: $0) }
        screen.images = images
    }
    func attach(_ screen: LoomScreenController) {
        screen.isEmbeddedPage = true
        screen.pageInsets = NSEdgeInsets()
    }

    func dragSection(_ section: String, dy: CGFloat, ended: Bool, visible: [String], call: LoomCall) {
        guard let view = call.origin as? LoomView else { return }
        if ended { if let d = drag { Platform.current.cursor.pop(); call.send("sectionDrop", [.string(d.section), d.geometry]) }; drag = nil; return }
        if drag == nil {
            guard abs(dy) > 4, let el = view.element(id: "section:" + section) else { return }
            Platform.current.cursor.push(.closedHand)
            let startY = Platform.current.input.nativeEvent.map { view.convert($0.locationInWindow, from: nil).y - dy }
            drag = AIAssistantSidebarDrag(section: section, frame: view.rect(of: el), startY: startY)
        }
        drag?.update(in: view, dy: dy, visible: visible, call: call)
    }

    func layer(for element: Element) -> LoomHostedLayer? {
        if element.style.image == "sidebar:busy" { return AIAssistantActivityLayer() }
        let prefix = "sidebar:avatar:", img = element.style.image
        guard img.hasPrefix(prefix), let (av, file) = animatedAvatars[String(img.dropFirst(prefix.count))] else { return nil }
        let key = String(img.dropFirst(prefix.count))
        return AIAgentAvatarStickerLayer(account: context.account, file: file, avatar: av, fadesOut: false, finished: { [weak self] in self?.onAvatarFinished?(key) })
    }

    func observeTab(presentation: Bool, active: Bool, call: LoomCall, update: @escaping (Value) -> Void) -> () -> Void {
        guard active, let screen = call.assistantScreen else { return {} }
        if !presentation { return screen.viewOnStage.start(next: { update(.bool($0)) }).dispose }
        let refresh: () -> Void = { [weak screen] in if let screen { update(AIAssistantTabPresentation.live(bottomInset: screen.containerContentInsets.bottom).record) } }
        let obs = NotificationCenter.default.addObserver(forName: AIFloatingAssistant.visibilityChanged, object: nil, queue: .main) { _ in refresh() }
        let stage = screen.viewOnStage.start(next: { _ in refresh() })
        let layout = (context.layoutValue |> deliverOnMainQueue).start(next: { _ in DispatchQueue.main.async(execute: refresh) })
        return { stage.dispose(); layout.dispose(); NotificationCenter.default.removeObserver(obs) }
    }
}
