import Foundation
import InputDataUI
import Localization
import LoomApp
import LoomUI
import PlatformServices
import TelegramContext
import TelegramTheme

final class GroupCallStatusBar {
    private static let document: Document = {
        let source = LoomScreenSource.bundled(id: "calls.groupcall.statusbar", bundle: .module)
        guard let document = try? source.bundledDocument() else {
            preconditionFailure("Missing group call status bar document")
        }
        return document
    }()

    private static let pulseFrames: [LoomPixelImage?] = {
        let count = Rules(document: document, trust: .app).value(of: "frameCount")?.asInt ?? 0
        guard count > 0, let image = LoomArtwork.image("calls.groupcall.statusbar", bundle: .module, state: ["drawAtlas": .bool(true)],
            colors: ["background": PlatformColor.clear.cgColor], scale: System.backingScale, space: LoomRasterSpace.sRGB),
              image.width.isMultiple(of: count) else { return [] }
        let frameWidth = image.width / count
        return (0..<count).map { index in
            image.cropping(to: CGRect(x: index * frameWidth, y: 0, width: frameWidth, height: image.height))
        }
    }()

    private let sharedContext: any SharedAccountContextProtocol
    private let runtime: Rules
    private let pick: (String) -> Void

    init(sharedContext: any SharedAccountContextProtocol, pick: @escaping (String) -> Void) {
        self.sharedContext = sharedContext
        self.pick = pick
        runtime = Rules(document: Self.document, environment: LoomStrings.shared, initialState: ["steady": .bool(PlatformTray.isUsed)], trust: .app)
        runtime.onEmit = { [weak self] in self?.receive($0, $1) }
    }

    func update(_ sharing: [Value]) { runtime.handle("updateSharing", sharing) }

    deinit {
        runtime.cancelScheduledActions()
        restoreStatusIcon()
        sharedContext.callStatusBarMenuItems = nil
    }

    private func receive(_ name: String, _ args: [Value]) {
        switch name {
        case "statusMenu":
            setMenu(args.first?.asList ?? [])
        case "prepareStatusIcon":
            _ = Self.pulseFrames
        case "statusIconFrame":
            guard let index = args.first?.asInt, Self.pulseFrames.indices.contains(index),
                  let image = Self.pulseFrames[index] else { return }
            sharedContext.updateStatusBarImage(image, isTemplate: false)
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
            return ContextMenuItem(title, handler: { [weak self] in self?.pick(id) }, image: themeImage(icon))
        }
        sharedContext.callStatusBarMenuItems = items.isEmpty ? nil : { items }
    }

    private func restoreStatusIcon() {
        if PlatformTray.isUsed { sharedContext.updateStatusBarImage(nil, isTemplate: false) }
        GroupCallScreenUIHooks.forceUpdateStatusBarIconByDockTile(sharedContext)
    }
}
