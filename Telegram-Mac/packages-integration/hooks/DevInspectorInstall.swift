#if DEBUG
import ChatCore; import AppWiring
import Cocoa
import LoomAppKit; import Colors; import TelegramTheme
import ApiCredentials
import ChatUI
import HiddenChats
import InputDataUI
import LoomCore
import LoomTools
import LoomUI
import SettingsUI
import SwiftSignalKit
import TelegramCore
import TelegramUtils
import TelegramMedia

enum DevInspector {
    private static let enabledKey = "DevInspectorEnabled"
    fileprivate static let stressEnabled = ApiEnvironment.isolatedTestProfile != nil && ProcessInfo.processInfo.environment["TG_OFFLINE_SEED_STRESS"] != nil
    private static let inputKey = "DevInspectorAllowInput"
    private static var server: DevInspectorServer?
    private static let peerDisposable = MetaDisposable()

    static var infoURL: URL {
        let name = ApiEnvironment.isolatedTestProfile.map { "inspector-\($0).json" } ?? "inspector.json"
        return FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0].appendingPathComponent("Telegram Desktop Dev/" + name)
    }

    private static var socketPath: String {
        let name = ApiEnvironment.isolatedTestProfile.map { "\($0).sock" } ?? "inspector.sock"
        return (NSTemporaryDirectory() as NSString).appendingPathComponent("tgdev-\(getuid())/" + name)
    }

    static func install() {
        DeveloperLoomTools.stopRecording = { LoomAgentScreens.tools?.clearRecordings() }
        DeveloperLoomTools.inspector = { (UserDefaults.standard.bool(forKey: enabledKey), UserDefaults.standard.bool(forKey: inputKey)) }
        DeveloperLoomTools.setInspector = { enabled, input in
            UserDefaults.standard.set(enabled, forKey: enabledKey)
            UserDefaults.standard.set(enabled && input, forKey: inputKey)
            apply()
        }
        apply()
    }

    private static func apply() {
        guard UserDefaults.standard.bool(forKey: enabledKey) else {
            server?.stop()
            server = nil
            return
        }
        guard server == nil else { return }
        let server = DevInspectorServer(socketPath: socketPath, infoURL: infoURL, handler: { request, reply in
            do { try perform(request, reply) } catch let error as DevInspectorError {
                reply(DevInspectorResponse.failure(error))
            } catch {
                reply(DevInspectorResponse.failure(DevInspectorError("failed", "\(error)")))
            }
        })
        server.inputAllowed = { UserDefaults.standard.bool(forKey: inputKey) }
        do {
            try server.start()
            self.server = server
        } catch {
            NSLog("Dev Inspector failed to start: \(error)")
        }
    }

    private static var context: AccountContext? { appDelegate?.currentContext }

    private static func perform(_ request: DevInspectorRequest, _ reply: @escaping (Data) -> Void) throws {
        var response: [String: Any] = [:]
        switch request.command {
        case .ping:
            response = ["pid": Int(getpid()), "input": UserDefaults.standard.bool(forKey: inputKey)]
        case .windows:
            response = ["windows": visibleWindows().map(describe)]
        case .screens:
            response = screens()
        case .record_start, .record_stop, .replay, .step:
            try refuseHidden()
            guard DeveloperLoomTools.recordingEnabled,
                  appDelegate?.lock?.state.isLocked == false else {
                throw DevInspectorError("disabled", "Enable local recording on an unlocked screen")
            }
            var args = request.args
            args["mode"] = "live"
            let result = LoomAgentScreens.call("loom_" + request.command.rawValue, args)
            if let error = result["error"] as? String { throw DevInspectorError("recording", error) }
            response = result
        case .tree:
            response = try tree(request)
        case .shot:
            response = try shot(request)
        case .open:
            try open(request)
        case .back:
            let window = try target(request)
            if let window = window as? Window, let modal = LoomModals.controllers(in: window).last { modal.close() } else if let context {
                context.bindings.rootNavigation().back()
            }
        case .close:
            guard let window = try target(request) as? Window, let modal = LoomModals.controllers(in: window).last else { throw DevInspectorError.notFound("A modal") }
            modal.close()
        case .wait:
            return try wait(request, reply)
        case .click:
            try click(request)
        case .key:
            let window = try target(request)
            guard let name = request.string("key") else { throw DevInspectorError.badArgument("key") }
            try postKey(name, window: window)
        case .type:
            let window = try target(request)
            guard let text = request.string("text") else { throw DevInspectorError.badArgument("text") }
            postText(text, window: window)
        case .scroll:
            try scroll(request)
        case .fling:
            return try fling(request, reply)
        case .mock:
            response = try Mockups.perform(request)
        case .stubs:
            let limit = max(1, min(request.int("limit") ?? 50, LoomLiveStubs.historyLimit))
            response = [
                "stubs": (LoomLiveStubs.shared?.events ?? []).suffix(limit).map(\.json),
                "declarationsChanged": LoomLiveRegistry.shared?.declarationsChanged ?? false
            ]
        }
        reply(DevInspectorResponse.ok(response))
    }

    private static func visibleWindows() -> [NSWindow] {
        NSApp.orderedWindows.filter { $0.isVisible && $0.contentView != nil }
    }

    private static func describe(_ window: NSWindow) -> [String: Any] {
        ["id": window.windowNumber, "title": window.title, "class": NSStringFromClass(type(of: window)),
         "frame": DevInspectorTree.frameArray(window.frame), "content": DevInspectorTree.frameArray(window.contentView?.bounds ?? .zero),
         "key": window.isKeyWindow, "main": window.isMainWindow, "scale": window.backingScaleFactor]
    }

    private static func target(_ request: DevInspectorRequest) throws -> NSWindow {
        let windows = visibleWindows()
        if let id = request.int("window") {
            guard let window = windows.first(where: { $0.windowNumber == id }) else { throw DevInspectorError.notFound("Window \(id)") }
            return window
        }
        guard let window = NSApp.keyWindow.flatMap({ $0.isVisible ? $0 : nil }) ?? NSApp.mainWindow ?? windows.first else {
            throw DevInspectorError.notFound("A visible window")
        }
        return window
    }

    private static func hiddenChatOnScreen() -> Bool {
        guard let context, let peerId = context.globalLocationId?.peerId else { return false }
        return !HiddenChatsContext.context(for: context.account).current.isVisible(peerId)
    }

    private static func refuseHidden() throws {
        if hiddenChatOnScreen() { throw DevInspectorError.hiddenChat }
    }

    static func recordingView(_ id: String) throws -> LoomView? {
        try refuseHidden()
        guard DeveloperLoomTools.recordingEnabled, UserDefaults.standard.bool(forKey: enabledKey),
              appDelegate?.lock?.state.isLocked == false,
              context != nil else { return nil }
        return LoomScreenController.visible.first(where: { $0.screenId == id })?.loomView
    }

    private static func screens() -> [String: Any] {
        var out: [String: Any] = [:]
        if let context {
            let navigation = context.bindings.rootNavigation()
            out["navigation"] = ["depth": navigation.stack.count, "top": NSStringFromClass(type(of: navigation.controller))]
        }
        out["loom"] = LoomScreenController.visible.compactMap { controller -> [String: Any]? in
            guard let view = controller.loomView, let window = view.window else { return nil }
            let id = controller.screenId ?? ""
            let skin = controller.environment.resolver.skinStatus(id: id, document: controller.document, origin: controller.origin)
            return ["screen": id, "skin": skin, "window": window.windowNumber, "frame": DevInspectorTree.frameArray(DevInspectorTree.windowRect(view.bounds, in: view))]
        }
        out["modals"] = visibleWindows().compactMap { $0 as? Window }.flatMap { window in
            LoomModals.controllers(in: window).map { ["class": NSStringFromClass(type(of: $0)), "window": window.windowNumber] }
        }
        out["hiddenChatOnScreen"] = hiddenChatOnScreen()
        if let context, let peerId = context.globalLocationId?.peerId, HiddenChatsContext.context(for: context.account).current.isVisible(peerId) {
            out["chat"] = peerId.toInt64()
        }
        return out
    }

    private static func tree(_ request: DevInspectorRequest) throws -> [String: Any] {
        try refuseHidden()
        let window = try target(request)
        guard let content = window.contentView else { throw DevInspectorError.notFound("Window content") }
        let depth = min(max(request.int("depth") ?? 64, 0), 256)
        let limit = min(max(request.int("limit") ?? 2000, 1), 20000)
        let views = DevInspectorTree.loomViews(in: content)
        let ids = LoomScreenController.visible.reduce(into: [ObjectIdentifier: String]()) { ids, controller in
            if let view = controller.loomView, let id = controller.screenId { ids[ObjectIdentifier(view)] = id }
        }
        let screens = views.map { DevInspectorTree.loom($0, screen: ids[ObjectIdentifier($0)], depth: depth, limit: limit, element: request.string("element"), question: request.string("question"), tokens: request.int("tokens") ?? 8000) }
        var out: [String: Any] = ["window": describe(window), "loom": screens]
        if stressEnabled, let view = views.last(where: { $0.enclosingChatHistoryModel != nil && $0.firstScroll() != nil }) {
            out["offset"] = view.enclosingChatHistoryModel?.documentOffset.y
            out["dark"] = view.theme.isDark
            if case let .record(flights)? = view.value(of: "flights") {
                out["flights"] = flights.reduce(into: [String: [Double]]()) { result, item in
                    if case let .record(motion) = item.1 { result[item.0] = motion["ry"]?.asList?.compactMap(\.asFiniteDouble) }
                }
            }
        }
        if request.bool("legacy") || screens.isEmpty { out["views"] = DevInspectorTree.legacy(content, depth: depth, limit: limit) }
        return out
    }

    private static func elementRect(_ id: String, in window: NSWindow) -> CGRect? {
        guard let content = window.contentView else { return nil }
        for view in DevInspectorTree.loomViews(in: content).reversed() {
            if let rect = DevInspectorTree.element(id, in: view) { return DevInspectorTree.windowRect(rect, in: view) }
        }
        return nil
    }

    private static func rect(_ request: DevInspectorRequest, in window: NSWindow) throws -> CGRect? {
        if let id = request.string("id") {
            guard let rect = elementRect(id, in: window) else { throw DevInspectorError.notFound("Element \(id)") }
            return rect
        }
        if let axid = request.string("axid") {
            guard let content = window.contentView, let view = DevInspectorTree.view(axid: axid, in: content) else { throw DevInspectorError.notFound("View \(axid)") }
            return DevInspectorTree.windowRect(view.bounds, in: view)
        }
        return nil
    }

    fileprivate static func capture(_ window: NSWindow) -> CGImage? {
        if LoomHeadless.enabled { return LoomHeadless.image(of: window) }
        guard let id = CGWindowID(exactly: window.windowNumber), id != 0 else { return nil }
        return CGWindowListCreateImage(.null, .optionIncludingWindow, id, .boundsIgnoreFraming)
    }

    private static func shot(_ request: DevInspectorRequest) throws -> [String: Any] {
        try refuseHidden()
        let window = try target(request)
        CATransaction.flush()
        guard var image = capture(window) else { throw DevInspectorError("capture_failed", "The window could not be captured.") }
        let scale = CGFloat(image.width) / max(window.frame.width, 1)
        if let rect = try rect(request, in: window) {
            let titlebar = window.frame.height - (window.contentView?.bounds.height ?? window.frame.height)
            let crop = CGRect(x: rect.minX * scale, y: (rect.minY + titlebar) * scale, width: rect.width * scale, height: rect.height * scale).integral
            guard let cropped = image.cropping(to: crop) else { throw DevInspectorError.notFound("A visible area") }
            image = cropped
        }
        guard let png = NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:]) else {
            throw DevInspectorError("encode_failed", "PNG encoding failed.")
        }
        return ["png": png.base64EncodedString(), "width": image.width, "height": image.height, "scale": scale]
    }

    private static func parsePeer(_ text: String) -> EnginePeer.Id? {
        let parts = text.split(separator: ":").map(String.init)
        if parts.count == 2, let value = Int64(parts[1]) {
            let namespace: EnginePeer.Id.Namespace
            switch parts[0] {
            case "user": namespace = Namespaces.Peer.CloudUser
            case "group": namespace = Namespaces.Peer.CloudGroup
            case "channel": namespace = Namespaces.Peer.CloudChannel
            default: return nil
            }
            return EnginePeer.Id(namespace: namespace, id: EnginePeer.Id.Id._internalFromInt64Value(value))
        }
        return Int64(text).map { EnginePeer.Id($0) }
    }

    private static func open(_ request: DevInspectorRequest) throws {
        guard let route = request.string("route") else { throw DevInspectorError.badArgument("route") }
        guard let context else { throw DevInspectorError.notFound("A logged-in account") }
        let visibility = HiddenChatsContext.context(for: context.account).current
        func peer(_ text: String) throws -> EnginePeer.Id {
            guard let peerId = parsePeer(text) else { throw DevInspectorError.badArgument("peer") }
            guard visibility.isVisible(peerId) else { throw DevInspectorError.notFound("Peer \(text)") }
            return peerId
        }
        let lower = route.lowercased()
        if lower.hasPrefix("tg://") || lower.hasPrefix("http://") || lower.hasPrefix("https://") {
            openLink(route, context: context)
        } else if route.hasPrefix("@") {
            openLink("https://t.me/" + route.dropFirst(), context: context)
        } else if lower == "settings" || lower.hasPrefix("settings/") {
            openLink("tg://" + route, context: context)
        } else if lower.hasPrefix("chat:") {
            context.openChat(.peer(try peer(String(route.dropFirst(5)))))
        } else if lower.hasPrefix("message:") {
            let rest = String(route.dropFirst(8))
            guard let split = rest.lastIndex(of: ":"), let id = Int32(rest[rest.index(after: split)...]) else { throw DevInspectorError.badArgument("route") }
            let peerId = try peer(String(rest[..<split]))
            let messageId = EngineMessage.Id(peerId: peerId, namespace: Namespaces.Message.Cloud, id: id)
            context.openChat(.peer(peerId), focus: ChatFocusTarget(messageId: messageId))
        } else if lower == "stress-photo", stressEnabled, let seed = ProcessInfo.processInfo.environment["TG_OFFLINE_SEED"],
                  let chat = ChatController.binding(context.bindings.rootNavigation().controller) {
            chat.chatInteraction.showPreviewSender([URL(fileURLWithPath: seed).appendingPathComponent("photo.jpg")], true, nil)
        } else if lower == "select" {
            guard let chat = ChatController.binding(context.bindings.rootNavigation().controller) else { throw DevInspectorError("no_chat", "Open a chat before toggling message selection.") }
            chat.toggleSelection()
        } else if lower.hasPrefix("profile:") {
            let peerId = try peer(String(route.dropFirst(8)))
            peerDisposable.set((context.engine.data.get(TelegramEngine.EngineData.Item.Peer.Peer(id: peerId)) |> deliverOnMainQueue).start(next: { peer in
                guard let peer else { return }
                context.bindings.rootNavigation().push(PeerInfoSession(context: context, peer: peer._asPeer()).makePage())
            }))
        } else {
            throw DevInspectorError("unknown_route", "Use a tg:// or t.me link, @username, chat:<peer>, message:<peer>:<id>, profile:<peer>, select (toggles message selection in the open chat) or settings[/section].")
        }
    }

    private static func openLink(_ link: String, context: AccountContext) {
        let visibility = HiddenChatsContext.context(for: context.account).current
        execute(inapp: inApp(for: link as NSString, context: context, openInfo: { peerId, _, _, _ in
            guard visibility.isVisible(peerId) else { return }
            context.pushChat(peerId)
        }))
    }

    private static func wait(_ request: DevInspectorRequest, _ reply: @escaping (Data) -> Void) throws {
        let id = request.string("id"), text = request.string("text")
        guard id != nil || text != nil else { throw DevInspectorError.badArgument("id or text") }
        let window = try target(request)
        let deadline = Date().addingTimeInterval(min(max(request.double("timeout") ?? 5, 0), 30))
        func found() -> Bool {
            guard !hiddenChatOnScreen(), let content = window.contentView else { return false }
            if let id, elementRect(id, in: window) == nil { return false }
            guard let text else { return true }
            return DevInspectorTree.loomViews(in: content).contains { view in
                if view.showsRustRows { return view.renderedTextSnapshot().segments.contains { $0.text.contains(text) } }
                return view.elements(where: { !$0.style.secure && $0.style.text.contains(text) }, limit: 1).isEmpty == false
            }
        }
        func poll() {
            if found() { reply(DevInspectorResponse.ok(["found": true])) } else if Date() >= deadline {
                reply(DevInspectorResponse.failure(DevInspectorError("timeout", "Nothing matched before the timeout.")))
            } else {
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.1, execute: poll)
            }
        }
        poll()
    }

    private static func point(_ request: DevInspectorRequest, in window: NSWindow) throws -> NSPoint {
        let point: CGPoint
        if let rect = try rect(request, in: window) { point = CGPoint(x: rect.midX, y: rect.midY) } else if let given = request.point("point") {
            point = given
        } else {
            throw DevInspectorError.badArgument("id, axid or point")
        }
        let height = window.contentView?.bounds.height ?? window.frame.height
        return NSPoint(x: point.x, y: height - point.y)
    }

    private static func click(_ request: DevInspectorRequest) throws {
        try refuseHidden()
        let window = try target(request)
        var location = try point(request, in: window)
        let right = request.string("button") == "right"
        let gesture = request.string("gesture")
        var events: [NSEvent.EventType] = right ? [.rightMouseDown, .rightMouseUp] : [.leftMouseDown, .leftMouseUp]
        if gesture == "drag" { events.insert(right ? .rightMouseDragged : .leftMouseDragged, at: 1) }
        if gesture == "hover" { events = [.mouseMoved] }
        let count = min(max(request.int("count") ?? 1, 1), 3)
        let flags = modifiers(request.string("modifiers") ?? "")
        for click in 1 ... count {
            for type in events {
                if type == .leftMouseDragged || type == .rightMouseDragged { location.x += 1 }
                guard let event = NSEvent.mouseEvent(with: type, location: location, modifierFlags: flags, timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber, context: nil, eventNumber: 0, clickCount: click, pressure: 1) else { continue }
                if LoomHeadless.enabled { window.sendEvent(event) } else { Platform.current.input.postEvent(event, atStart: false) }
            }
        }
    }

    private static func scroll(_ request: DevInspectorRequest) throws {
        try refuseHidden()
        let window = try target(request)
        let location = try point(request, in: window)
        let dy = request.double("dy") ?? 0
        let dx = request.double("dx") ?? 0
        guard let move = NSEvent.mouseEvent(with: .mouseMoved, location: location, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber, context: nil, eventNumber: 0, clickCount: 0, pressure: 0),
              let event = move.cgEvent?.copy() else { throw DevInspectorError("event_failed", "Could not create the scroll event.") }
        event.type = .scrollWheel
        event.setIntegerValueField(.scrollWheelEventDeltaAxis1, value: Int64((dy / 10).rounded()))
        event.setIntegerValueField(.scrollWheelEventDeltaAxis2, value: Int64((dx / 10).rounded()))
        event.setIntegerValueField(.scrollWheelEventPointDeltaAxis1, value: Int64(dy.rounded()))
        event.setIntegerValueField(.scrollWheelEventPointDeltaAxis2, value: Int64(dx.rounded()))
        event.setDoubleValueField(.scrollWheelEventFixedPtDeltaAxis1, value: dy)
        event.setDoubleValueField(.scrollWheelEventFixedPtDeltaAxis2, value: dx)
        event.setIntegerValueField(.scrollWheelEventIsContinuous, value: 1)
        guard let scroll = NSEvent(cgEvent: event) else { throw DevInspectorError("event_failed", "Could not create the scroll event.") }
        window.sendEvent(scroll)
    }

    private static func fling(_ request: DevInspectorRequest, _ reply: @escaping (Data) -> Void) throws {
        try refuseHidden()
        let window = try target(request)
        let location: NSPoint
        if request.string("id") != nil || request.string("axid") != nil || request.point("point") != nil {
            location = try point(request, in: window)
        } else {
            let bounds = window.contentView?.bounds ?? .zero
            location = NSPoint(x: bounds.midX, y: bounds.midY)
        }
        let direction = request.string("direction") ?? "up"
        guard direction == "up" || direction == "down" else { throw DevInspectorError.badArgument("direction") }
        func clamped(_ key: String, _ fallback: Double, _ range: ClosedRange<Double>) -> Double {
            min(max(request.double(key) ?? fallback, range.lowerBound), range.upperBound)
        }
        let mode = stressEnabled ? request.string("probe") : nil
        let shape = DevInspectorFling.Shape(
            velocity: mode == "stress-rest" ? 0 : clamped("velocity", 8000, 100 ... 60000) * (direction == "up" ? 1 : -1),
            finger: clamped("finger", 80, 16 ... 1000) / 1000,
            hz: clamped("hz", 120, 30 ... 240),
            decayPerMs: clamped("decay", 0.9967, 0.98 ... 0.9999),
            stopVelocity: clamped("stop", 30, 1 ... 2000), turn: mode == "stress-turn"
        )
        let sampler = request.bool("sample") ? DevInspectorScrollSampler(window: window, location: location, probe: request.string("probe")) : nil
        let fling = DevInspectorFling(shape: shape, window: window, location: location, sampler: sampler, settle: clamped("settle", 700, 0 ... 5000) / 1000, refuse: hiddenChatOnScreen, reply: reply)
        fling.begin(after: clamped("delay", 0, 0 ... 10000) / 1000)
    }

    fileprivate static func scrollEvent(dy: Int32, phase: Int64, momentum: Int64, timestamp: CFTimeInterval, location: NSPoint, window: NSWindow) -> NSEvent? {
        guard let event = NSEvent.mouseEvent(with: .mouseMoved, location: location, modifierFlags: [], timestamp: timestamp, windowNumber: window.windowNumber, context: nil, eventNumber: 0, clickCount: 0, pressure: 0)?.cgEvent?.copy(),
              let pixel = CGEvent(scrollWheelEvent2Source: nil, units: .pixel, wheelCount: 2, wheel1: dy, wheel2: 0, wheel3: 0) else { return nil }
        event.type = .scrollWheel
        for field in [CGEventField.scrollWheelEventIsContinuous, .scrollWheelEventDeltaAxis1, .scrollWheelEventDeltaAxis2, .scrollWheelEventPointDeltaAxis1, .scrollWheelEventPointDeltaAxis2] {
            event.setIntegerValueField(field, value: pixel.getIntegerValueField(field))
        }
        for field in [CGEventField.scrollWheelEventFixedPtDeltaAxis1, .scrollWheelEventFixedPtDeltaAxis2] {
            event.setDoubleValueField(field, value: pixel.getDoubleValueField(field))
        }
        event.setIntegerValueField(.scrollWheelEventScrollPhase, value: phase)
        event.setIntegerValueField(.scrollWheelEventMomentumPhase, value: momentum)
        event.timestamp = CGEventTimestamp(max(0, timestamp) * 1_000_000_000)
        return NSEvent(cgEvent: event)
    }

    private static let namedKeys: [String: (UInt16, String)] = [
        "tab": (48, "\t"), "space": (49, " "), "return": (36, "\r"), "enter": (76, "\r"), "escape": (53, "\u{1b}"), "esc": (53, "\u{1b}"),
        "delete": (51, "\u{7f}"), "backspace": (51, "\u{7f}"), "forwarddelete": (117, "\u{f728}"),
        "left": (123, "\u{f702}"), "right": (124, "\u{f703}"), "down": (125, "\u{f701}"), "up": (126, "\u{f700}"),
        "home": (115, "\u{f729}"), "end": (119, "\u{f72b}"), "pageup": (116, "\u{f72c}"), "pagedown": (121, "\u{f72d}"),
    ]

    private static let characterKeys: [Character: UInt16] = [
        "a": 0, "s": 1, "d": 2, "f": 3, "h": 4, "g": 5, "z": 6, "x": 7, "c": 8, "v": 9, "b": 11, "q": 12, "w": 13, "e": 14, "r": 15,
        "y": 16, "t": 17, "1": 18, "2": 19, "3": 20, "4": 21, "6": 22, "5": 23, "=": 24, "9": 25, "7": 26, "-": 27, "8": 28, "0": 29,
        "]": 30, "o": 31, "u": 32, "[": 33, "i": 34, "p": 35, "l": 37, "j": 38, "'": 39, "k": 40, ";": 41, "\\": 42, ",": 43, "/": 44,
        "n": 45, "m": 46, ".": 47, "`": 50, " ": 49, "\n": 36, "\t": 48,
    ]

    private static func modifiers(_ text: String) -> NSEvent.ModifierFlags {
        var flags: NSEvent.ModifierFlags = []
        for part in text.lowercased().split(whereSeparator: { $0 == "+" || $0 == "," }) {
            switch part {
            case "cmd", "command": flags.insert(.command)
            case "shift": flags.insert(.shift)
            case "ctrl", "control": flags.insert(.control)
            case "opt", "option", "alt": flags.insert(.option)
            default: break
            }
        }
        return flags
    }

    private static func postKey(_ name: String, window: NSWindow) throws {
        let parts = name.split(separator: "+").map(String.init)
        guard let key = parts.last, !key.isEmpty else { throw DevInspectorError.badArgument("key") }
        let flags = modifiers(parts.dropLast().joined(separator: "+"))
        if let (code, text) = namedKeys[key.lowercased()] {
            post(code: code, characters: text, ignoring: text, flags: flags, window: window)
        } else if key.count == 1, let character = key.first {
            let lower = String(character).lowercased()
            post(code: characterKeys[Character(lower)] ?? 0, characters: flags.contains(.shift) ? lower.uppercased() : lower, ignoring: lower, flags: flags, window: window)
        } else {
            throw DevInspectorError.badArgument("key")
        }
    }

    fileprivate static func postText(_ text: String, window: NSWindow) {
        for character in text {
            let value = character == "\n" ? "\r" : String(character)
            let lower = value.lowercased()
            let key = lower.count == 1 ? characterKeys[Character(lower)] ?? 0 : 0
            post(code: key, characters: value, ignoring: lower, flags: lower != value ? .shift : [], window: window)
        }
    }

    private static func post(code: UInt16, characters: String, ignoring: String, flags: NSEvent.ModifierFlags, window: NSWindow) {
        for type in [NSEvent.EventType.keyDown, .keyUp] {
            guard let event = NSEvent.keyEvent(with: type, location: .zero, modifierFlags: flags, timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber, context: nil, characters: characters, charactersIgnoringModifiers: ignoring, isARepeat: false, keyCode: code) else { continue }
            Platform.current.input.postEvent(event, atStart: false)
        }
    }
}

