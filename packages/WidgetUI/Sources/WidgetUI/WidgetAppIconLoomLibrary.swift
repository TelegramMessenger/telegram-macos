import Cocoa
import TGUIKit
import SwiftSignalKit
import TelegramCore
import Postbox
import InAppSettings
import Localization
import TelegramTheme
import TelegramContext
import InputDataUI
import ImageDecodeXPC
import LoomCore
import LoomUI
import LoomTelegram

enum WidgetAppIconLoomLibrary {
    static let iconSize = CGSize(width: 60, height: 70)
    static let rowCount = 4
    private static let defaultIconName = "Default.icns"

    private static func isPremiumIcon(_ icon: TelegramApplicationIcons.Icon) -> Bool {
        if let fileName = icon.file.fileName, fileName.contains("Premium") {
            return true
        }
        return false
    }

    static func sample(_ icons: [TelegramApplicationIcons.Icon], random: (Int, Int) -> [Int] = { count, limit in Array(Array(0..<count).shuffled().prefix(limit)) }) -> [TelegramApplicationIcons.Icon] {
        guard let first = icons.first else { return [] }
        let rest = Array(icons.dropFirst())
        return [first] + random(rest.count, min(7, rest.count)).map { rest[$0] }
    }

    static func id(_ icon: TelegramApplicationIcons.Icon, index: Int) -> String {
        icon.file.fileName ?? "\(index)"
    }

    static func record(icons: [TelegramApplicationIcons.Icon], selected: String?, isPremium: Bool, loading: [String: Bool], image: (String) -> String) -> Value {
        var list: [Value] = []
        for (i, icon) in icons.enumerated() {
            let id = self.id(icon, index: i)
            let isSelected = selected == icon.file.fileName || (icon.file.fileName == defaultIconName && selected == nil)
            let locked = !isPremium && isPremiumIcon(icon)
            let isLoading = loading[id] ?? true
            let name = (icon.file.fileName ?? "").components(separatedBy: ".").first?.replacingOccurrences(of: "_", with: " ") ?? ""
            list.append(.record([
                "id": .string(id),
                "image": .string(isLoading ? "" : image(id)),
                "selected": .bool(isSelected),
                "locked": .bool(locked),
                "loading": .bool(isLoading),
                "label": .string(name.isEmpty ? L.appearanceSettings.dockIcon : name),
                "x": .int(20 + (i % rowCount) * Int(iconSize.width)),
                "y": .int(20 + (i / rowCount) * Int(iconSize.height)),
            ]))
        }
        let rows = Int(ceil(CGFloat(icons.count) / CGFloat(rowCount)))
        return .record([
            "icons": .list(list),
            "boxHeight": .int(rows * Int(iconSize.height) + 30),
        ])
    }

    private final class Holder {
        var icons: [TelegramApplicationIcons.Icon] = []
        var shown: [TelegramApplicationIcons.Icon] = []
        var selected: String?
        var loading: [String: Bool] = [:]
        var watched: Set<String> = []
        var update: ((Value) -> Void)?
        let fetch = DisposableSet()
        let status = DisposableSet()
        let state = MetaDisposable()

        deinit {
            fetch.dispose()
            status.dispose()
            state.dispose()
        }
    }

    static func make(context: any AccountContextProtocol, images: WidgetLoomImages) -> LoomLibraries {
        let libraries = LoomLibraries(LoomTelegramLibraries.declarations)
        let holder = Holder()
        let accountManager = context.sharedContext.accountManager
        let mediaBox = context.account.postbox.mediaBox

        func send() {
            holder.update?(record(icons: holder.shown, selected: holder.selected, isPremium: context.isPremium, loading: holder.loading, image: images.dockName))
        }

        func watch(_ icons: [TelegramApplicationIcons.Icon]) {
            for (i, icon) in icons.enumerated() {
                let id = self.id(icon, index: i)
                guard !holder.watched.contains(id) else { continue }
                holder.watched.insert(id)
                holder.fetch.add(fetchedMediaResource(mediaBox: mediaBox, userLocation: .other, userContentType: .other, reference: .media(media: AnyMediaReference.message(message: icon.reference, media: icon.file), resource: icon.file.resource)).start())
                holder.status.add((mediaBox.resourceStatus(icon.file.resource, approximateSynchronousValue: true) |> deliverOnMainQueue).start(next: { status in
                    let loading: Bool
                    if case .Local = status { loading = false } else { loading = true }
                    images.dockPath(id, mediaBox.resourceStoragePath(icon.file.resource))
                    if holder.loading[id] != loading {
                        holder.loading[id] = loading
                        send()
                    }
                }))
            }
        }

        func shuffle() {
            holder.shown = sample(holder.icons)
            watch(holder.shown)
        }

        libraries.implementSource("widgetAppIcon.state") { _, _, update in
            holder.update = update
            holder.state.set(combineLatest(queue: .mainQueue(), context.engine.resources.applicationIcons(), dockSettings(accountManager: accountManager)).start(next: { icons, settings in
                holder.icons = icons.icons
                holder.selected = settings.iconSelected
                if holder.shown.isEmpty {
                    shuffle()
                }
                send()
            }))
            return {
                holder.update = nil
                holder.state.set(nil)
            }
        }

        libraries.implementAction("widgetAppIcon.shuffle") { _, _ in
            shuffle()
            send()
        }

        libraries.implementAction("widgetAppIcon.select") { args, _ in
            guard let id = args.first?.text, let index = holder.shown.indices.first(where: { self.id(holder.shown[$0], index: $0) == id }) else { return }
            let icon = holder.shown[index]
            if isPremiumIcon(icon), !context.isPremium {
                AppActions.perform(.featureShowPremiumBoarding, context, (context.window, .settings, false, nil, nil))
                return
            }
            _ = updateDockSettings(accountManager: accountManager, { $0.withUpdatedIcon(icon.file.fileName) }).startStandalone()
        }

        libraries.implementAction("widgetAppIcon.openAppearance") { _, _ in
            AppActions.perform(.widgetOpenAppearance, context)
        }

        return libraries
    }
}

