import AppKit
import InputDataUI
import LoomCore
import LoomUI
import TelegramTheme
import PlatformServices; import Colors

public enum StoryVolumeLoomMenu {
    private static let name = "volume"
    private static let scope = "stories.viewer-volume"
    private static var active: LoomMenuPresenter?

    static func make(volume: Float, change: @escaping (Float) -> Void) -> LoomMenuHost {
        let items = LoomMenuHost.items(scope, bundle: .module, data: .record(["volume": .double(Double(volume))])) { _ in }
        items.first?.contextObject = change
        let menu = LoomMenuHost.menu(items)
        menu.name = name
        return menu
    }

    public static func present(_ menu: LoomMenuHost, event: PlatformInputEvent, for anchor: PlatformHost, media: @escaping LoomNativeControlFactory) -> Bool {
        guard menu.name == name, let item = menu.items.first, let change = item.contextObject as? (Float) -> Void,
              let slider = item.rowFields["slider"] as? Value, case let .record(fields) = slider,
              let volume = fields["value"]?.asDouble, let changeEvent = fields["onChange"]?.asString else { return false }
        guard let window = anchor.hostWindow, event.hostWindow === window, !LoomMenuPresenter.isShown,
              let document = try? LoomScreenSource.bundled(id: scope, bundle: .module).bundledDocument(),
              let environment = InputDataUIHooks.shared.loomEnvironment(theme.withUpdatedColors(menu.presentation)) else {
            menu.options.onClose?()
            return true
        }

        var context = environment.context
        context.theme.colors["storyVolumeTrack"] = menu.presentation.grayIcon.withAlphaComponent(0.14).darker(amount: 0.4).cgColor
        context.theme.colors["storyVolumeThumb"] = menu.presentation.text.cgColor
        let presenter = LoomMenuPresenter(entries: [LoomMenuEntry(title: item.title, enabled: item.isEnabled)], style: LoomMenuDocument.style(menu.presentation)) { _ in
            makeContent(document, context: context, value: Float(volume), media: media, changeEvent: changeEvent, change: change)
        }
        presenter.name = name
        presenter.blocksParentInput = true
        presenter.onShow = { [weak anchor] in
            menu.isShown = true
            menu.options.onShow?()
            (anchor as? LoomPresentationHost)?.setAccessibilitySelected(true)
        }
        presenter.onClose = { [weak anchor, weak presenter] in
            menu.isShown = false
            (anchor as? LoomPresentationHost)?.setAccessibilitySelected(false)
            if active === presenter { active = nil }
            menu.options.onClose?()
        }
        presenter.announceAccessibility = { view in
            guard Platform.accessibilityTreeEnabled, Platform.current.accessibility.voiceOverEnabled else { return }
            DispatchQueue.main.async { [weak view] in
                guard let view, view.window?.isVisible == true, let slider = view.accessibilityChildren()?.first else { return }
                NSAccessibility.post(element: view, notification: .layoutChanged, userInfo: [.uiElements: [slider]])
            }
        }
        Platform.current.cursor.set(.arrow)
        active = presenter
        presenter.show(event: event, fromHost: anchor)
        if presenter.windows.isEmpty {
            presenter.close()
        }
        return true
    }

    static func makeContent(_ document: Document, context: LoomUIContext, value: Float, media: LoomNativeControlFactory? = nil, changeEvent: String = "change", change: @escaping (Float) -> Void) -> LoomView {
        let view = LoomView(document: document, context: context, initialState: [
            "volume": .double(Double(value)),
            "volumeLabel": .string(L.voiceOver.commonVolume),
        ], media: media, trust: .app)
        view.onEmit = { event, args in
            if event == changeEvent, let amount = args.first?.asDouble { change(Float(amount)) }
        }
        return view
    }
}