private final class DevInspectorFling {
    struct Shape {
        let velocity: Double
        let finger: Double
        let hz: Double
        let decayPerMs: Double
        let stopVelocity: Double
        let turn: Bool
    }

    struct Step {
        let time: Double
        let dy: Int32
        let phase: Int64
        let momentum: Int64
    }

    private static var current: DevInspectorFling?

    private let shape: Shape
    private let steps: [Step]
    private weak var window: NSWindow?
    private let location: NSPoint
    private let sampler: DevInspectorScrollSampler?
    private let settle: Double
    private let refuse: () -> Bool
    private let reply: (Data) -> Void
    private var timer: DispatchSourceTimer?
    private var endedAt: CFTimeInterval?
    private var start: CFTimeInterval = 0
    private var index = 0
    private var distance = 0
    private var maxLate: Double = 0
    private var events: [[Any]] = []
    private var delivered: [String: Any] = [:]
    private weak var latched: NSView?

    init(shape: Shape, window: NSWindow, location: NSPoint, sampler: DevInspectorScrollSampler?, settle: Double, refuse: @escaping () -> Bool, reply: @escaping (Data) -> Void) {
        self.shape = shape
        steps = DevInspectorFling.steps(shape)
        self.window = window
        self.location = location
        self.sampler = sampler
        self.settle = settle
        self.refuse = refuse
        self.reply = reply
    }

