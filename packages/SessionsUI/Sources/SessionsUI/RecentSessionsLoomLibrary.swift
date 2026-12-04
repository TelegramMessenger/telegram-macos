import Cocoa
import DateUtils
import InputDataUI
import LocalAnimations
import Localization
import LoomCore
import LoomTelegram
import LoomUI
import SwiftSignalKit
import TelegramContext
import TelegramCore
import TelegramTheme
import TelegramUtils
import TGUIKit

public func iconForSession(_ session: RecentAccountSession) -> (CGImage?, LocalAnimatedSticker?, NSColor?, [String]?) {
    let icon = coloredIconForSession(session)
    guard theme.colors.parent.isMonochrome else {
        return icon
    }
    let gray = icon.2.map { color -> NSColor in
        let rgb = color.usingColorSpace(.sRGB) ?? color
        return NSColor(white: 0.2126 * rgb.redComponent + 0.7152 * rgb.greenComponent + 0.0722 * rgb.blueComponent, alpha: rgb.alphaComponent)
    }
    return (icon.0.map(monochromeIcon), icon.1, gray, icon.3)
}

private func coloredIconForSession(_ session: RecentAccountSession) -> (CGImage?, LocalAnimatedSticker?, NSColor?, [String]?) {
    let platform = session.platform.lowercased()
    let device = session.deviceModel.lowercased()
    let systemVersion = session.systemVersion.lowercased()
    if session.isCurrent {
        return (NSImage(named: "Icon_Device_Apple")!.precomposed(), LocalAnimatedSticker.device_mac, NSColor(rgb: 0x0079ff), nil)
    }
    if device.contains("xbox") {
        return (NSImage(named: "Icon_Device_Xbox")!.precomposed(), nil, NSColor(rgb: 0x35c759), nil)
    }
    if device.contains("chrome") && !device.contains("chromebook") {
        return (NSImage(named: "Icon_Device_Chrome")!.precomposed(), LocalAnimatedSticker.device_chrome, NSColor(rgb: 0x35c759), ["Vector 20.Vector 20.Обводка 1", "Ellipse 18.Ellipse 18.Обводка 1"])
    }
    if device.contains("brave") {
        return (NSImage(named: "Icon_Device_Brave")!.precomposed(), nil, NSColor(rgb: 0xff9500), nil)
    }
    if device.contains("vivaldi") {
        return (NSImage(named: "Icon_Device_Vivaldi")!.precomposed(), nil, NSColor(rgb: 0xff3c30), nil)
    }
    if device.contains("safari") {
        return (NSImage(named: "Icon_Device_Safari")!.precomposed(), LocalAnimatedSticker.device_safari, NSColor(rgb: 0x0079ff), ["Com 2.Com 2.Заливка 1"])
    }
    if device.contains("firefox") {
        return (NSImage(named: "Icon_Device_Firefox")!.precomposed(), LocalAnimatedSticker.device_firefox, NSColor(rgb: 0xff9500), nil)
    }
    if device.contains("opera") {
        return (NSImage(named: "Icon_Device_Opera")!.precomposed(), nil, NSColor(rgb: 0xff3c30), nil)
    }
    if platform.contains("android") {
        return (NSImage(named: "Icon_Device_Android")!.precomposed(), LocalAnimatedSticker.device_android, NSColor(rgb: 0x35c759), ["Eye L.Eye L.Заливка 1", "Eye R.Eye R.Заливка 1"])
    }
    if (platform.contains("macos") || systemVersion.contains("macos")) && !device.contains("iphone") && !device.contains("ipad") {
        return (NSImage(named: "Icon_Device_Apple")!.precomposed(), LocalAnimatedSticker.device_mac, NSColor(rgb: 0x0079ff), nil)
    }
    if device.contains("ipad") {
        return (NSImage(named: "Icon_Device_Ipad2")!.precomposed(), LocalAnimatedSticker.device_ipad, NSColor(rgb: 0x0079ff), ["apple.apple.Заливка 1"])
    }
    if device.contains("iphone") {
        return (NSImage(named: "Icon_Device_Iphone2")!.precomposed(), LocalAnimatedSticker.device_iphone, NSColor(rgb: 0x0079ff), ["apple.apple.Заливка 1"])
    }
    if platform.contains("ios") || platform.contains("macos") || systemVersion.contains("macos") {
        return (NSImage(named: "Icon_Device_Iphone2")!.precomposed(), LocalAnimatedSticker.device_iphone, NSColor(rgb: 0x0079ff), ["apple.apple.Заливка 1"])
    }
    if platform.contains("ubuntu") || systemVersion.contains("ubuntu") {
        return (NSImage(named: "Icon_Device_Ubuntu")!.precomposed(), LocalAnimatedSticker.device_ubuntu, NSColor(rgb: 0x0079ff), ["Ellipse 25.Ellipse 24.Обводка 1", "Ellipse 24.Ellipse 24.Обводка 1", "Union.Union.Заливка 1"])
    }
    if platform.contains("linux") || systemVersion.contains("linux") {
        return (NSImage(named: "Icon_Device_Linux")!.precomposed(), LocalAnimatedSticker.device_linux, NSColor(rgb: 0x8e8e93), nil)
    }
    if platform.contains("windows") || systemVersion.contains("windows") {
        return (NSImage(named: "Icon_Device_Windows")!.precomposed(), LocalAnimatedSticker.device_windows, NSColor(rgb: 0x0079ff), ["Union.Union.Заливка 1"])
    }
    return (NSImage(named: "Icon_Device_Ipad2")!.precomposed(), LocalAnimatedSticker.device_ipad, NSColor(rgb: 0x0079ff), ["apple.apple.Заливка 1"])
}

