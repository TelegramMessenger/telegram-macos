import Cocoa
import DateUtils
import InputDataUI
import LocalAnimations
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

private enum SessionDeviceIcon {
    case iPhoneDuo
    case iPhonePro
    case iPhoneAir
    case iPhoneStandard
    case iPhoneE
    case iPhoneProClassic
    case iPhoneClassic
    case iPhoneDual
    case iPhoneHome
    case iPhoneGeneric
    case iPhoneSimulator

    case iPadPro
    case iPadAir
    case iPadHome

    case macBookPro
    case macBookAir
    case iMac
    case macMini
    case macStudio
    case macPro

    case watch
    case watchUltra
    case visionPro

    case galaxyS
    case galaxyUltra
    case galaxyFold
    case galaxyFlip
    case galaxyTab
    case pixel
    case xiaomi
    case vivo
    case oppo
    case nothing
    case androidGeneric

    var assetName: String {
        switch self {
        case .iPhoneDuo: return "Icon_Device_iPhoneDuo"
        case .iPhonePro: return "Icon_Device_iPhonePro"
        case .iPhoneAir: return "Icon_Device_iPhoneAir"
        case .iPhoneStandard: return "Icon_Device_iPhoneStandard"
        case .iPhoneE: return "Icon_Device_iPhoneE"
        case .iPhoneProClassic: return "Icon_Device_iPhoneProClassic"
        case .iPhoneClassic: return "Icon_Device_iPhoneClassic"
        case .iPhoneDual: return "Icon_Device_iPhoneDual"
        case .iPhoneHome: return "Icon_Device_iPhoneHome"
        case .iPhoneGeneric: return "Icon_Device_iPhoneGeneric"
        case .iPhoneSimulator: return "Icon_Device_iPhoneSimulator"
        case .iPadPro: return "Icon_Device_iPadPro"
        case .iPadAir: return "Icon_Device_iPadAir"
        case .iPadHome: return "Icon_Device_iPadHome"
        case .macBookPro: return "Icon_Device_MacBookPro"
        case .macBookAir: return "Icon_Device_MacBookAir"
        case .iMac: return "Icon_Device_iMac"
        case .macMini: return "Icon_Device_MacMini"
        case .macStudio: return "Icon_Device_MacStudio"
        case .macPro: return "Icon_Device_MacPro"
        case .watch: return "Icon_Device_Watch"
        case .watchUltra: return "Icon_Device_WatchUltra"
        case .visionPro: return "Icon_Device_VisionPro"
        case .galaxyS: return "Icon_Device_GalaxyS"
        case .galaxyUltra: return "Icon_Device_GalaxyUltra"
        case .galaxyFold: return "Icon_Device_GalaxyFold"
        case .galaxyFlip: return "Icon_Device_GalaxyFlip"
        case .galaxyTab: return "Icon_Device_GalaxyTab"
        case .pixel: return "Icon_Device_Pixel"
        case .xiaomi: return "Icon_Device_Xiaomi"
        case .vivo: return "Icon_Device_Vivo"
        case .oppo: return "Icon_Device_OPPO"
        case .nothing: return "Icon_Device_Nothing"
        case .androidGeneric: return "Icon_Device_AndroidGeneric"
        }
    }

    var fallbackAssetName: String {
        switch self {
        case .macBookPro, .macBookAir, .iMac, .macMini, .macStudio, .macPro:
            return "Icon_Device_Apple"
        case .iPadPro, .iPadAir, .iPadHome:
            return "Icon_Device_Ipad2"
        case .galaxyS, .galaxyUltra, .galaxyFold, .galaxyFlip, .galaxyTab, .pixel, .xiaomi, .vivo, .oppo, .nothing, .androidGeneric:
            return "Icon_Device_Android"
        default:
            return "Icon_Device_Iphone2"
        }
    }

    var image: CGImage? {
        (NSImage(named: assetName) ?? NSImage(named: fallbackAssetName))?.precomposed()
    }

