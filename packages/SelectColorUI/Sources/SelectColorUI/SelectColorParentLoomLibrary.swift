import Cocoa
import TGUIKit
import TelegramCore
import Postbox
import SwiftSignalKit
import Localization
import TelegramContext
import InputDataUI
import LoomCore
import LoomTelegram
import LoomUI

final class SelectColorTabsBar: TitledBarView, LoomSectionsBar {
    var select: ((Int) -> Void)?
    private(set) var titles: [String] = []
    private var selected = 0
    private var label: String?
    private let state = ValuePromise<Value>(ignoreRepeated: true)
    private let position = ValuePromise<Value>(.double(0), ignoreRepeated: true)
    private var screen: LoomScreenController?
    private let dragBlocker = WindowDragBlocker()

    init(controller: ViewController, context: any AccountContextProtocol) {
        super.init(controller: controller)
        guard let environment = (context as? LoomUIContextProviding)?.loomUI else { return }
        let libraries = LoomLibraries([LoomTelegramLibraries.selectColorParent])
        libraries.implementSource("selectColorParent.tabs") { [state] _, _, update in
            let disposable = (state.get() |> deliverOnMainQueue).start(next: update)
            return { disposable.dispose() }
        }
        libraries.implementSource("selectColorParent.position") { [position] _, _, update in
            let disposable = (position.get() |> deliverOnMainQueue).start(next: update)
            return { disposable.dispose() }
        }
        libraries.implementAction("selectColorParent.select") { [weak self] args, _ in
            guard let index = args.first?.asInt else { return }
            self?.select?(index)
        }
        guard let screen = LoomScreens.make(.bundled(id: "settings.selectcolor.tabs", bundle: .module), environment: environment, account: context, libraries: libraries) as? LoomScreenController else { return }
        screen.isEmbeddedPage = true
        screen.loadViewIfNeeded(NSMakeRect(0, 0, 320, 50))
        screen.loomView?.passesThroughUnpainted = true
        self.screen = screen
        addSubview(screen.view)
        screen.onStateUpdate = { [weak self] in self?.updateDragBlocker() }
    }

    private func updateDragBlocker() {
        guard let loomView = screen?.loomView, let tabs = loomView.element(id: "tabs") else { return }
        dragBlocker.cover(convert(loomView.absoluteFrame(tabs), from: loomView), in: self)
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
        position.set(.double(Double(selected)))
    }

    func set(selected: Int, animated: Bool) {
        self.selected = selected
        publish()
        position.set(.double(Double(selected)))
    }

    func set(position: CGFloat, animated: Bool) {
        self.position.set(.double(Double(position)))
    }

    func set(label: String?) {
        self.label = label
        publish()
    }

    private func publish() {
        let tabs = titles.enumerated().map { Value.record(["id": .string(String($0.offset)), "title": .string($0.element)]) }
        state.set(.record(["tabs": .list(tabs), "selected": .int(selected), "label": .string(label ?? "")]))
    }

    override func layout() {
        super.layout()
        screen?.view.frame = bounds
    }
}

enum SelectColorParentLoomLibrary {
    struct Parent {
        let libraries: LoomLibraries
        let controllers: [ViewController]
        let bar: (LoomScreenController) -> LoomSectionsBar
    }

    private final class Store {
        let profileData = SelectColorControllerCollectData()
        let nameData = SelectColorControllerCollectData()
        let saveAction = SelectColorSaveAction()
        deinit {
            saveAction.setActive(false)
        }
    }

    static func make(context: any AccountContextProtocol, peer: Peer, callback: SelectColorCallback?) -> Parent {
        let libraries = LoomLibraries([LoomTelegramLibraries.selectColorParent])
        let store = Store()
        let profile = SelectColorController(context: context, peer: peer, callback: callback, destination: .profile, dataCollector: store.profileData) ?? ViewController()
        let name = SelectColorController(context: context, peer: peer, callback: callback, destination: .name, dataCollector: store.nameData) ?? ViewController()

        libraries.implementAction("selectColorParent.apply") { _, call in
            guard let view = call.origin as? NSView, let screen = LoomScreenController.owner(of: view) else { return }
            apply(context: context, peer: peer, store: store, screen: screen)
        }
        libraries.implementAction("selectColorParent.deactivate") { _, _ in
            store.saveAction.setActive(false)
        }
        return Parent(libraries: libraries, controllers: [profile, name], bar: { screen in
            SelectColorTabsBar(controller: screen, context: context)
        })
    }

    private static func apply(context: any AccountContextProtocol, peer: Peer, store: Store, screen: LoomScreenController) {
        guard store.saveAction.isActive, !store.saveAction.isPending, screen.isLoaded(), let window = screen.view.window as? Window else { return }
        guard peer.id == context.peerId, peer is TelegramUser else { return }
        let profileData = store.profileData.getData()
        let nameData = store.nameData.getData()

        if case .peerId(peer.id) = nameData?.selected_Gift?.owner {
        } else if let unique = nameData?.selected_Gift {
            store.nameData.buyAndApply(unique)
            return
        }

        if let profileData, let nameData {
            let nameColor = nameData.selected ?? nameData.peer.nameColor ?? .preset(.blue)
            let backgroundEmojiId = nameData.backgroundEmojiId
            let profileColor = profileData.selected_profile
            let profileBackgroundEmojiId = profileData.backgroundEmojiId_profile

            var signals: [Signal<Never, SelectColorSaveError>] = []
            signals.append(SelectColorStatusUpdate.request(context: context, peer: profileData.peer, status: profileData.emojiStatus, gift: profileData.emojiStatusGift))
            signals.append(context.engine.accountData.updateNameColorAndEmoji(nameColor: nameColor.getUpdate(backgroundEmojiId), profileColor: profileColor?.nameColor, profileBackgroundEmojiId: profileBackgroundEmojiId) |> ignoreValues |> mapError { _ in SelectColorSaveError.generic })
            store.saveAction.perform(signal: combineLatest(signals) |> ignoreValues, window: window, canPresent: { [weak screen, weak window] in
                guard let screen, let window else { return false }
                return screen.isLoaded() && screen.view.window === window
            }, failed: { [weak window] in
                if let window { showModalText(for: window, text: L.unscoped.unknownError) }
            }, completed: { [weak screen] in
                screen?.executeReturn()
            })
        }
    }
}