enum RecentSessionsLoomLibrary {
    private final class Requests {
        let terminate = MetaDisposable()
        let ttl = MetaDisposable()
        var sessions: [String: RecentAccountSession] = [:]

        deinit {
            terminate.dispose()
            ttl.dispose()
        }
    }

    static let ttlDays: [Int32] = [7, 30, 90, 180, 365]

    static func make(context: any AccountContextProtocol) -> LoomLibraries {
        let libraries = LoomLibraries([LoomTelegramLibraries.sessions])
        let images = RecentSessionsImages(fallback: (context as? LoomUIContextProviding)?.loomImages)
        let requests = Requests()
        libraries.implementSource("sessions.list") { [weak context] _, call, update in
            if let view = call.origin as? NSView, let screen = LoomScreenController.owner(of: view) {
                screen.images = images
            }
            guard let context else { return {} }
            let title = SessionTitlePresentation()
            let signal = combineLatest(queue: .mainQueue(), context.activeSessionsContext.state, renamedDeviceModel.get(), appearanceSignal)
            let disposable = signal.start(next: { state, deviceModel, _ in
                let list = RecentSessionsLoomLibrary.list(state, deviceModel: deviceModel, images: images)
                requests.sessions = list.sessions
                guard case let .record(current)? = list.record["current"], let currentTitle = current["title"]?.asString else {
                    title.reset()
                    update(.record(list.record))
                    return
                }
                title.update(currentTitle) { text in
                    var current = current.dictionary
                    current["displayTitle"] = .string(text)
                    var record = list.record
                    record["current"] = .record(current)
                    update(.record(record))
                }
            })
            return {
                disposable.dispose()
                title.reset()
            }
        }
        libraries.implementAction("sessions.preview") { [weak context] args, call in
            guard let context, let id = args.first?.text, let session = requests.sessions[id], let controller = SessionModalController(context: context, session: session) else { return }
            let source = (call.origin as? LoomView)?.interactionView(id: id)
            showModal(with: controller, for: context.window, morphSource: source.map { source in { [weak source] in source } })
        }
        libraries.implementAction("sessions.rename") { [weak context] args, call in
            guard let context, let controller = LoomScreens.modal("sessions.renamedevice", context: context, state: SessionsLoomLibrary.renameDeviceState()) else { return }
            let source = args.first.flatMap { (call.origin as? LoomView)?.interactionView(id: $0.text) }
            showModal(with: controller, for: context.window, morphSource: source.map { source in { [weak source] in source } })
        }
        libraries.implementAction("sessions.terminateOthers") { [weak context] args, call in
            guard let context, let event = args.first?.text else { return }
            requests.terminate.set(showModalProgress(signal: context.activeSessionsContext.removeOther(), for: context.window).start(error: { error in
                switch error {
                case .freshReset:
                    call.send(event, [.string("freshReset")])
                case .generic:
                    call.send(event, [.string("error")])
                }
            }, completed: {
                call.send(event, [.string("success")])
            }))
        }
        libraries.implementAction("sessions.setTtl") { [weak context] args, call in
            guard let context, args.count > 1, let event = args.first?.text, let days = args[1].asInt else { return }
            requests.ttl.set(showModalProgress(signal: context.activeSessionsContext.updateAuthorizationTTL(days: Int32(days)), for: context.window).start(error: { [weak context] _ in
                context?.activeSessionsContext.loadMore()
                call.send(event, [.string("error")])
            }, completed: {
                call.send(event, [.string("success")])
            }))
        }
        libraries.implementAction("sessions.loadMore") { [weak context] _, _ in
            context?.activeSessionsContext.loadMore()
        }
        return libraries
    }

