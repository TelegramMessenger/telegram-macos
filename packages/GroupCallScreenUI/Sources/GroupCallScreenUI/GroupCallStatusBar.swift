import Cocoa
import InputDataUI
import Localization
import LoomCore
@_spi(LoomTools) import LoomUI
import LoomAppKit
import TelegramContext
import TelegramTheme

private final class GroupCallStatusStrings: LoomEnvironment {
    func localized(_ key: String) -> String {
        Localization.translate(key: key, [])
    }
}

final class GroupCallStatusBar: LoomRuntimeDelegate {
    private static let document: Document = {
        let source = LoomScreenSource.bundled(id: "calls.groupcall.statusbar", bundle: .module)
        guard let document = try? source.bundledDocument() else {
            preconditionFailure("Missing group call status bar document")
        }
        return document
    }()

    private static let pulseFrames: [NSImage?] = {
        var theme = LoomTheme.dark
        theme.colors["background"] = NSColor.clear.cgColor
        let atlas = LoomView(document: document, theme: theme, initialState: ["drawAtlas": .bool(true)],
                             trust: .app, startsSources: false, rendersInitially: false)
        guard let width = atlas.runtime.value(of: "frameWidth")?.asDouble,
              let height = atlas.runtime.value(of: "frameHeight")?.asDouble,
              let count = atlas.runtime.value(of: "frameCount")?.asInt, count > 0 else { return [] }
        atlas.frame = NSRect(x: 0, y: 0, width: width * Double(count), height: height)
        atlas.updateNow()
        guard let image = atlas.snapshotImage(scale: System.backingScale), image.width.isMultiple(of: count) else { return [] }
        let frameWidth = image.width / count
        return (0..<count).map { index in
            let rect = CGRect(x: index * frameWidth, y: 0, width: frameWidth, height: image.height)
            return image.cropping(to: rect).map { NSImage(cgImage: $0, size: NSSize(width: width, height: height)) }
        }
    }()

    private let sharedContext: any SharedAccountContextProtocol
    private let runtime: LoomRuntime
    private let pick: (String) -> Void

    init(sharedContext: any SharedAccountContextProtocol, pick: @escaping (String) -> Void) {
        self.sharedContext = sharedContext
        self.pick = pick
        runtime = LoomRuntime(document: Self.document, environment: GroupCallStatusStrings(), trust: .app)
        runtime.delegate = self
    }

    func update(_ sharing: [Value]) { runtime.handle("updateSharing", sharing) }

    deinit {
        runtime.cancelScheduledActions()
        restoreStatusIcon()
        sharedContext.callStatusBarMenuItems = nil
    }

    func loomRuntimeNeedsFlush(_ runtime: LoomRuntime) {}

    func loomRuntime(_ runtime: LoomRuntime, emitted name: String, args: [Value]) {
        switch name {
        case "statusMenu":
            setMenu(args.first?.asList ?? [])
        case "prepareStatusIcon":
            _ = Self.pulseFrames
        case "statusIconFrame":
            guard let index = args.first?.asInt, Self.pulseFrames.indices.contains(index),
                  let image = Self.pulseFrames[index] else { return }
            sharedContext.updateStatusBarImage(image)
        case "restoreStatusIcon":
            restoreStatusIcon()
        default:
            break
        }
    }

    private func setMenu(_ rows: [Value]) {
        let items: [ContextMenuItem] = rows.compactMap { value in
            guard case let .record(row) = value, let title = row["title"]?.asString, let id = row["id"]?.asString,
                  let icon = (row["icon"]?.asString).flatMap(TelegramThemeImage.init) else { return nil }
            return ContextMenuItem(title, handler: { [weak self] in self?.pick(id) }, image: TelegramThemeHooks.shared.image(icon))
        }
        sharedContext.callStatusBarMenuItems = items.isEmpty ? nil : { items }
    }

    private func restoreStatusIcon() {
        GroupCallScreenUIHooks.shared.forceUpdateStatusBarIconByDockTile(sharedContext)
    }
}
