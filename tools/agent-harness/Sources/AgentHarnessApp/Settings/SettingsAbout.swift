import AppKit
import TGUIKit

struct DictatorBuildInfo: Equatable {
    let version: String
    let build: String
    let commit: String?
    let built: Date?
    let configuration: String?

    init(version: String, build: String, commit: String?, built: Date?, configuration: String?) {
        self.version = version
        self.build = build
        self.commit = commit
        self.built = built
        self.configuration = configuration
    }

    init(info: [String: Any]) {
        func text(_ key: String) -> String? {
            guard let value = info[key] as? String else { return nil }
            let trimmed = value.trimmingCharacters(in: .whitespacesAndNewlines)
            return trimmed.isEmpty || trimmed == "unknown" ? nil : trimmed
        }
        version = text("CFBundleShortVersionString") ?? "1.0"
        build = text("CFBundleVersion") ?? "1"
        commit = text("DictatorCommit")
        built = text("DictatorBuilt").flatMap { ISO8601DateFormatter().date(from: $0) }
        configuration = text("DictatorConfiguration")
    }

    static var current: DictatorBuildInfo {
        DictatorBuildInfo(info: Bundle.main.infoDictionary ?? [:])
    }

    var isLocal: Bool {
        return (Int(build) ?? 0) <= 1
    }

    var isDebug: Bool {
        return configuration?.lowercased() == "debug"
    }

    var changed: Bool {
        return commit?.hasSuffix("+") == true
    }

    var shortCommit: String? {
        return commit.map { $0.hasSuffix("+") ? String($0.dropLast()) : $0 }
    }

    var versionText: String {
        return isLocal ? L10n.tr("settingsAbout.version.local.build", L10n.argument(version)) : L10n.tr("settingsAbout.version", L10n.argument(version), L10n.argument(build)) //TODOLANG
    }

    func details(now: Date = Date()) -> [String] {
        var lines: [String] = []
        if let shortCommit {
            var line = L10n.tr("settingsAbout.commit", L10n.argument(shortCommit)) //TODOLANG
            if changed {
                line += L10n.tr("settingsAbout.with.local.changes") //TODOLANG
            }
            if isDebug {
                line += L10n.tr("settingsAbout.debug") //TODOLANG
            }
            lines.append(line)
        } else if isDebug {
            lines.append(L10n.tr("settingsAbout.debug.build")) //TODOLANG
        }
        if let built {
            lines.append(L10n.tr("settingsAbout.built", L10n.argument(DictatorBuildInfo.dateText(built, now: now)))) //TODOLANG
        }
        return lines
    }

    var copyText: String {
        var parts = ["Dictator \(version) (\(build))"]
        if let commit {
            parts.append(L10n.tr("settingsAbout.copy.commit", commit))
        }
        if let configuration {
            parts.append(configuration)
        }
        if let built {
            parts.append(L10n.tr("settingsAbout.copy.built", ISO8601DateFormatter().string(from: built)))
        }
        let system = ProcessInfo.processInfo.operatingSystemVersion
        parts.append("macOS \(system.majorVersion).\(system.minorVersion).\(system.patchVersion)")
        return parts.joined(separator: ", ")
    }

    static func dateText(_ date: Date, now: Date = Date()) -> String {
        let formatter = DateFormatter()
        formatter.locale = L10n.formatLocale()
        formatter.dateStyle = .medium
        formatter.timeStyle = .short
        formatter.doesRelativeDateFormatting = Calendar.current.isDate(date, inSameDayAs: now) || Calendar.current.isDate(date, inSameDayAs: now.addingTimeInterval(-86400))
        return formatter.string(from: date)
    }
}

private final class SettingsAboutView: View {
    let icon = CALayer()
    let name = TextView()
    let version = TextView()
    let details = TextView()
    let copy = TextButton()
    let close = ImageButton()

    required init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        icon.contentsGravity = .resizeAspect
        layer?.addSublayer(icon)
        for text in [name, version, details] {
            text.userInteractionEnabled = false
            text.isSelectable = false
            addSubview(text)
        }
        addSubview(copy)
        addSubview(close)
    }

    required init?(coder: NSCoder) { fatalError() }

    override func layout() {
        super.layout()
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        icon.frame = NSMakeRect(floor((frame.width - SettingsAboutController.iconSide) / 2), SettingsAboutController.top, SettingsAboutController.iconSide, SettingsAboutController.iconSide)
        CATransaction.commit()
        name.setFrameOrigin(NSMakePoint(floor((frame.width - name.frame.width) / 2), icon.frame.maxY + 14))
        version.setFrameOrigin(NSMakePoint(floor((frame.width - version.frame.width) / 2), name.frame.maxY + 4))
        details.setFrameOrigin(NSMakePoint(floor((frame.width - details.frame.width) / 2), version.frame.maxY + 8))
        let below = details.isHidden ? version.frame.maxY : details.frame.maxY
        copy.setFrameOrigin(NSMakePoint(floor((frame.width - copy.frame.width) / 2), below + 18))
        close.setFrameOrigin(NSMakePoint(10, 10))
    }
}

final class SettingsAboutController: ModalViewController {
    static let width: CGFloat = 320
    static let iconSide: CGFloat = 96
    static let top: CGFloat = 34
    static let buttonHeight: CGFloat = 30
    static let bottom: CGFloat = 24