    var animation: LocalAnimatedSticker {
        switch self {
        case .iPhoneDuo: return .device_iphoneduo
        case .iPhonePro: return .device_iphonepro
        case .iPhoneAir: return .device_iphoneair
        case .iPhoneStandard: return .device_iphonestandard
        case .iPhoneE: return .device_iphonee
        case .iPhoneProClassic: return .device_iphoneproclassic
        case .iPhoneClassic: return .device_iphoneclassic
        case .iPhoneDual: return .device_iphonedual
        case .iPhoneHome: return .device_iphonehome
        case .iPhoneGeneric: return .device_iphonegeneric
        case .iPhoneSimulator: return .device_iphonesimulator
        case .iPadPro: return .device_ipadpro
        case .iPadAir: return .device_ipadair
        case .iPadHome: return .device_ipadhome
        case .macBookPro: return .device_macbookpro
        case .macBookAir: return .device_macbookair
        case .iMac: return .device_imac
        case .macMini: return .device_macmini
        case .macStudio: return .device_macstudio
        case .macPro: return .device_macpro
        case .watch: return .device_watch
        case .watchUltra: return .device_watchultra
        case .visionPro: return .device_visionpro
        case .galaxyS: return .device_galaxys
        case .galaxyUltra: return .device_galaxyultra
        case .galaxyFold: return .device_galaxyfold
        case .galaxyFlip: return .device_galaxyflip
        case .galaxyTab: return .device_galaxytab
        case .pixel: return .device_pixel
        case .xiaomi: return .device_xiaomi
        case .vivo: return .device_vivo
        case .oppo: return .device_oppo
        case .nothing: return .device_nothing
        case .androidGeneric: return .device_androidgeneric
        }
    }

    var sheetBackgroundColor: NSColor {
        switch self {
        case .galaxyS, .galaxyUltra, .galaxyFold, .galaxyFlip, .galaxyTab, .pixel, .xiaomi, .vivo, .oppo, .nothing, .androidGeneric:
            return NSColor(rgb: 0x34c759)
        case .iPhoneSimulator:
            return NSColor(rgb: 0x8e8e93)
        default:
            return NSColor(rgb: 0x0a84ff)
        }
    }
}

private func leadingNumber(_ string: String) -> Int? {
    let digits = string.prefix(while: { $0.isASCII && $0.isNumber })
    return Int(digits)
}

private func generationNumber(_ device: String) -> Int? {
    guard let genRange = device.range(of: " gen)"), let openRange = device.range(of: "(", options: .backwards, range: device.startIndex ..< genRange.lowerBound) else {
        return nil
    }
    return leadingNumber(String(device[openRange.upperBound ..< genRange.lowerBound]))
}

private func iPhoneDeviceIcon(device: String) -> SessionDeviceIcon {
    if device.contains("simulator") {
        return .iPhoneSimulator
    }
    if device.contains("ipod") {
        return .iPhoneHome
    }
    if device.contains("duo") {
        return .iPhoneDuo
    }
    if device.contains("air") {
        return .iPhoneAir
    }
    guard let nameRange = device.range(of: "iphone") else {
        return .iPhoneGeneric
    }
    let name = device[nameRange.upperBound...].trimmingCharacters(in: .whitespaces)
    if name.hasPrefix("se") {
        return .iPhoneHome
    }
    if name.hasPrefix("xr") {
        return .iPhoneE
    }
    if name.hasPrefix("x") {
        return .iPhoneStandard
    }
    guard let generation = leadingNumber(name) else {
        return .iPhoneGeneric
    }
    if generation <= 8 {
        return .iPhoneHome
    }
    let suffix = name.drop(while: { $0.isASCII && $0.isNumber })
    if suffix == "e" || suffix.hasPrefix("e ") {
        return .iPhoneE
    }
    if name.contains("pro") {
        return generation >= 17 ? .iPhonePro : (generation >= 11 ? .iPhoneProClassic : .iPhoneGeneric)
    }
    if generation >= 16 {
        return .iPhoneStandard
    } else if generation >= 13 {
        return .iPhoneClassic
    } else if generation >= 11 {
        return .iPhoneDual
    } else {
        return .iPhoneGeneric
    }
}