    static func ttlText(_ ttl: Int32) -> String {
        if ttl >= 365 {
            return L.timer.years(Int(ttl / 365))
        }
        return autoremoveLocalized(Int(ttl * 24 * 60 * 60))
    }

    static func ttlOptions() -> [Value] {
        let titles = [L.timer.weeks(1), L.timer.months(1), L.timer.months(3), L.timer.months(6), L.timer.years(1)]
        return zip(titles, ttlDays).map { title, days in .record(["title": .string(title), "id": .int(Int(days))]) }
    }

    static func list(_ state: ActiveSessionsContextState, deviceModel: String?, images: RecentSessionsImages) -> (record: [String: Value], sessions: [String: RecentAccountSession]) {
        var sessions: [String: RecentAccountSession] = [:]
        func row(_ session: RecentAccountSession, title: String? = nil) -> Value {
            let id = "\(session.hash)"
            sessions[id] = session
            let app = (session.appName + " " + session.appVersion.prefixWithDots(30) + ", " + session.platform + " " + session.systemVersion).trimmed
            let date = session.isCurrent ? L.peer.statusOnline : (DateUtils.string(forMessageListDate: session.activityDate) ?? "")
            return .record([
                "id": .string(id),
                "icon": .string(images.name(for: session)),
                "title": .string(title ?? session.deviceModel),
                "app": .string(app),
                "location": .string((session.ip + " " + session.country).trimmed),
                "date": .string(date),
                "current": .bool(session.isCurrent),
            ])
        }
        let current = state.sessions.first(where: { $0.hash == 0 })
        let sorted = state.sessions.filter { $0.hash != 0 }.sorted(by: { $0.activityDate > $1.activityDate })
        let incomplete = sorted.filter { $0.flags.contains(.passwordPending) }
        let others = sorted.filter { !$0.flags.contains(.passwordPending) }
        let loaded = !(state.sessions.isEmpty && state.isLoadingMore)
        let record: [String: Value] = [
            "loaded": .bool(loaded),
            "current": current.map { row($0, title: deviceModel ?? $0.deviceModel) } ?? .null,
            "incomplete": .list(incomplete.map { row($0) }),
            "others": .list(others.map { row($0) }),
            "hasOthers": .bool(state.sessions.count > 1),
            "ttlText": .string(ttlText(state.ttlDays)),
            "ttlOptions": .list(ttlOptions()),
        ]
        return (record, sessions)
    }
}

final class RecentSessionsImages: LoomImageSource {
    private static let prefix = "sessionIcon:"
    private let fallback: LoomImageSource?
    private var cache: [String: CGImage] = [:]

    init(fallback: LoomImageSource?) {
        self.fallback = fallback
    }

    func name(for session: RecentAccountSession) -> String {
        let name = RecentSessionsImages.prefix + "\(session.hash):\(theme.colors.parent.isMonochrome ? "m" : "c")"
        if cache[name] == nil, let image = iconForSession(session).0 {
            cache[name] = image
        }
        return name
    }

    func handles(_ name: String) -> Bool {
        name.hasPrefix(RecentSessionsImages.prefix) || fallback?.handles(name) == true
    }

    func appliesTransforms(_ name: String) -> Bool {
        !name.hasPrefix(RecentSessionsImages.prefix) && fallback?.appliesTransforms(name) == true
    }

    func loadImage(_ name: String, size: CGSize, scale: CGFloat, options: LoomImageOptions, update: @escaping (CGImage?, Bool) -> Void) -> LoomImageRequest? {
        guard !name.hasPrefix(RecentSessionsImages.prefix), let fallback else { return loadImage(name, size: size, scale: scale, update: update) }
        return fallback.appliesTransforms(name) ? fallback.loadImage(name, size: size, scale: scale, options: options, update: update) : fallback.loadImage(name, size: size, scale: scale, update: update)
    }

    func loadImage(_ name: String, size: CGSize, scale: CGFloat, update: @escaping (CGImage?, Bool) -> Void) -> LoomImageRequest? {
        guard name.hasPrefix(RecentSessionsImages.prefix) else { return fallback?.loadImage(name, size: size, scale: scale, update: update) }
        update(cache[name], false)
        return nil
    }
}
