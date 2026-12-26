import Foundation

public extension PlatformStatusMenuRow {
    static func window(show: String, hide: String, of application: PlatformApplication = Platform.current.application, isShown: @escaping () -> Bool, activate: @escaping () -> Void) -> Self {
        Self(isShown() ? hide : show) { isShown() ? application.hide() : activate() }
    }
}

public final class PlatformTray {
    public static var isUsed: Bool { Platform.current.application is DesktopApplication }
    private let menu: PlatformStatusItemMenu
    private let application: PlatformApplication
    private let title: String
    private let icon: PlatformStatusIcon
    private var currentIcon: PlatformStatusIcon { picture.map { PlatformStatusIcon(name: $0.path, isTemplate: false) } ?? icon }
    private let writer = DispatchQueue(label: "Telegram.tray", qos: .utility)
    private var requested: String?
    private var writing: DispatchWorkItem?
    private var picture: URL? {
        didSet {
            menu.item?.setIcon(currentIcon)
            if let oldValue, oldValue != picture { writer.async { try? FileManager.default.removeItem(at: oldValue) } }
        }
    }
    private let center: NotificationCenter
    private var isWanted = false
    private var observers: [NSObjectProtocol] = []

    public init(title: String, icon: PlatformStatusIcon, application: PlatformApplication = Platform.current.application, center: NotificationCenter = .default, _ make: @escaping () -> PlatformStatusMenu?) {
        self.title = title
        self.icon = icon
        self.application = application
        self.center = center
        menu = PlatformStatusItemMenu(slot: PlatformStatusItemSlot(make: application.makeStatusItem), make)
        observe(.didFinishLaunching) { $0.show($0.isWanted) }
        observe(.willTerminate) { tray in
            tray.show(false)
            tray.picture = nil
        }
        for event in [PlatformApplicationEvent.didHide, .didUnhide, .didChangeOcclusionState] { observe(event) { $0.refresh() } }
    }

    deinit {
        observers.forEach(center.removeObserver)
        if let picture { writer.async { try? FileManager.default.removeItem(at: picture) } }
    }

    public func show(_ shown: Bool) {
        isWanted = shown
        guard menu.show(shown && application.isRunning) else { return }
        menu.item?.setIcon(currentIcon)
        menu.item?.onActivate = { [application] in application.activate(ignoringOtherApps: true) }
        refresh()
    }

    public func refresh() {
        refreshTooltip()
        menu.refresh()
    }

    public func update(in folder: URL, sharing: Bool, png: @escaping () -> Data?) {
        let key = sharing ? "sharing" : application.dockBadgeLabel.flatMap(Int.init).map(String.init)
        guard requested != key else { return }
        requested = key
        writing?.cancel()
        refreshTooltip()
        guard let key else { return picture = nil }
        let next = folder.appendingPathComponent("tray-\(key)-\(UUID()).png")
        let work = DispatchWorkItem { [weak self] in
            let written = png().flatMap { try? $0.write(to: next, options: .atomic) } != nil
            DispatchQueue.main.async { [weak self] in
                guard let self, self.requested == key else {
                    if written { DispatchQueue.global(qos: .utility).async { try? FileManager.default.removeItem(at: next) } }
                    return
                }
                self.picture = written ? next : nil
            }
        }
        writing = work
        writer.async(execute: work)
    }

    public func refreshTooltip() {
        let badge = application.dockBadgeLabel ?? ""
        menu.item?.setTooltip(badge.isEmpty ? title : "\(title) (\(badge))")
    }

    private func observe(_ event: PlatformApplicationEvent, _ handler: @escaping (PlatformTray) -> Void) {
        observers.append(center.addObserver(forName: application.notification(event), object: nil, queue: nil) { [weak self] _ in
            if let self { handler(self) }
        })
    }
}
