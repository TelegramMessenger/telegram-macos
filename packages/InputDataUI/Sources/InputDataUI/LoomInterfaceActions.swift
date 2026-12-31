import Foundation
import InAppSettings
import Localization
import LoomCore
import LoomTelegram
import LoomUI
import PlatformServices
import TelegramContext
import TelegramTheme
import TelegramUtils

public struct LoomInterfaceHost {
    let window: (LoomCall) -> HandlerWindow?, account: (LoomCall) -> (any AccountContextProtocol)?
    let menu: (LoomCall) -> (context: LoomUIContext, media: LoomNativeControlFactory?), opens: (String, [String: Value]) -> Bool

    public init(window: @escaping (LoomCall) -> HandlerWindow?, account: @escaping (LoomCall) -> (any AccountContextProtocol)?,
                menu: @escaping (LoomCall) -> (context: LoomUIContext, media: LoomNativeControlFactory?), opens: @escaping (String, [String: Value]) -> Bool = { _, _ in false }) {
        (self.window, self.account, self.menu, self.opens) = (window, account, menu, opens)
    }

    fileprivate func modal(_ id: String, from screen: LoomScreenController, _ call: LoomCall, state: [String: Value], onResult: @escaping (Value) -> Void) -> LoomScreenModal? {
        if let context = account(call) { return LoomScreens.modal(id, context: context, state: state, trust: screen.trust, onResult: onResult) }
        return LoomScreens.modal(id, environment: screen.environment, account: screen.account, state: state, trust: screen.trust, onResult: onResult)
    }

    @discardableResult
    fileprivate func show(_ items: [LoomMenuItem], in view: any LoomPageView, _ call: LoomCall, placement: Value = .null, hover: ((Value) -> Void)? = nil, slide: @escaping (LoomMenuItem, Double, Bool) -> Void,
                          open: (() -> Void)? = nil, close: (() -> Void)? = nil, more: ((Value) -> Void)? = nil, send: @escaping (Value) -> Void) -> LoomMenuPresenter? {
        let (context, media) = menu(call)
        return view.showMenu(items, context: context, media: media, hasIcon: LoomAppMenuHooks.hasIcon, placement: placement, hover: hover.map { hover in { hover($0.reply) } }, slide: slide, open: open, close: close, more: more) { send($0.reply) }
    }
}

public extension LoomCall {
    func page(_ args: [Value]) -> (LoomScreenController, String, [String: Value])? {
        guard let screen = ownerScreen, let id = args.first?.text, !id.isEmpty else { return nil }
        if args.count > 1, case let .record(record) = args[1] { return (screen, id, record.dictionary) }
        return (screen, id, [:])
    }
}

public enum LoomInterfaceActions {
    private static var presses = 0

    static func leavesRecorder(_ event: PlatformInputEvent, in window: HandlerWindow, view: LoomView) -> Bool {
        if event.kind == .keyDown { return window.isEditingText && !window.hasFocus(in: view) }
        return window.host(at: event.locationInWindow)?.isWithin(view) != true
    }

    private static func slider(_ call: LoomCall) -> (LoomMenuItem, Double, Bool) -> Void {
        { item, value, final in
            guard let event = item.sliderEvent else { return }
            call.send(event, [.double(value), .bool(final)])
        }
    }