    let info: DictatorBuildInfo
    private let nameLayout: TextViewLayout
    private let versionLayout: TextViewLayout
    private let detailsLayout: TextViewLayout?
    private var restore: DispatchWorkItem?

    init(info: DictatorBuildInfo = .current, now: Date = Date()) {
        self.info = info
        let inner = SettingsAboutController.width - 40
        nameLayout = TextViewLayout(L10n.directionalText(.initialize(string: "Dictator", color: presentation.colors.text, font: .bold(20))), maximumNumberOfLines: 1, alignment: .center) //TODOLANG
        nameLayout.measure(width: inner)
        versionLayout = TextViewLayout(L10n.directionalText(.initialize(string: info.versionText, color: presentation.colors.darkGrayText, font: .normal(13))), maximumNumberOfLines: 1, alignment: .center)
        versionLayout.measure(width: inner)
        let lines = info.details(now: now)
        if lines.isEmpty {
            detailsLayout = nil
        } else {
            let layout = TextViewLayout(L10n.directionalText(.initialize(string: lines.joined(separator: "\n"), color: presentation.colors.grayText, font: .normal(12))), alignment: .center)
            layout.measure(width: inner)
            detailsLayout = layout
        }
        let text = 14 + nameLayout.layoutSize.height + 4 + versionLayout.layoutSize.height + (detailsLayout.map { 8 + $0.layoutSize.height } ?? 0)
        let height = SettingsAboutController.top + SettingsAboutController.iconSide + text + 18 + SettingsAboutController.buttonHeight + SettingsAboutController.bottom
        super.init(frame: NSMakeRect(0, 0, SettingsAboutController.width, ceil(height)))
        bar = .init(height: 0)
    }

    required init?(coder: NSCoder) { fatalError() }

    override func viewClass() -> AnyClass { SettingsAboutView.self }

    private var aboutView: SettingsAboutView { view as! SettingsAboutView }

    override var containerBackground: NSColor {
        return presentation.colors.listBackground
    }

    override var shouldCloseAllTheSameModals: Bool { true }

    override func viewDidLoad() {
        super.viewDidLoad()
        let view = aboutView
        view.backgroundColor = presentation.colors.listBackground
        view.icon.contents = SettingsTheme.appIcon
        view.name.update(nameLayout)
        view.version.update(versionLayout)
        view.details.update(detailsLayout)
        view.details.isHidden = detailsLayout == nil
        setCopyTitle(L10n.tr("settingsAbout.copy.version.info")) //TODOLANG
        let close = view.close
        close.autohighlight = false
        close.scaleOnClick = true
        close.disableActions()
        close.set(image: NSImage(named: "Icon_Pip_Close")!.precomposed(presentation.colors.text), for: .Normal)
        close.setGlassEffect(size: NSMakeSize(36, 36), forceAppearance: presentation.colors.listBackground.lightness < 0.5 ? .forceDark : .forceLight)
        _ = close.sizeToFit(.zero, NSMakeSize(36, 36), thatFit: true)
        close.layer?.masksToBounds = false
        close.setAccessibilityLabel(L10n.tr("settingsAbout.close")) //TODOLANG
        close.set(handler: { [weak self] _ in self?.close() }, for: .Click)
        view.copy.set(handler: { [weak self] _ in self?.copyInfo() }, for: .Click)
        view.setAccessibilityLabel(([nameLayout, versionLayout] + (detailsLayout.map { [$0] } ?? [])).map { $0.attributedString.string }.joined(separator: ", "))
        view.needsLayout = true
        readyOnce()
    }

    private func setCopyTitle(_ title: String) {
        let button = aboutView.copy
        button.scaleOnClick = true
        button.disableActions()
        button.set(font: .medium(12.5), for: .Normal)
        button.set(text: title, for: .Normal)
        button.set(color: presentation.colors.accent, for: .Normal)
        button.set(background: .clear, for: .Normal)
        button.setGlassEffect(tintColor: nil, forceAppearance: presentation.colors.isDark ? .forceDark : .forceLight)
        button.layer?.masksToBounds = false
        button.setAccessibilityLabel(title)
        _ = button.sizeToFit(NSMakeSize(32, 0))
        button.setFrameSize(NSMakeSize(button.frame.width, SettingsAboutController.buttonHeight))
        aboutView.needsLayout = true
    }

    private func copyInfo() {
        let pasteboard = NSPasteboard.general
        pasteboard.clearContents()
        pasteboard.setString(info.copyText, forType: .string)
        setCopyTitle(L10n.tr("dictationHUD.copied")) //TODOLANG
        restore?.cancel()
        let work = DispatchWorkItem { [weak self] in
            self?.setCopyTitle(L10n.tr("settingsAbout.copy.version.info")) //TODOLANG
        }
        restore = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.4, execute: work)
    }

    override func returnKeyAction() -> KeyHandlerResult {
        close()
        return .invoked
    }

    override func viewDidDisappear(_ animated: Bool) {
        super.viewDidDisappear(animated)
        restore?.cancel()
        restore = nil
    }
}

@MainActor
enum SettingsAbout {
    static func show() {
        NSApp.activate(ignoringOtherApps: true)
        showModal(with: SettingsAboutController(), for: SettingsWindow.present())
    }
}