final class WidgetLoomImages: LoomImageSource {
    private static let dockPrefix = "appearance.dock:"
    private let fallback: LoomImageSource?
    private var dockPaths: [String: String] = [:]
    private var dockImages: [String: CGImage] = [:]

    init(fallback: LoomImageSource?) {
        self.fallback = fallback
    }

    func dockName(_ id: String) -> String {
        Self.dockPrefix + id
    }

    func dockPath(_ id: String, _ path: String) {
        if dockPaths[id] != path {
            dockPaths[id] = path
            dockImages[id] = nil
        }
    }

    func handles(_ name: String) -> Bool {
        name == "widget.shuffle" || name.hasPrefix(Self.dockPrefix) || fallback?.handles(name) == true
    }

    func appliesTransforms(_ name: String) -> Bool {
        name.hasPrefix(Self.dockPrefix) || fallback?.appliesTransforms(name) == true
    }

    func loadImage(_ name: String, size: CGSize, scale: CGFloat, options: LoomImageOptions, update: @escaping (CGImage?, Bool) -> Void) -> LoomImageRequest? {
        guard name == "widget.shuffle" || name.hasPrefix(Self.dockPrefix) else {
            return fallback?.loadImage(name, size: size, scale: scale, options: options, update: update)
        }
        return loadImage(name, size: size, scale: scale, update: update)
    }

    func loadImage(_ name: String, size: CGSize, scale: CGFloat, update: @escaping (CGImage?, Bool) -> Void) -> LoomImageRequest? {
        if name == "widget.shuffle" {
            update(theme.icons.widget_peers_favorite, false)
            return nil
        }
        guard name.hasPrefix(Self.dockPrefix) else {
            return fallback?.loadImage(name, size: size, scale: scale, update: update)
        }
        let id = String(name.dropFirst(Self.dockPrefix.count))
        if let image = dockImages[id] {
            update(image, false)
            return nil
        }
        guard let path = dockPaths[id] else {
            update(nil, false)
            return nil
        }
        var cancelled = false
        let disposable = (Signal<CGImage?, NoError> { subscriber in
            let data = MediaBoxContent.read(path: path)
            let pixels = Int(ceil(60 * max(scale, 1)))
            let image = data.flatMap { data -> CGImage? in
                let identity = isolatedFileIdentity(URL(fileURLWithPath: path), count: data.count)
                if let chunk = widgetIcnsRepresentation(data, pixels: pixels), let image = NSImage(isolatedData: chunk, sourceIdentity: identity.map { "\($0):\(pixels)" })?._cgImage {
                    return image
                }
                return widgetCreateNSImage(fromIcnsData: data, identity: identity, withSize: NSMakeSize(60, 60))?._cgImage
            }
            subscriber.putNext(image)
            subscriber.putCompletion()
            return EmptyDisposable
        } |> runOn(Queue(queue: ImageDecodeClient.synchronousQueue)) |> deliverOnMainQueue).start(next: { [weak self] image in
            guard !cancelled else { return }
            if let image { self?.dockImages[id] = image }
            update(image, true)
        })
        return LoomImageRequest {
            cancelled = true
            disposable.dispose()
        }
    }
}

private func widgetIcnsRepresentation(_ data: Data, pixels: Int) -> Data? {
    let sizes: [String: Int] = ["icp4": 16, "icp5": 32, "icp6": 64, "ic07": 128, "ic08": 256, "ic09": 512, "ic10": 1024, "ic11": 32, "ic12": 64, "ic13": 256, "ic14": 512]
    let bytes = [UInt8](data)
    func word(_ at: Int) -> Int { Int(bytes[at]) << 24 | Int(bytes[at + 1]) << 16 | Int(bytes[at + 2]) << 8 | Int(bytes[at + 3]) }
    guard bytes.count > 8, String(bytes: bytes[0 ..< 4], encoding: .ascii) == "icns" else { return nil }
    var best: (size: Int, range: Range<Int>)?
    var offset = 8
    while offset + 8 <= bytes.count {
        let length = word(offset + 4)
        guard length >= 8, offset + length <= bytes.count else { break }
        if let type = String(bytes: bytes[offset ..< offset + 4], encoding: .ascii), let size = sizes[type], size >= pixels, best.map({ size < $0.size }) ?? true {
            best = (size, offset + 8 ..< offset + length)
        }
        offset += length
    }
    return best.map { data.subdata(in: $0.range) }
}

private func widgetCreateNSImage(fromIcnsData data: Data?, identity: String? = nil, withSize size: NSSize) -> NSImage? {
    guard let data, let iconFile = NSImage(isolatedData: data, sourceIdentity: identity),
          let representation = iconFile.bestRepresentation(for: NSRect(origin: .zero, size: size), context: nil, hints: nil) else { return nil }
    let image = NSImage(size: size)
    image.addRepresentation(representation)
    return image
}

func WidgetAppIconController(_ context: any AccountContextProtocol) -> ViewController? {
    guard let environment = (context as? LoomUIContextProviding)?.loomUI else { return nil }
    let images = WidgetLoomImages(fallback: (context as? LoomUIContextProviding)?.loomImages)
    let controller = LoomScreens.make(.bundled(id: "widget.appicon", bundle: .module), environment: environment, account: context, libraries: WidgetAppIconLoomLibrary.make(context: context, images: images), images: images)
    controller?.bar = .init(height: 0)
    return controller
}