    static func steps(_ shape: Shape) -> [Step] {
        let dt = 1 / shape.hz
        let sign: Double = shape.velocity >= 0 ? 1 : -1
        let speed = abs(shape.velocity)
        var steps = [Step(time: 0, dy: 0, phase: 128, momentum: 0)]
        let count = max(3, Int((shape.finger * shape.hz).rounded()))
        var travelled = 0.0, emitted = 0.0
        for i in 1 ... count {
            travelled += speed * (0.35 + 0.65 * Double(i) / Double(count)) * dt
            let dy = (travelled - emitted).rounded()
            emitted += dy
            steps.append(Step(time: Double(i) * dt, dy: Int32(sign * dy), phase: i == 1 ? 1 : 2, momentum: 0))
        }
        let ended = Double(count + 1) * dt
        steps.append(Step(time: ended, dy: 0, phase: 4, momentum: 0))
        let k = -log(shape.decayPerMs) * 1000
        var j = 0
        var glided = 0.0
        while j < 20000 {
            j += 1
            let s = Double(j) * dt
            guard speed * exp(-k * s) >= shape.stopVelocity else { break }
            let dy = (speed / k * (1 - exp(-k * s)) - glided).rounded()
            glided += dy
            steps.append(Step(time: ended + s, dy: Int32(sign * dy), phase: 0, momentum: j == 1 ? 1 : 2))
        }
        steps.append(Step(time: ended + Double(j + 1) * dt, dy: 0, phase: 0, momentum: 3))
        guard shape.turn else { return steps }
        let turn = shape.finger + 0.14
        let back = steps.map { Step(time: turn + $0.time, dy: -$0.dy, phase: $0.phase, momentum: $0.momentum) }
        return Array(steps.prefix(while: { $0.time < turn })) + back
    }

