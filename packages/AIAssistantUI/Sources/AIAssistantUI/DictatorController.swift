import Cocoa
import Localization
import TGUIKit
import SwiftSignalKit
import TelegramCore
import TelegramContext
import TelegramTheme
import TelegramUtils
import InputDataUI
import GeneralRows
import AlertsUI
import LocalAgent

public enum DictatorReleaseLink {
    public static var open: ((any AccountContextProtocol, String) -> Void)?
}

public enum DictatorArtwork {
    private static let lock = NSLock()
    private static var cache: [String: CGImage] = [:]
    private static var lookup: (at: CFAbsoluteTime, url: URL?)?

    private static func installed() -> URL? {
        let now = CFAbsoluteTimeGetCurrent()
        lock.lock()
        if let lookup, now - lookup.at < 3 {
            lock.unlock()
            return lookup.url
        }
        lock.unlock()
        let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: DictatorInstall.bundleIdentifier)
        lock.lock()
        lookup = (now, url)
        lock.unlock()
        return url
    }

    public static func icon(size: CGFloat, flipped: Bool = false) -> CGImage? {
        let installed = installed()
        let key = "\(installed?.path ?? "bundled")|\(size)|\(flipped)"
        lock.lock()
        let cached = cache[key]
        lock.unlock()
        if let cached {
            return cached
        }
        guard let source = installed.map({ NSWorkspace.shared.icon(forFile: $0.path) }) ?? NSImage(named: "DictatorAppIcon") else {
            return AIAssistantArtwork.badge(size: size, cornerRadius: size / 4)
        }
        let composed = NSImage(size: NSMakeSize(size, size), flipped: false) { rect in
            let radius = size * 0.225
            NSBezierPath(roundedRect: rect, xRadius: radius, yRadius: radius).addClip()
            let grow = size * (1024.0 / 824.0 - 1) / 2
            source.draw(in: rect.insetBy(dx: -grow, dy: -grow), from: .zero, operation: .sourceOver, fraction: 1)
            return true
        }
        let image = composed.precomposed(flipVertical: flipped)
        lock.lock()
        if cache.count > 8 {
            cache.removeAll()
        }
        cache[key] = image
        lock.unlock()
        return image
    }
}

private let _id_header = InputDataIdentifier("_id_header")

private final class DictatorHeaderItem: GeneralRowItem {
    static let top: CGFloat = 20
    static let iconSide: CGFloat = 80
    let icon: CGImage?
    let textLayout: TextViewLayout
    let close: () -> Void

    init(_ initialSize: NSSize, stableId: AnyHashable, text: NSAttributedString, icon: CGImage?, close: @escaping () -> Void) {
        self.icon = icon
        self.textLayout = TextViewLayout(text, alignment: .center, alwaysStaticItems: true)
        self.close = close
        super.init(initialSize, stableId: stableId, viewType: .legacy)
    }

    override func makeSize(_ width: CGFloat, oldWidth: CGFloat) -> Bool {
        textLayout.measure(width: width - 40)
        return super.makeSize(width, oldWidth: oldWidth)
    }

    override var height: CGFloat {
        return DictatorHeaderItem.top + DictatorHeaderItem.iconSide + 12 + textLayout.layoutSize.height + 6
    }

    override func viewClass() -> AnyClass {
        return DictatorHeaderView.self
    }

    override var accessibilityLabel: String? {
        return textLayout.attributedString.string.replacingOccurrences(of: "\n", with: ", ")
    }
}

private final class DictatorHeaderView: TableRowView {
    private let iconView = ImageView()
    private let textView = TextView()
    private let closeButton = ImageButton()