    public static func install(_ libraries: LoomLibraries, host: LoomInterfaceHost) {
        func windowAction(_ name: String, _ body: @escaping (HandlerWindow, [Value], LoomCall) -> Void) {
            libraries.implementAction(name) { args, call in if let window = host.window(call) { body(window, args, call) } }
        }
        func accountAction(_ name: String, _ body: @escaping (any AccountContextProtocol, [Value], LoomCall) -> Void) {
            libraries.implementAction(name) { args, call in if let context = host.account(call) { body(context, args, call) } }
        }
        func viewAction(_ name: String, count: Int = 0, _ body: @escaping (any LoomPageView, [Value], LoomCall) -> Void) {
            libraries.implementAction(name) { args, call in if args.count >= count, let view = call.origin as? any LoomPageView { body(view, args, call) } }
        }
        func text(_ args: [Value], _ index: Int) -> String? { args.count > index && !args[index].text.isEmpty ? args[index].text : nil }
        func runConfirm(_ call: LoomCall, _ window: PlatformWindow, _ args: [Value], offset: Int, onSuccess: @escaping () -> Void, onCancel: (() -> Void)? = nil) {
            let destructive = args.count > offset + 3 && args[offset + 3].isTruthy
            LoomAppUI.ask(args[offset + 1].text, title: args[offset] == .null ? appName : args[offset].text, ok: text(args, offset + 2), cancel: text(args, offset + 4), destructive: destructive, fullHeader: call.ownerScreen?.meta["confirmLayout"] == "fullHeader", for: window) { answer in
                if answer.ok { onSuccess() } else { onCancel?() }
            }
        }
        func runChoose(_ call: LoomCall, _ window: PlatformWindow, _ args: [Value], offset: Int, onSuccess: @escaping (Int) -> Void, onCancel: (() -> Void)? = nil) {
            LoomAppUI.ask(args[offset].text, title: text(args, offset + 2) ?? appName, ok: text(args, offset + 3), third: text(args, offset + 1), fullHeader: call.ownerScreen?.meta["confirmLayout"] == "fullHeader", for: window) { answer in
                if answer.ok { onSuccess(answer.third ? 1 : 0) } else { onCancel?() }
            }
        }
        windowAction("ui.confirm") { window, args, call in runConfirm(call, window, args, offset: 1, onSuccess: { call.send(args[0].text, []) }) }
        libraries.implementAsync("ui.confirm") { args, call in
            guard let window = host.window(call), args.count >= 2 else { call.reply(.bool(false)); return }
            call.waiveTimeout()
            runConfirm(call, window, args, offset: 0, onSuccess: { call.reply(.bool(true)) }, onCancel: { call.reply(.bool(false)) })
        }
        windowAction("ui.confirmTable") { window, args, call in
            guard args.count == 6 else { return }
            let rows = (args[5].asList ?? []).compactMap { row -> ModalAlertData.TableRow? in
                guard case let .record(fields) = row else { return nil }
                let icon: ModalAlertData.TableRow.Icon?
                switch fields["currency"]?.asString {
                case "TON": icon = .init(key: "TON", image: themeImage(.iconTonCurrency).precomposed(), accessibilityLabel: "TON")
                case "XTR": icon = .init(key: "XTR", image: themeImage(.iconStarCurrency).precomposed(), accessibilityLabel: translate(key: "VoiceOver.Common.Stars", []))
                default: icon = nil
                }
                return .init(title: fields["label"]?.text ?? "", value: fields["value"]?.text ?? "", valueLineLimit: 1, icon: icon)
            }
            let data = ModalAlertData(title: args[1].text, info: args[2].text, description: nil, ok: args[3].text, options: [], mode: .confirm(text: args[4].text, isThird: false), footer: ModalAlertData.Footer.table(id: "footer", rows: rows))
            showModalAlert(for: window, data: data, completion: { _ in call.send(args[0].text, []) })
        }
        windowAction("ui.choose") { window, args, call in runChoose(call, window, args, offset: 1, onSuccess: { call.send(args[0].text, [.int($0)]) }) }
        libraries.implementAsync("ui.choose") { args, call in
            guard let window = host.window(call), args.count >= 2 else { call.reply(.null); return }
            call.waiveTimeout()
            runChoose(call, window, args, offset: 0, onSuccess: { call.reply(.int($0)) }, onCancel: { call.reply(.null) })
        }
        libraries.implementAsync("ui.confirmOption") { args, call in
            guard let window = host.window(call), args.count >= 3 else { call.reply(.null); return }
            call.waiveTimeout()
            let spec: [String: Value] = ["title": args.count > 3 ? args[3] : .null, "text": args[0], "ok": args[1], "option": args[2], "checked": .bool(args.count > 4 && args[4].isTruthy)]
            LoomAsk.present(for: window, spec: .record(LoomRecord(spec)), appName: appName, images: nil) { answer in
                guard case let .record(fields) = answer, fields["ok"]?.isTruthy == true else { call.reply(.null); return }
                call.reply(fields["checked"] ?? .bool(false))
            }
        }
        libraries.implementAsync("ui.ask") { args, call in
            guard let window = host.window(call), let spec = args.first else { call.reply(LoomAsk.answer(button: "cancel", checked: false)); return }
            call.waiveTimeout()
            let screen = call.ownerScreen
            let host = LoomAskHost(owner: screen ?? call.origin, images: screen?.images, layers: screen?.layers, account: screen?.account,
                                   trust: screen?.trust ?? call.trust, send: call.send)
            LoomAsk.present(for: window, spec: spec, appName: appName, images: screen?.images, host: host) { call.reply($0) }
        }
        libraries.implementAction("ui.askUpdate") { args, call in
            if let spec = args.first, let owner = call.ownerScreen ?? call.origin { LoomAsk.update(owner: owner, spec: spec) }
        }
        libraries.implementAction("ui.tooltip") { args, call in
            guard args.count >= 2, let view = call.origin as? any LoomPageView else { return }
            let id = args[0].text, options = args.count > 2 ? args[2] : .null
            func show(_ anchor: LoomPresentationHost) { LoomTooltipCall.show(at: .init(view: anchor, rect: anchor.bounds), text: args[1].text, options: options, call: call) }
            if let anchor = view.popoverAnchor(id: id) { show(anchor) }
            else if let asked = LoomAsk.anchor(id, owner: call.ownerScreen ?? view) {
                LoomTooltipCall.show(at: .init(view: asked.view, rect: asked.rect), text: args[1].text, options: options, call: call)
            } else { DispatchQueue.main.async { [weak view] in if let anchor = view?.popoverAnchor(id: id) { show(anchor) } } }
        }
        libraries.implementAction("ui.confirmOption") { args, call in
            guard let window = host.window(call), args.count >= 4 else { return }
            LoomAppUI.ask(args[1].text, title: args.count > 4 && args[4] != .null ? args[4].text : appName, ok: args[2].text, option: args[3].text, checked: args.count > 5 && args[5].isTruthy, for: window) { answer in
                if answer.ok { call.send(args[0].text, [.bool(answer.checked)]) }
            }
        }
        libraries.implementAction("ui.modal") { args, call in
            guard args.count >= 3, let (screen, id, state) = call.page(args), let window = host.window(call),
                  let modal = host.modal(id, from: screen, call, state: state, onResult: { result in DispatchQueue.main.async { call.send(args[2].text, [result]) } }) else { return }
            if modal.screen.images == nil { modal.screen.images = screen.images }
            var options: LoomRecord = [:]
            if args.count > 3, case let .record(record) = args[3] { options = record }
            for name in (options["stickers"]?.asList ?? []).prefix(100) {
                if let file = screen.stickerFiles.file(name.text) { modal.screen.stickerFiles.register(file) }
            }
            let origin = call.origin as? any LoomPageView
            let source = options["source"]?.asString.flatMap { id in origin.map { LoomModalSource.element(id, in: $0) } } ?? .automatic
            LoomScreens.present(modal, for: window, style: options["style"]?.asString.flatMap(LoomModalStyle.init(name:)) ?? .sheet, source: source)
        }
        libraries.implementAction("ui.forward") { args, call in
            guard args.count == 3, let (screen, id, state) = call.page(args), let window = host.window(call) else { return }
            let result = screen.onResult
            let tag = args[2]
            LoomScreens.present(host.modal(id, from: screen, call, state: state, onResult: { result?(.list([tag, $0])) }), for: window)
            screen.leave()
        }
        libraries.implementAction("app.openSystemSettings") { args, _ in
            if let page = args.first.flatMap({ PlatformSettingsPage(rawValue: $0.text) }) { Platform.current.workspace.openSettings(page) }
        }
        libraries.implementAction("ui.dragPoint") { args, call in
            guard args.count == 2, let view = call.origin as? any LoomPageView, let frame = view.pageRect(id: args[0].text), let window = view.hostWindow else { return }
            let point = view.convert(window.pointerLocation, from: nil)
            if frame.contains(point), view.bounds.contains(point) { call.send(args[1].text, [.record(["x": .double(point.x - frame.minX), "y": .double(point.y - frame.minY)])]) }
        }
        libraries.implementAction("ui.publish") { args, call in
            guard let screen = call.ownerScreen else { return }
            (screen.onPublish ?? screen.onResult)?(args.first ?? .null)
        }
        libraries.implementAction("ui.done") { args, call in call.ownerScreen?.finish(args.first ?? .null) }
        libraries.implementAction("ui.push") { args, call in
            guard let (screen, id, state) = call.page(args), !host.opens(id, state) else { return }
            screen.pushPage(id, state: state, event: args.count > 2 ? args[2].text : "")
        }
        accountAction("ui.pickNumber") { context, args, call in
            guard args.count == 5, let event = args[0].asString else { return }
            LoomScreens.present("input.number", context: context, state: ["promptTitle": .record(["text": .string(args[2].text)]), "button": .record(["title": .string(args[4].text)]), "placeholder": .string(args[3].text), "base": args[1].asInt.map(Value.int) ?? .null]) {
                call.send(event, [$0.asInt.map(Value.int) ?? .null])
            }
        }
        accountAction("ui.pickValue") { context, args, call in
            guard args.count == 4, let items = args[3].asList else { return }
            let values: [(String, String)] = items.compactMap {
                guard case let .record(row) = $0, let title = row["title"]?.asString, let id = row["id"]?.asString else { return nil }
                return (title, id)
            }
            LoomScreens.present("input.values", context: context, state: ["promptTitle": .record(["text": .string(args[1].text)]), "values": .list(values.map { .record(["title": .string($0.0)]) })], window: call.ownerScreen?.platformView?.window as? HandlerWindow ?? context.window) {
                if let index = $0.asInt, values.indices.contains(index) { call.send(args[0].text, [.string(values[index].1)]) }
            }
        }
        libraries.implementAction("ui.balanceHaptic") { _, _ in Platform.current.haptics.perform(.levelChange, performanceTime: .default) }
        libraries.implementAction("ui.open") { args, call in
            guard let (screen, id, state) = call.page(args), !host.opens(id, state) else { return }
            let presentation = args.count > 2 ? LoomScreenPresentation(rawValue: args[2].text) ?? .automatic : .automatic
            let onResult: ((Value) -> Void)? = args.count > 3 ? args[3].asString.map { event in { call.send(event, [$0]) } } : nil
            if let context = host.account(call) {
                LoomScreens.open(id, context: context, state: state, presentation: presentation, trust: screen.trust, navigation: screen.navigationController, onResult: onResult)
            } else if let controller = LoomScreens.controller(id, environment: screen.environment, account: screen.account, state: state, trust: screen.trust, onResult: onResult) {
                _ = LoomScreens.present(controller, presentation: presentation, push: { screen.navigationController?.push($0) }, show: { if let win = host.window(call) { LoomScreens.present($0, for: win) } })
            }
        }
        libraries.implementAction("app.presentModal") { args, call in
            guard let (screen, id, state) = call.page(args) else { return }
            let source: LoomModalSource = text(args, 2).flatMap { id in (call.origin as? any LoomPageView).map { .element(id, in: $0) } } ?? .automatic
            var result = Value.null
            let closed: (() -> Void)? = args.count > 3 ? { call.send(args[3].text, [result]) } : nil, onResult: ((Value) -> Void)? = closed == nil ? nil : { result = $0 }
            guard !host.opens(id, state) else { closed?(); return }
            let modal: LoomScreenModal?
            if let context = host.account(call) {
                modal = LoomScreens.present(id, context: context, state: state, source: source, window: host.window(call), trust: screen.trust, onResult: onResult, onClose: closed)
            } else {
                modal = host.window(call).flatMap {
                    LoomScreens.present(id, environment: screen.environment, account: screen.account, for: $0, state: state, source: source, trust: screen.trust, onResult: onResult, onClose: closed)
                }
            }
            if modal == nil { closed?() }
        }
        libraries.implementAction("app.closeModal") { args, call in
            guard let screen = call.ownerScreen else { return }
            if args.first == .bool(true), let modal = screen.hostModal {
                modal.closeDirectly(animationType: .noMorph)
            } else { screen.finish(.null) }
        }
        windowAction("ui.info") { window, args, _ in LoomAppUI.info(args[0].text, for: window) }
        windowAction("ui.success") { window, args, _ in LoomAppUI.success(for: window, seconds: args.first?.asDouble ?? 1.0) }
        libraries.implementAction("ui.beep") { _, _ in Platform.current.sounds.beep() }
        viewAction("ui.shake", count: 1) { view, args, _ in view.shake(id: args[0].text, silent: args.count > 1 && args[1].isTruthy) }
        viewAction("ui.shakeWhole", count: 1) { view, args, _ in view.shakeWhole(id: args[0].text) }
        viewAction("ui.structuralAnimation") { view, args, _ in
            if let seconds = args.first?.asDouble, seconds.isFinite { view.structuralAnimation = min(max(seconds, 0), 2) }
        }
        libraries.implementAction("ui.focus") { args, call in
            if let id = text(args, 0) { (call.origin as? any LoomPageView)?.focusField(id: id, selectAll: args.count > 1 && args[1].isTruthy) }
        }
        libraries.implementAction("ui.unfocus") { _, call in
            DispatchQueue.main.async { [weak view = call.origin as? any LoomPageView] in if let view, view.focusedFieldId != nil { _ = view.window?.makeFirstResponder(nil) } }
        }
        libraries.implementSource("ui.recordKeys") { args, call, update in
            guard args.first?.isTruthy == true else { return {} }
            let monitor = Platform.current.input.monitorLocal([.keyDown, .mouseDown, .rightMouseDown, .otherMouseDown]) { [weak view = call.origin as? LoomView] event in
                guard let view, let window = view.window as? HandlerWindow, LoomModals.recordsKey(event, for: view) else { return event }
                let cancel = leavesRecorder(event, in: window, view: view)
                guard cancel || event.kind == .keyDown else { return event }
                if cancel || !event.isARepeat {
                    presses += 1
                    update(.record(["key": .string(cancel ? "Escape" : KeyboardShortcut(event: event)?.text ?? ""), "press": .int(presses)]))
                }
                return cancel ? event : nil
            }
            return { monitor?.cancel() }
        }
        libraries.implementSource("ui.unsaved") { args, call, update in
            let unsaved = args.first?.isTruthy == true
            call.ownerScreen?.hasUnsavedInput = unsaved
            update(.bool(unsaved))
            return {}
        }
        libraries.implementSource("ui.after") { args, _, update in
            update(.bool(false))
            let item = DispatchWorkItem { update(.bool(true)) }
            DispatchQueue.main.asyncAfter(deadline: .now() + max(0, args.first?.asDouble ?? 0), execute: item)
            return { item.cancel() }
        }
        libraries.bindAction("ui.scrollTop") { (animated: Bool, call: LoomCall) in
            guard let view = call.origin as? LoomView, let scroll = view.firstScroll(), scroll.scrollOffset.y != 0 else { return }
            view.scroll(scroll, toOffset: 0, animated: animated)
        }
        libraries.bindAction("ui.reveal") { (id: String, flash: Bool?, animated: Bool?, call: LoomCall) in
            guard let view = call.origin as? any LoomPageView, !id.isEmpty else { return }
            if animated != false, let view = view as? LoomView { view.revealWhenReady(id: id, flash: flash ?? true) }
            else { view.reveal(id: id, animated: animated ?? true, flash: flash ?? true) }
        }
        viewAction("ui.revealMinimal", count: 2) { view, args, _ in
            if let id = text(args, 0) { view.revealMinimalWhenReady(id: id, edge: args[1].text, previous: args.count > 2 ? args[2].text : nil) }
        }
        windowAction("ui.toast") { window, args, call in _ = LoomToast.present(LoomToastCall.request(args, call), for: window) }
        windowAction("ui.alert") { window, args, call in
            LoomAppUI.toast(args[0].text, button: text(args, 1), for: window, callback: { _ in if let event = text(args, 2) { call.send(event, []) } })
        }
        libraries.implementAction("ui.closeModals") { args, call in
            if args.first?.isTruthy == true { if let win = host.window(call) { LoomModals.closeAll(in: win) } } else { LoomModals.closeAll() }
        }
        libraries.implementAction("ui.menu") { args, call in
            guard args.count >= 2, let view = call.origin as? any LoomPageView else { return }
            let placement = args.count > 3 ? args[3] : .null, events = LoomMenuEvents(placement)
            host.show(LoomMenuItem.parse(args[1]), in: view, call, placement: placement, hover: text(args, 2).map { name in { call.send(name, [$0]) } },
                         slide: events.slide.map { name in { item, value, final in call.send(name, [item.reply, .double(value), .bool(final)]) } } ?? slider(call),
                         open: events.open.map { name in { call.send(name, []) } },
                         close: events.close.map { name in { call.send(name, []) } },
                         more: events.more.map { name in { call.send(name, [$0]) } }) { call.send(args[0].text, [$0]) }
        }
        libraries.implementAction("ui.menuUpdate") { args, call in
            if let items = args.first { (call.origin as? any LoomPageView)?.updateMenu(LoomMenuItem.parse(items), hasIcon: LoomAppMenuHooks.hasIcon) }
        }
        libraries.implementAsync("ui.menu") { args, call in
            guard let items = args.first, let view = call.origin as? any LoomPageView else { call.reply(.null); return }
            call.waiveTimeout()
            if host.show(LoomMenuItem.parse(items), in: view, call, slide: slider(call), close: { call.reply() }, send: call.reply) == nil { call.reply() }
        }
        libraries.implementAction("ui.pass") { _, call in (call.origin as? LoomView)?.passEvent() }
    }
}