    func begin(after delay: Double) {
        start = CACurrentMediaTime() + delay
        let timer = DispatchSource.makeTimerSource(flags: .strict, queue: .main)
        timer.schedule(deadline: .now() + delay, repeating: 1 / shape.hz, leeway: .microseconds(200))
        timer.setEventHandler { [self] in pump() }
        self.timer = timer
        timer.resume()
    }

    private func pump() {
        if index == 0, DevInspectorFling.current !== self {
            DevInspectorFling.current?.finish(interrupted: true)
            DevInspectorFling.current = self
        }
        guard let window, window.isVisible, !refuse() else {
            finish(interrupted: true)
            return
        }
        let now = CACurrentMediaTime()
        let inputTime = sampler?.captureStep.map { start + $0 } ?? now
        while index < steps.count, start + steps[index].time <= inputTime + 0.0005 {
            let step = steps[index]
            let time = start + step.time
            index += 1
            guard let event = DevInspector.scrollEvent(dy: step.dy, phase: step.phase, momentum: step.momentum, timestamp: time, location: location, window: window) else { continue }
            if delivered.isEmpty {
                delivered = ["window": event.window?.windowNumber ?? 0, "location": [event.locationInWindow.x, event.locationInWindow.y]]
            }
            if step.momentum != 0, delivered["momentumView"] == nil {
                delivered["momentumView"] = latched.map { NSStringFromClass(type(of: $0)) } ?? ""
            }
            maxLate = max(maxLate, now - time)
            distance += Int(step.dy)
            events.append([round((time - LoomTraceClock.origin) * 10000) / 10000, round((now - LoomTraceClock.origin) * 10000) / 10000, Int(step.dy), step.phase, step.momentum])
            if step.phase != 0 {
                latched = window.contentView?.superview?.hitTest(event.locationInWindow) ?? latched
                window.sendEvent(event)
            } else {
                latched?.scrollWheel(with: event)
            }
        }
        sampler?.sample(at: now)
        guard index >= steps.count else { return }
        let ended = endedAt ?? now
        endedAt = ended
        if sampler == nil || now - ended >= settle { finish(interrupted: false) }
    }