    required init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        iconView.setFrameSize(NSMakeSize(DictatorHeaderItem.iconSide, DictatorHeaderItem.iconSide))
        iconView.isAccessibilityDecorative = true
        textView.userInteractionEnabled = false
        textView.isSelectable = false
        closeButton.autohighlight = false
        closeButton.scaleOnClick = true
        closeButton.setAccessibilityLabel(strings().dictatorControllerClose)
        addSubview(iconView)
        addSubview(textView)
        addSubview(closeButton)
    }

    required convenience init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override var backdorColor: NSColor {
        return theme.colors.listBackground
    }

    override func set(item: TableRowItem, animated: Bool = false) {
        super.set(item: item, animated: animated)
        guard let item = item as? DictatorHeaderItem else {
            return
        }
        iconView.image = item.icon
        textView.update(item.textLayout)
        if let image = NSImage(named: "Icon_Pip_Close")?.precomposed(theme.colors.text) {
            closeButton.set(image: image, for: .Normal)
        }
        closeButton.setGlassEffect(size: NSMakeSize(36, 36), forceAppearance: theme.colors.listBackground.lightness < 0.5 ? .forceDark : .forceLight)
        closeButton.sizeToFit(.zero, NSMakeSize(36, 36), thatFit: true)
        closeButton.layer?.masksToBounds = false
        closeButton.removeAllHandlers()
        closeButton.set(handler: { [weak item] _ in
            item?.close()
        }, for: .Click)
        needsLayout = true
    }

    override func layout() {
        super.layout()
        iconView.centerX(y: DictatorHeaderItem.top)
        textView.centerX(y: iconView.frame.maxY + 12)
        closeButton.setFrameOrigin(NSMakePoint(10, 10))
    }
}
private let _id_install = InputDataIdentifier("_id_install")
private let _id_open = InputDataIdentifier("_id_open")
private let _id_check = InputDataIdentifier("_id_check")
private let _id_update = InputDataIdentifier("_id_update")
private let _id_location = InputDataIdentifier("_id_location")
private let _id_data = InputDataIdentifier("_id_data")
private let _id_uninstall = InputDataIdentifier("_id_uninstall")

private final class Arguments {
    let context: any AccountContextProtocol
    let install: () -> Void
    let open: () -> Void
    let check: () -> Void
    let update: (DictatorRelease) -> Void
    let reveal: (URL) -> Void
    let uninstall: () -> Void
    let close: () -> Void

    init(context: any AccountContextProtocol, install: @escaping () -> Void, open: @escaping () -> Void, check: @escaping () -> Void, update: @escaping (DictatorRelease) -> Void, reveal: @escaping (URL) -> Void, uninstall: @escaping () -> Void, close: @escaping () -> Void) {
        self.context = context
        self.close = close
        self.install = install
        self.open = open
        self.check = check
        self.update = update
        self.reveal = reveal
        self.uninstall = uninstall
    }
}

private struct State: Equatable {
    var installer: DictatorInstallerState
    var enabled = false
    var connection: String?
}

private func taskText(_ task: DictatorTask) -> String? {
    switch task {
    case .idle:
        return nil
    case .checking:
        return strings().dictatorControllerChecking
    case let .downloading(percent):
        return strings().dictatorControllerDownloading("\(percent)%")
    case .installing:
        return strings().dictatorControllerInstalling
    case .quitting:
        return strings().dictatorControllerQuittingDictator
    case .removing:
        return strings().dictatorControllerMovingToTheTrash
    }
}

private func noticeText(_ notice: DictatorNotice?) -> (String, NSColor)? {
    guard let notice else {
        return nil
    }
    switch notice {
    case .upToDate:
        return (strings().dictatorControllerDictatorIsUpToDate, theme.colors.listGrayText)
    case let .available(release):
        let text = DictatorInstaller.managesApp ? strings().dictatorControllerUpdateAvailableInfo(release.title) : strings().dictatorControllerUpdateAvailableReleaseInfo(release.title)
        return (text, theme.colors.listGrayText)
    case .local:
        return (strings().dictatorControllerLocalBuildInfo, theme.colors.listGrayText)
    case let .installed(title):
        return (strings().dictatorControllerDictatorIsInstalled(title), theme.colors.listGrayText)
    case let .updated(title):
        return (strings().dictatorControllerDictatorWasUpdatedTo(title), theme.colors.listGrayText)
    case .uninstalled:
        return (strings().dictatorControllerDictatorWasMovedToTheTrash, theme.colors.listGrayText)
    case let .failed(message):
        return (message, theme.colors.redUI)
    }
}

private func displayPath(_ url: URL) -> String {
    let home = FileManager.default.homeDirectoryForCurrentUser.path
    let path = url.path
    return path.hasPrefix(home + "/") ? "~" + path.dropFirst(home.count) : path
}

private func sizeText(_ length: Int64) -> String? {
    guard length > 0 else {
        return nil
    }
    return ByteCountFormatter.string(fromByteCount: length, countStyle: .file)
}