private func iPadDeviceIcon(device: String) -> SessionDeviceIcon {
    let generation = generationNumber(device)
    if device.contains("pro") {
        if device.contains("9.7") || device.contains("10.5") {
            return .iPadHome
        }
        if device.contains("12.9") && generation == nil {
            return .iPadHome
        }
        if !device.contains("inch") && generation == 2 {
            return .iPadHome
        }
        return .iPadPro
    }
    if device.contains("air") {
        if device.contains("inch") {
            return .iPadAir
        }
        return (generation ?? 0) >= 4 ? .iPadAir : .iPadHome
    }
    if device.contains("mini") {
        return (generation ?? 0) >= 6 ? .iPadAir : .iPadHome
    }
    if device.contains("unknown") {
        return .iPadAir
    }
    return (generation ?? 0) >= 10 ? .iPadAir : .iPadHome
}

private func macDeviceIcon(device: String) -> SessionDeviceIcon {
    let compact = device.replacingOccurrences(of: " ", with: "")
    if compact.contains("macbookpro") {
        return .macBookPro
    }
    if compact.contains("macbook") {
        return .macBookAir
    }
    if compact.contains("imac") {
        return .iMac
    }
    if compact.contains("macmini") {
        return .macMini
    }
    if compact.contains("macstudio") {
        return .macStudio
    }
    if compact.contains("macpro") {
        return .macPro
    }
    return .macBookAir
}

private func androidDeviceIcon(device: String) -> SessionDeviceIcon {
    var samsungCode: [Character] = []
    if let range = device.range(of: "sm-") {
        samsungCode = Array(device[range.upperBound...].prefix(while: { $0.isLetter || $0.isNumber }))
    }
    let isSamsung = !samsungCode.isEmpty || device.contains("samsung") || device.contains("galaxy")
    let code = String(samsungCode)

    if code.hasPrefix("f9") || device.contains("fold") {
        return .galaxyFold
    }
    if code.hasPrefix("f7") || device.contains("flip") || device.contains("razr") {
        return .galaxyFlip
    }
    if code.hasPrefix("x") || code.hasPrefix("t") || code.hasPrefix("p") || device.contains("pad") || device.contains("tablet") || device.contains(" tab") {
        return .galaxyTab
    }
    if isSamsung {
        if samsungCode.count >= 4 && (samsungCode[0] == "s" || samsungCode[0] == "g") && samsungCode[1] == "9" && samsungCode[3] == "8" {
            return .galaxyUltra
        }
        if code.hasPrefix("n9") || device.contains("ultra") || device.contains("note") {
            return .galaxyUltra
        }
        return .galaxyS
    }
    if device.contains("pixel") {
        return .pixel
    }
    if device.contains("xiaomi") || device.contains("redmi") || device.contains("poco") {
        return .xiaomi
    }
    if device.contains("vivo") || device.contains("iqoo") {
        return .vivo
    }
    if device.contains("oppo") {
        return .oppo
    }
    if device.contains("nothing") || device.contains("cmf") {
        return .nothing
    }
    return .androidGeneric
}