    private func finish(interrupted: Bool) {
        guard let timer else { return }
        timer.cancel()
        self.timer = nil
        if DevInspectorFling.current === self { DevInspectorFling.current = nil }
        var body: [String: Any] = [
            "interrupted": interrupted,
            "events": events.count,
            "distance": distance,
            "start": round((start - LoomTraceClock.origin) * 10000) / 10000,
            "end": round((CACurrentMediaTime() - LoomTraceClock.origin) * 10000) / 10000,
            "maxLateMs": round(maxLate * 10000) / 10,
            "delivered": delivered,
            "log": events,
        ]
        if let sampler {
            sampler.finishCapture()
            body["viewport"] = sampler.viewport
            body["samples"] = sampler.samples
        }
        reply(DevInspectorResponse.ok(body))
    }
}

private final class DevInspectorScrollSampler {
    private let stress: Bool
    private let frames: URL?
    private let frameWriter = DispatchQueue(label: "stress.frames")
    private let frameCapacity = DispatchSemaphore(value: 3)
    private let resize: Bool
    private var typing = 0
    private var originalSize: CGSize?
    private weak var view: LoomView?
    private weak var scroll: (any LoomScrollMetrics)?
    private weak var content: CALayer?
    private weak var root: CALayer?
    private let probe: String?
    private var ids: [ObjectIdentifier: Int] = [:]
    private var probes: [CALayer] = []
    private var probedAt: CFTimeInterval = 0
    private var presented: CALayer?
    private(set) var samples: [[Any]] = []
    private(set) var viewport: [Double] = []

