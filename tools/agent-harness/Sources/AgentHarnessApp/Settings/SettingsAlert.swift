import AppKit
import TGUIKit

private final class SettingsAlertView: View {
    let title = TextView()
    let info = TextView()
    let accept = TextButton()
    let cancel = TextButton()

    required init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        title.userInteractionEnabled = false
        title.isSelectable = false
        info.userInteractionEnabled = false
        info.isSelectable = false
        addSubview(title)
        addSubview(info)
        addSubview(cancel)
        addSubview(accept)
    }

    required init?(coder: NSCoder) { fatalError() }

    override func layout() {
        super.layout()
        defer { SettingsTheme.mirrorSubviews(in: self) }
        title.setFrameOrigin(NSMakePoint(floor((frame.width - title.frame.width) / 2), SettingsAlertController.padding))
        info.setFrameOrigin(NSMakePoint(floor((frame.width - info.frame.width) / 2), title.frame.maxY + 6))
        let width = floor((frame.width - SettingsAlertController.padding * 2 - 10) / 2)
        let y = frame.height - SettingsAlertController.padding - SettingsAlertController.buttonHeight
        cancel.frame = NSMakeRect(SettingsAlertController.padding, y, width, SettingsAlertController.buttonHeight)
        accept.frame = NSMakeRect(cancel.frame.maxX + 10, y, width, SettingsAlertController.buttonHeight)
    }
}

final class SettingsAlertController: ModalViewController {
    static let padding: CGFloat = 20
    static let buttonHeight: CGFloat = 40

    private let titleLayout: TextViewLayout
    private let infoLayout: TextViewLayout?
    private let ok: String
    private let cancelTitle: String
    private let destructive: Bool
    private let accept: () -> Void
    private let dismissed: () -> Void
    private var answered = false

    init(title: String, text: String?, ok: String, cancel: String, destructive: Bool, accept: @escaping () -> Void, dismissed: @escaping () -> Void) {
        let width: CGFloat = 340
        titleLayout = TextViewLayout(L10n.directionalText(.initialize(string: title, color: presentation.colors.text, font: .medium(15))), alignment: .center)
        titleLayout.measure(width: width - SettingsAlertController.padding * 2)
        if let text, !text.isEmpty {
            let layout = TextViewLayout(L10n.directionalText(.initialize(string: text, color: presentation.colors.darkGrayText, font: .normal(13))), alignment: .center)
            layout.measure(width: width - SettingsAlertController.padding * 2)
            infoLayout = layout
        } else {
            infoLayout = nil
        }
        self.ok = ok
        self.cancelTitle = cancel
        self.destructive = destructive
        self.accept = accept
        self.dismissed = dismissed
        let height = SettingsAlertController.padding + titleLayout.layoutSize.height + (infoLayout.map { 6 + $0.layoutSize.height } ?? 0) + 22 + SettingsAlertController.buttonHeight + SettingsAlertController.padding
        super.init(frame: NSMakeRect(0, 0, width, ceil(height)))
        bar = .init(height: 0)
    }

    required init?(coder: NSCoder) { fatalError() }

    override func viewClass() -> AnyClass { SettingsAlertView.self }

    private var alertView: SettingsAlertView { view as! SettingsAlertView }

    override func viewDidLoad() {
        super.viewDidLoad()
        let view = alertView
        view.backgroundColor = presentation.colors.background
        view.title.update(titleLayout)
        view.info.update(infoLayout)
        view.info.isHidden = infoLayout == nil
        configure(view.accept, ok, tint: destructive ? presentation.colors.redUI : presentation.colors.accent)
        configure(view.cancel, cancelTitle, tint: nil)
        view.accept.set(handler: { [weak self] _ in self?.confirm() }, for: .Click)
        view.cancel.set(handler: { [weak self] _ in self?.close() }, for: .Click)
        view.setAccessibilityLabel(titleLayout.attributedString.string)
        view.needsLayout = true
        readyOnce()
    }

    override var shouldCloseAllTheSameModals: Bool { false }

    private func configure(_ button: TextButton, _ title: String, tint: NSColor?) {
        button.scaleOnClick = true
        button.disableActions()
        button.set(font: .medium(13), for: .Normal)
        button.set(text: title, for: .Normal)
        button._thatFit = true
        button.set(color: tint == nil ? presentation.colors.darkGrayText : destructive ? .white : SettingsTheme.onAccent, for: .Normal)
        button.set(background: .clear, for: .Normal)
        button.setGlassEffect(tintColor: tint, forceAppearance: presentation.colors.isDark ? .forceDark : .forceLight)
        button.layer?.masksToBounds = false
        button.setAccessibilityLabel(title)
    }

    private func confirm() {
        guard !answered else { return }
        answered = true
        close()
        MainActor.assumeIsolated {
            SettingsDust.veil(for: 0.4)
        }
        accept()
    }

    override func returnKeyAction() -> KeyHandlerResult {
        confirm()
        return .invoked
    }

    override func viewDidDisappear(_ animated: Bool) {
        super.viewDidDisappear(animated)
        if !answered {
            answered = true
            dismissed()
        }
    }
}

@MainActor
enum SettingsAlert {
    static func confirm(_ title: String, _ text: String? = nil, ok: String, cancel: String = L10n.tr("hUDLabView.cancel"), destructive: Bool = false, declined: @escaping () -> Void = {}, _ accept: @escaping () -> Void) { //TODOLANG
        NSApp.activate(ignoringOtherApps: true)
        let window = SettingsWindow.present()
        showModal(with: SettingsAlertController(title: title, text: text, ok: ok, cancel: cancel, destructive: destructive, accept: accept, dismissed: declined), for: window)
    }
}