private func entries(_ state: State, arguments: Arguments) -> [InputDataEntry] {
    var entries: [InputDataEntry] = []
    var sectionId: Int32 = 0
    var index: Int32 = 0

    entries.append(.sectionId(sectionId, type: .customModern(0)))
    sectionId += 1

    let app = state.installer.app
    let task = state.installer.task
    let busy = task != .idle
    var lines: [(String, NSColor)] = []
    if let app {
        lines.append((strings().dictatorControllerVersion(app.versionText), theme.colors.listGrayText))
        var status = app.running ? strings().dictatorControllerRunning : strings().dictatorControllerNotRunning
        if app.running, state.enabled, let connection = state.connection {
            status += " · \(connection)"
        }
        lines.append((status, app.running ? theme.colors.accent : theme.colors.listGrayText))
    } else {
        lines.append((strings().dictatorControllerDescription, theme.colors.listGrayText))
    }
    entries.append(.custom(sectionId: sectionId, index: index, value: .none, identifier: _id_header, equatable: InputDataEquatable([app?.url.path] + lines.map { Optional($0.0) }), comparable: nil, item: { initialSize, stableId in
        let text = NSMutableAttributedString()
        text.append(.initialize(string: strings().dictatorControllerDictator, color: theme.colors.text, font: .medium(.header)))
        for line in lines {
            let start = text.length
            text.append(.initialize(string: "\n" + line.0, color: line.1, font: .normal(.text)))
            let paragraph = NSMutableParagraphStyle()
            paragraph.alignment = .center
            paragraph.paragraphSpacingBefore = 3
            text.addAttribute(.paragraphStyle, value: paragraph, range: NSMakeRange(start + 1, text.length - start - 1))
        }
        return DictatorHeaderItem(initialSize, stableId: stableId, text: text, icon: DictatorArtwork.icon(size: DictatorHeaderItem.iconSide), close: arguments.close)
    }))
    index += 1

    entries.append(.sectionId(sectionId, type: .normal))
    sectionId += 1

    let managesApp = DictatorInstaller.managesApp

    guard let app else {
        let status = taskText(task)
        let title = managesApp ? strings().dictatorControllerInstallDictator : strings().dictatorControllerDownloadDictator
        entries.append(.general(sectionId: sectionId, index: index, value: .none, error: nil, identifier: _id_install, data: .init(name: title, color: theme.colors.accent, type: status.map { .context($0) } ?? .none, viewType: .singleItem, enabled: !busy, action: arguments.install)))
        index += 1
        let notice = noticeText(state.installer.notice)
        let footer = notice?.0 ?? (managesApp ? strings().dictatorControllerInstallInfo : strings().dictatorControllerDownloadInfo)
        entries.append(.desc(sectionId: sectionId, index: index, text: .plain(footer), data: .init(color: notice?.1 ?? theme.colors.listGrayText, viewType: .textBottomItem)))
        index += 1
        entries.append(.sectionId(sectionId, type: .normal))
        sectionId += 1
        return entries
    }

    var actions: [(InputDataIdentifier, String, NSColor, GeneralInteractedType, () -> Void)] = []
    actions.append((_id_open, strings().dictatorControllerOpenDictator, theme.colors.accent, .none, arguments.open))
    if case let .available(release) = state.installer.notice, !busy {
        actions.append((_id_update, strings().dictatorControllerUpdateTo(release.title), theme.colors.accent, sizeText(release.length).map { .context($0) } ?? .none, { arguments.update(release) }))
    }
    var checking: GeneralInteractedType = .none
    if let text = taskText(task) {
        checking = .context(text)
    } else if let notice = state.installer.notice {
        switch notice {
        case .upToDate, .local, .updated:
            checking = .context(strings().dictatorControllerUpToDate)
        case .available:
            checking = .context(strings().dictatorControllerUpdateAvailable)
        default:
            break
        }
    }
    actions.append((_id_check, strings().dictatorControllerCheckForUpdates, theme.colors.text, checking, arguments.check))
    for (offset, action) in actions.enumerated() {
        let viewType = bestGeneralViewType(actions, for: offset)
        entries.append(.general(sectionId: sectionId, index: index, value: .none, error: nil, identifier: action.0, data: .init(name: action.1, color: action.2, type: action.3, viewType: viewType, enabled: !busy || action.0 == _id_open, action: action.4)))
        index += 1
    }
    if let notice = noticeText(state.installer.notice) {
        entries.append(.desc(sectionId: sectionId, index: index, text: .plain(notice.0), data: .init(color: notice.1, viewType: .textBottomItem)))
        index += 1
    }

    entries.append(.sectionId(sectionId, type: .normal))
    sectionId += 1

    entries.append(.desc(sectionId: sectionId, index: index, text: .plain(strings().dictatorControllerOnThisMac), data: .init(color: theme.colors.listGrayText, viewType: .textTopItem)))
    index += 1
    entries.append(.general(sectionId: sectionId, index: index, value: .none, error: nil, identifier: _id_location, data: .init(name: strings().dictatorControllerApp, color: theme.colors.text, type: .nextContext(displayPath(app.url)), viewType: managesApp ? .firstItem : .singleItem, action: { arguments.reveal(app.url) })))
    index += 1
    guard managesApp else {
        entries.append(.desc(sectionId: sectionId, index: index, text: .plain(strings().dictatorControllerRemoveInfo), data: .init(color: theme.colors.listGrayText, viewType: .textBottomItem)))
        index += 1
        entries.append(.sectionId(sectionId, type: .normal))
        sectionId += 1
        return entries
    }
    let dataFolder = LocalAgentPermissions.defaultURL.deletingLastPathComponent()
    entries.append(.general(sectionId: sectionId, index: index, value: .none, error: nil, identifier: _id_data, data: .init(name: strings().dictatorControllerDataAndVM, color: theme.colors.text, type: .nextContext(displayPath(dataFolder)), viewType: .lastItem, action: { arguments.reveal(dataFolder) })))
    index += 1

    entries.append(.sectionId(sectionId, type: .normal))
    sectionId += 1

    entries.append(.general(sectionId: sectionId, index: index, value: .none, error: nil, identifier: _id_uninstall, data: .init(name: strings().dictatorControllerUninstallDictator, color: theme.colors.redUI, type: .none, viewType: .singleItem, enabled: !busy, action: arguments.uninstall)))
    index += 1
    entries.append(.desc(sectionId: sectionId, index: index, text: .plain(strings().dictatorControllerUninstallInfo), data: .init(color: theme.colors.listGrayText, viewType: .textBottomItem)))
    index += 1

    entries.append(.sectionId(sectionId, type: .normal))
    sectionId += 1

    return entries
}