    init?(window: NSWindow, location: NSPoint, probe: String?) {
        guard let contentView = window.contentView else { return nil }
        let environment = ProcessInfo.processInfo.environment
        stress = DevInspector.stressEnabled && probe?.hasPrefix("stress-") == true
        let views = DevInspectorTree.loomViews(in: contentView).filter { $0.convert($0.bounds, to: nil).contains(location) }
        let scrolling = views.last { $0.firstScroll() != nil }
        let history = stress ? views.last { $0.enclosingChatHistoryModel != nil && $0.firstScroll() != nil } : nil
        guard let view = history ?? scrolling else { return nil }
        let scroll = view.firstScroll()
        let content = scroll.flatMap { view.scrollContentLayers(of: $0).first }
        guard content != nil || stress && LoomHeadless.enabled else { return nil }
        self.view = view
        self.scroll = scroll
        self.content = content
        self.root = contentView.layer
        self.probe = stress ? nil : probe
        resize = stress && probe == "stress-resize"
        if stress && probe == "stress-input" { typing = 5 }
        frames = stress ? environment["TG_OFFLINE_SEED_STRESS_FRAMES"].map { URL(fileURLWithPath: $0, isDirectory: true) } : nil
        if let frame = DevInspectorScrollSampler.frame(content?.superlayer) {
            viewport = [frame.minX, frame.minY, frame.width, frame.height].map { Double($0) }
        }
    }