private func coloredIconForSession(_ session: RecentAccountSession) -> (CGImage?, LocalAnimatedSticker?, NSColor?, [String]?) {
    let platform = session.platform.lowercased()
    let device = session.deviceModel.lowercased()
    let systemVersion = session.systemVersion.lowercased()
    if session.isCurrent {
        let model = macDeviceIcon(device: device)
        let icon = model.image ?? NSImage(named: "Icon_Device_Apple")!.precomposed()
        return (icon, model.animation, model.sheetBackgroundColor, nil)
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
        return (NSImage(named: "Icon_Device_Safari")!.precomposed(), LocalAnimatedSticker.device_safari, NSColor(rgb: 0x0a84ff), ["Com 2.Com 2.Заливка 1"])
    }
    if device.contains("firefox") {
        return (NSImage(named: "Icon_Device_Firefox")!.precomposed(), LocalAnimatedSticker.device_firefox, NSColor(rgb: 0xff9500), nil)
    }
    if device.contains("opera") {
        return (NSImage(named: "Icon_Device_Opera")!.precomposed(), nil, NSColor(rgb: 0xff3c30), nil)
    }
    if platform.contains("android") {
        let model = androidDeviceIcon(device: device)
        let icon = model.image ?? NSImage(named: "Icon_Device_Android")!.precomposed()
        return (icon, model.animation, model.sheetBackgroundColor, nil)
    }
    if device.contains("vision") || device.contains("realitydevice") {
        let model = SessionDeviceIcon.visionPro
        return (model.image, model.animation, model.sheetBackgroundColor, nil)
    }
    if device.contains("watch") {
        let model: SessionDeviceIcon = device.contains("ultra") ? .watchUltra : .watch
        return (model.image, model.animation, model.sheetBackgroundColor, nil)
    }
    if (platform.contains("macos") || systemVersion.contains("macos")) && !device.contains("iphone") && !device.contains("ipad") {
        let model = macDeviceIcon(device: device)
        let icon = model.image ?? NSImage(named: "Icon_Device_Apple")!.precomposed()
        return (icon, model.animation, model.sheetBackgroundColor, nil)
    }
    if device.contains("ipad") {
        let model = iPadDeviceIcon(device: device)
        let icon = model.image ?? NSImage(named: "Icon_Device_Ipad2")!.precomposed()
        return (icon, model.animation, model.sheetBackgroundColor, nil)
    }
    if device.contains("iphone") || device.contains("ipod") {
        let model = iPhoneDeviceIcon(device: device)
        let icon = model.image ?? NSImage(named: "Icon_Device_Iphone2")!.precomposed()
        return (icon, model.animation, model.sheetBackgroundColor, nil)
    }
    if platform.contains("ios") || platform.contains("macos") || systemVersion.contains("macos") {
        let model = SessionDeviceIcon.iPhoneGeneric
        let icon = model.image ?? NSImage(named: "Icon_Device_Iphone2")!.precomposed()
        return (icon, model.animation, model.sheetBackgroundColor, nil)
    }
    if platform.contains("ubuntu") || systemVersion.contains("ubuntu") {
        return (NSImage(named: "Icon_Device_Ubuntu")!.precomposed(), LocalAnimatedSticker.device_ubuntu, NSColor(rgb: 0xff9500), ["Ellipse 25.Ellipse 24.Обводка 1", "Ellipse 24.Ellipse 24.Обводка 1", "Union.Union.Заливка 1"])
    }
    if platform.contains("linux") || systemVersion.contains("linux") {
        return (NSImage(named: "Icon_Device_Linux")!.precomposed(), LocalAnimatedSticker.device_linux, NSColor(rgb: 0x8e8e93), nil)
    }
    if platform.contains("windows") || systemVersion.contains("windows") {
        return (NSImage(named: "Icon_Device_Windows")!.precomposed(), LocalAnimatedSticker.device_windows, NSColor(rgb: 0x0a84ff), ["Union.Union.Заливка 1"])
    }
    let model = SessionDeviceIcon.iPadAir
    return (NSImage(named: "Icon_Device_Ipad2")!.precomposed(), model.animation, model.sheetBackgroundColor, nil)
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

    static func list(_ state: ActiveSessionsContextState, deviceModel: String?, images: RecentSessionsImages) -> (record: [String: Value], sessions: [String: RecentAccountSession]) {
        var sessions: [String: RecentAccountSession] = [:]
        func row(_ session: RecentAccountSession, title: String? = nil) -> Value {
            let id = "\(session.hash)"
            sessions[id] = session
            let app = (session.appName + " " + session.appVersion.prefixWithDots(30) + ", " + session.platform + " " + session.systemVersion).trimmed
            let date = session.isCurrent ? "" : (DateUtils.string(forMessageListDate: session.activityDate) ?? "")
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
            "ttlDays": .int(Int(state.ttlDays)),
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