public func DictatorController(context: any AccountContextProtocol, close: @escaping () -> Void = {}) -> InputDataController {
    let actionsDisposable = DisposableSet()
    let installer = DictatorInstaller.shared
    installer.refresh()
    if case .available = installer.value.notice {
    } else if installer.value.task == .idle {
        installer.clearNotice()
    }
    let service = AIAssistantService.shared

    let initialState = State(installer: installer.value)
    let statePromise = ValuePromise(initialState, ignoreRepeated: true)
    let stateValue = Atomic(value: initialState)
    let updateState: ((State) -> State) -> Void = { f in
        statePromise.set(stateValue.modify(f))
    }

    var getController: (() -> ViewController?)? = nil
    var window: Window {
        return bestWindow(context, getController?())
    }

    let openRelease: (String) -> Void = { link in
        close()
        DictatorReleaseLink.open?(context, link)
    }

    let arguments = Arguments(context: context, install: {
        installer.install(account: context.account, openRelease: openRelease)
    }, open: {
        installer.open()
    }, check: {
        installer.checkForUpdates(account: context.account)
    }, update: { release in
        installer.update(to: release, account: context.account, openRelease: openRelease)
    }, reveal: { url in
        if FileManager.default.fileExists(atPath: url.path) {
            NSWorkspace.shared.activateFileViewerSelecting([url])
        }
    }, uninstall: {
        verifyAlert(for: window, header: strings().dictatorControllerUninstallConfirmationTitle, information: strings().dictatorControllerUninstallConfirmationInfo, ok: strings().dictatorControllerUninstall, successHandler: { _ in
            installer.uninstall()
        })
    }, close: close)

    actionsDisposable.add((installer.state |> deliverOnMainQueue).start(next: { value in
        updateState { current in
            var current = current
            current.installer = value
            return current
        }
    }))
    actionsDisposable.add((combineLatest(service.enabled, service.connection) |> deliverOnMainQueue).start(next: { enabled, connection in
        updateState { current in
            var current = current
            current.enabled = enabled
            current.connection = connection.settingsText
            return current
        }
    }))

    let signal = statePromise.get() |> deliverOnPrepareQueue |> map { state in
        return InputDataSignalValue(entries: entries(state, arguments: arguments))
    }

    let controller = InputDataController(dataSignal: signal, title: "")
    AIAssistantProtectedScreens.protect(controller)
    getController = { [weak controller] in
        return controller
    }
    controller.onDeinit = {
        actionsDisposable.dispose()
    }
    return controller
}

public func DictatorModalController(context: any AccountContextProtocol) -> InputDataModalController {
    var close: (() -> Void)? = nil
    let controller = DictatorController(context: context, close: {
        close?()
    })
    let modalController = InputDataModalController(controller, modalInteractions: nil)
    close = { [weak modalController] in
        modalController?.modal?.close()
    }
    return modalController
}