    private static func frame(_ layer: CALayer?) -> CGRect? {
        guard let p = layer?.presentation() else { return nil }
        return p.convert(p.bounds, to: nil)
    }

    private static func rounded(_ value: CGFloat) -> Double { (Double(value) * 10).rounded() / 10 }

    private func id(_ layer: CALayer) -> Int {
        let key = ObjectIdentifier(layer)
        if let known = ids[key] { return known }
        let next = ids.count + 1
        ids[key] = next
        return next
    }

    private func refreshProbes(_ probe: String) {
        let names = probe.split(separator: ",").map(String.init).filter { !$0.isEmpty }
        func matches(_ layer: CALayer) -> Bool {
            let own = NSStringFromClass(type(of: layer))
            let owner = layer.delegate.map { String(describing: type(of: $0)) } ?? ""
            return names.contains { own.contains($0) || owner.contains($0) }
        }
        var found: [CALayer] = []
        var queue: [CALayer] = root.map { [$0] } ?? []
        var visited = 0
        while let layer = queue.popLast(), visited < 8000 {
            visited += 1
            if matches(layer) { found.append(layer) }
            queue.append(contentsOf: layer.sublayers ?? [])
        }
        probes = found
    }

    private func scrolls(_ layer: CALayer) -> Bool {
        var node = layer.superlayer
        while let current = node {
            if current === content { return true }
            node = current.superlayer
        }
        return false
    }

    var captureStep: Double? {
        frames != nil && LoomHeadless.enabled ? Double(samples.count) / 10 : nil
    }

    private func resizeWindow(_ size: CGSize) {
        guard let window = view?.window else { return }
        if LoomHeadless.enabled { (window as? AppWindow)?.headlessFrame.size = size }
        window.setContentSize(size)
    }

    func finishCapture() {
        if let originalSize { resizeWindow(originalSize) }
        frameWriter.sync {}
    }

