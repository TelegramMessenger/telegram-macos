#if DEBUG
import Cocoa
import SwiftSignalKit
import TGUIKit
import InputDataUI
import LoomCore
import LoomTelegram
import LoomTools
import LoomUI
import LocalAnimations
import SettingsUI

enum Mockups {
    private final class Holder {
        weak var screen: LoomScreenController?
    }

    private final class Open {
        let name: String
        let holder: Holder
        weak var screen: LoomScreenController?

        init(name: String, screen: LoomScreenController, holder: Holder) {
            self.name = name
            self.screen = screen
            self.holder = holder
        }
    }

    private static var opened: [Open] = []
    private static var watch: LoomMockupFolder.Watch?

    static var folder: LoomMockupFolder? {
        LoomLiveRegistry.shared.map { LoomMockupFolder(checkout: $0.root) }
    }

    private static var prelude: String {
        LoomLiveRegistry.shared?.prelude ?? LoomPrelude.telegram
    }

    static func install() {
        DeveloperLoomTools.openMockups = { showMenu() }
    }

    static func list() -> [[String: Any]] {
        guard let folder else { return [] }
        return folder.list().map { mockup in
            var item: [String: Any] = ["name": mockup.name, "path": mockup.source.path, "data": mockup.data != nil]
            item["open"] = live().contains { $0.name == mockup.name }
            return item
        }
    }

    private static func live() -> [Open] {
        opened.removeAll { $0.screen == nil }
        return opened
    }

    static func perform(_ request: DevInspectorRequest) throws -> [String: Any] {
        switch request.string("action") ?? "list" {
        case "list":
            return ["mockups": list(), "folder": folder?.directory.path ?? ""]
        case "open":
            guard let name = request.string("name") else { throw DevInspectorError.badArgument("name") }
            let presentation = try open(name, presentation: request.string("presentation"))
            return ["name": name, "presentation": presentation.rawValue]
        case "reload":
            guard let name = request.string("name") else { throw DevInspectorError.badArgument("name") }
            return ["name": name, "reloaded": try reload(name)]
        default:
            throw DevInspectorError.badArgument("action")
        }
    }

    @discardableResult
    static func open(_ name: String, presentation flag: String?) throws -> LoomMockupPresentation {
        guard let folder else { throw DevInspectorError.notFound("The checkout's mockups folder") }
        guard folder.mockup(named: name) != nil else { throw DevInspectorError.notFound("Mockup \(name)") }
        guard let context = appDelegate?.currentContext else { throw DevInspectorError.notFound("A logged-in account") }
        let document = try compile(name, folder: folder)
        let presentation = LoomMockupPresentation.resolve(flag: flag, meta: document.meta)
        let meta: [String: Value] = ["presentation": .string(presentation.screenPresentation)]
        let holder = Holder()
        let state = try data(name, folder: folder)
        guard let controller = LoomScreens.make(.binary(document.encoded()), environment: telegramLoomUI, account: nil, state: state, libraries: libraries(name, state: state, holder: holder), images: LoomMockupImages(folder: folder, fallback: nil, decode: LoomEditorTools.decodeImage), meta: meta) else {
            throw DevInspectorError("mockup_failed", "The mockup could not be created.")
        }
        guard let screen = (controller as? LoomModalController)?.screen ?? controller as? LoomScreenController else {
            throw DevInspectorError("mockup_failed", "The mockup could not be created.")
        }
        holder.screen = screen
        opened.append(Open(name: name, screen: screen, holder: holder))
        startWatching(folder)
        if let modal = controller as? LoomModalController {
            showModal(with: modal, for: context.window)
        } else {
            context.bindings.rootNavigation().push(screen)
        }
        return presentation
    }

    @discardableResult
    static func reload(_ name: String) throws -> Int {
        guard let folder else { throw DevInspectorError.notFound("The checkout's mockups folder") }
        let targets = live().filter { $0.name == name }
        guard !targets.isEmpty else { return 0 }
        let document = try compile(name, folder: folder)
        let state = try data(name, folder: folder)
        for target in targets {
            guard let screen = target.screen else { continue }
            screen.libraries = libraries(name, state: state, holder: target.holder)
            screen.replaceDocument(document)
        }
        return targets.count
    }

    private static func compile(_ name: String, folder: LoomMockupFolder) throws -> Document {
        do {
            return try folder.compile(name, prelude: prelude)
        } catch let error as LoomCompilation.Failure {
            throw DevInspectorError("compile_failed", "\(name).loom:\(error.line):\(error.column): \(error.message)")
        } catch {
            throw DevInspectorError("compile_failed", "\(name): \(error)")
        }
    }

    private static func data(_ name: String, folder: LoomMockupFolder) throws -> [String: Value] {
        do {
            return try folder.state(name)
        } catch {
            throw DevInspectorError("bad_data", "\(error)")
        }
    }

    private static func libraries(_ name: String, state: [String: Value], holder: Holder) -> LoomLibraries {
        return LoomMockupLibrary.make(state: state, toast: { [weak holder] text in
            guard let window = holder?.screen?.view.window as? Window else { return }
            showModalText(for: window, text: text)
        }, log: { text in
            NSLog("Mockup %@: %@", name, text)
        }, close: { [weak holder] in
            guard let screen = holder?.screen else { return }
            if let modal = screen.hostModal {
                modal.close()
            } else {
                screen.navigationController?.back()
            }
        })
    }

    private static func startWatching(_ folder: LoomMockupFolder) {
        guard watch == nil else { return }
        watch = folder.watch { names in
            for name in names where live().contains(where: { $0.name == name }) {
                do {
                    try reload(name)
                } catch {
                    NSLog("Mockup %@ keeps its last version: %@", name, String(describing: error))
                }
            }
            if live().isEmpty { watch = nil }
        }
    }

    private static func showMenu() {
        guard let window = appDelegate?.currentContext?.window, let view = window.contentView, let event = NSApp.currentEvent else { return }
        let menu = ContextMenu()
        let mockups = folder?.list() ?? []
        for mockup in mockups {
            let item = ContextMenuItem(mockup.name, itemImage: MenuAnimation.menu_edit.value)
            let submenu = ContextMenu()
            var items: [ContextMenuItem] = [ContextMenuItem("Open", handler: { openReporting(mockup.name, nil) }, itemImage: MenuAnimation.menu_open_with.value)]
            for presentation in LoomMockupPresentation.allCases {
                let modal = presentation == .modal
                items.append(ContextMenuItem(modal ? "As Modal" : "As Page", handler: { openReporting(mockup.name, presentation.rawValue) }, itemImage: (modal ? MenuAnimation.menu_view_replies : MenuAnimation.menu_forward).value))
            }
            submenu.items = items
            item.submenu = submenu
            menu.addItem(item)
        }
        if mockups.isEmpty {
            menu.addItem(ContextMenuItem("No mockups in \(folder?.directory.path ?? "the checkout")"))
        }
        AppMenu.show(menu: menu, event: event, for: view)
    }

    private static func openReporting(_ name: String, _ presentation: String?) {
        do {
            try Mockups.open(name, presentation: presentation)
        } catch {
            NSLog("Mockup %@ failed: %@", name, String(describing: error))
            if let window = appDelegate?.currentContext?.window {
                showModalText(for: window, text: (error as? DevInspectorError)?.message ?? "\(error)")
            }
        }
    }
}
#endif