    private func stressFrame(_ now: CFTimeInterval) -> [String: Any] {
        guard let view, let window = view.window, let history = view.enclosingChatHistoryModel else { return [:] }
        let origin = DevInspectorTree.windowRect(view.bounds, in: view)
        let top = origin.minY + window.frame.height - (window.contentView?.bounds.height ?? window.frame.height)
        let counters = view.renderCounters
        var tiles: [[Any]] = []
        let rows: [[Any]] = history.visibleItems().compactMap { item, y, _ in
            guard let row = item as? any ChatHistoryMessageRow, let message = row.firstMessage else { return nil }
            if frames == nil { return [message.id.id, (row.lastMessage ?? message).id.id] }
            for (tile, rect) in row.debugVisualTiles {
                let hidden = tile.attributes.contains { $0 is MediaSpoilerMessageAttribute }
                tiles.append([tile.id.id, y, item.height, rect.minX, rect.minY, rect.width, rect.height, hidden])
            }
            let bubble = row.drawnBubbleFrame(rowWidth: view.bounds.width)
            return [message.id.id, y, item.height, bubble.minX, bubble.minY, bubble.width, bubble.height]
        }
        var result: [String: Any] = [
            "bounds": [origin.minX, top, origin.width, origin.height, window.frame.width, window.frame.height],
            "rows": rows, "headless": LoomHeadless.enabled, "offset": history.documentOffset.y,
            "loom": ["renders": view.renderPasses, "layout": view.layoutMeasures, "walked": counters.walked, "painted": counters.painted,
                     "motion": counters.motionPainted, "moved": counters.moved, "flat": counters.flatPainted, "text": counters.textRasterized]
        ]
        if let frames, let image = DevInspector.capture(window) {
            let name = "\(Int64(now * 1000000)).jpg"
            result["image"] = name
            if let captureStep { result["inputTime"] = captureStep }
            result["pins"] = history.debugHistoryPins.map { id, message, y, anchor -> [Any] in [id, message, y, anchor] }
            result["tiles"] = tiles
            frameCapacity.wait()
            frameWriter.async { [frameCapacity] in
                defer { frameCapacity.signal() }
                autoreleasepool {
                    let data = NSBitmapImageRep(cgImage: image).representation(using: .jpeg, properties: [.compressionFactor: 0.91])
                    try? data?.write(to: frames.appendingPathComponent(name))
                }
            }
        }
        if typing > 0, samples.count % 2 == 1 {
            typing -= 1
            DevInspector.postText(ProcessInfo.processInfo.environment["TG_OFFLINE_SEED_STRESS_DRAFT"] ?? "", window: window)
        }
        if resize, samples.count < 90, samples.count % 3 == 0 {
            let size = originalSize ?? window.contentView?.bounds.size ?? window.frame.size
            originalSize = size
            let step = captureStep == nil ? 3 : 9
            resizeWindow(CGSize(width: size.width + CGFloat(min(samples.count, 90 - samples.count) * step), height: size.height))
        }
        return result
    }

    func sample(at now: CFTimeInterval) {
        let time = ((now - LoomTraceClock.origin) * 10000).rounded() / 10000
        if stress, LoomHeadless.enabled, let view, let history = view.enclosingChatHistoryModel {
            let offset = history.documentOffset.y
            samples.append([time, offset, offset, history.documentHeight, [], [], 0, view.frameClockDivisor, stressFrame(now)])
            return
        }
        guard let content, let scroll, let view = DevInspectorScrollSampler.frame(content.superlayer) else { return }
        var rows: [[Any]] = []
        for layer in content.sublayers ?? [] {
            guard let p = layer.presentation(), !p.isHidden, p.opacity > 0 else { continue }
            let r = p.convert(p.bounds, to: nil)
            guard r.maxY > view.minY, r.minY < view.maxY, r.height < view.height * 3 else { continue }
            let painted = p.contents != nil || !(p.sublayers?.isEmpty ?? true) || (p.backgroundColor?.alpha ?? 0) > 0
            rows.append([id(layer), DevInspectorScrollSampler.rounded(r.minY), DevInspectorScrollSampler.rounded(r.maxY), painted ? 1 : 0])
        }
        var probed: [[Any]] = []
        if let probe {
            if now - probedAt > 0.1 {
                probedAt = now
                refreshProbes(probe)
            }
            for layer in probes {
                guard layer.superlayer != nil, let r = DevInspectorScrollSampler.frame(layer), r.maxY > view.minY, r.minY < view.maxY else { continue }
                probed.append([id(layer), DevInspectorScrollSampler.rounded(r.minX), DevInspectorScrollSampler.rounded(r.minY), DevInspectorScrollSampler.rounded(r.maxY), scrolls(layer) ? 1 : 0])
            }
        }
        let presentation = content.presentation()
        let stale = presentation != nil && presentation === presented
        presented = presentation
        let shown = -(presentation?.position.y ?? content.position.y)
        var sample: [Any] = [time, DevInspectorScrollSampler.rounded(scroll.scrollOffset.y), DevInspectorScrollSampler.rounded(shown), DevInspectorScrollSampler.rounded(scroll.contentSize.height), rows, probed, stale ? 1 : 0, self.view?.frameClockDivisor ?? 0]
        if stress { sample.append(stressFrame(now)) }
        samples.append(sample)
    }
}
#endif
