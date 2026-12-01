import AppKit
import HarnessCore
import TGUIKit
import Virtualization

final class SettingsDesktopItem: TableRowItem {
    static let thumb = NSMakeSize(208, 208 * CGFloat(HarnessPlugins.desktopHeight) / CGFloat(HarnessPlugins.desktopWidth))
    let machine: VZVirtualMachine?
    let title: TextViewLayout
    let subtitle: TextViewLayout
    let open: (NSView) -> Void
    private let id: AnyHashable

    init(_ size: NSSize, id: AnyHashable, machine: VZVirtualMachine?, open: @escaping (NSView) -> Void) {
        self.id = id
        self.machine = machine
        self.open = open
        self.title = TextViewLayout(L10n.directionalText(.initialize(string: machine == nil ? L10n.tr("desktopPreviewRow.the.agent.s.desktop.is.open") : L10n.tr("desktopPreviewRow.the.agent.s.desktop.live"), color: presentation.colors.text, font: .medium(14))), maximumNumberOfLines: 1, alignment: SettingsTheme.textAlignment) //TODOLANG
        self.subtitle = TextViewLayout(L10n.directionalText(.initialize(string: machine == nil ? L10n.tr("desktopPreviewRow.it.is.showing.in.its.own.window.click") : L10n.tr("desktopPreviewRow.watch.what.the.agent.does.on.its.own"), color: presentation.colors.grayText, font: .normal(11.5))), alignment: SettingsTheme.textAlignment) //TODOLANG
        super.init(size)
    }

    override var stableId: AnyHashable { id }

    override func makeSize(_ width: CGFloat = CGFloat.greatestFiniteMagnitude, oldWidth: CGFloat = 0) -> Bool {
        let result = super.makeSize(width, oldWidth: oldWidth)
        let available = width - SettingsTheme.inset(width) * 2 - SettingsTheme.padding * 2 - SettingsDesktopItem.thumb.width - 16 - 20
        title.measure(width: max(60, available))
        subtitle.measure(width: max(60, available))
        return result
    }

    override var height: CGFloat { SettingsDesktopItem.thumb.height + 24 }

    override var accessibilityLabel: String? { title.attributedString.string }

    override var accessibilityHelp: String? { subtitle.attributedString.string }

    override var accessibilityRole: NSAccessibility.Role? { .button }

    override func viewClass() -> AnyClass { SettingsDesktopView.self }
}

final class SettingsDesktopView: TableRowView {
    private let backdrop = View()
    let screen = View()
    private let glyph = ImageView(frame: NSMakeRect(0, 0, 30, 30))
    private let title = TextView()
    private let subtitle = TextView()
    private let chevron = ImageView(frame: NSMakeRect(0, 0, 8, 12))
    private var display: DesktopMachineView?
    private var pressed = false
    private let tile = SettingsPressTile()

    required init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        layer?.masksToBounds = false
        backdrop.layer?.cornerRadius = 10
        backdrop.layer?.masksToBounds = true
        addSubview(backdrop)
        screen.backgroundColor = .black
        screen.layer?.cornerRadius = 8
        screen.layer?.masksToBounds = true
        backdrop.addSubview(screen)
        glyph.contentGravity = .center
        screen.addSubview(glyph)
        title.userInteractionEnabled = false
        subtitle.userInteractionEnabled = false
        backdrop.addSubview(title)
        backdrop.addSubview(subtitle)
        chevron.contentGravity = .center
        backdrop.addSubview(chevron)
    }

    required init?(coder: NSCoder) { fatalError() }

    override var backdorColor: NSColor { presentation.colors.listBackground }

    override func hitTest(_ point: NSPoint) -> NSView? {
        return super.hitTest(point) == nil ? nil : self
    }

    override func set(item: TableRowItem, animated: Bool = false) {
        super.set(item: item, animated: animated)
        guard let item = item as? SettingsDesktopItem else { return }
        SettingsMotion.recolor(backdrop, presentation.colors.background, animated: false)
        title.update(item.title)
        subtitle.update(item.subtitle)
        let ink = NSImage.SymbolConfiguration(pointSize: 22, weight: .light).applying(.init(paletteColors: [NSColor.white.withAlphaComponent(0.5)]))
        glyph.image = NSImage(systemSymbolName: "display", accessibilityDescription: nil)?.withSymbolConfiguration(ink)?.raster
        let arrow = NSImage.SymbolConfiguration(pointSize: 11, weight: .semibold).applying(.init(paletteColors: [presentation.colors.grayIcon]))
        chevron.image = NSImage(systemSymbolName: SettingsTheme.isRTL ? "chevron.left" : "chevron.right", accessibilityDescription: nil)?.withSymbolConfiguration(arrow)?.raster
        attach()
        needsLayout = true
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        if window == nil {
            pressed = false
            tile.reset()
        }
        attach()
    }

    private func attach() {
        guard window != nil, let machine = (item as? SettingsDesktopItem)?.machine else {
            display?.release()
            display?.virtualMachine = nil
            display?.removeFromSuperview()
            display = nil
            return
        }
        if display == nil {
            let view = DesktopMachineView(frame: screen.bounds)
            view.passive = true
            view.automaticallyReconfiguresDisplay = false
            view.autoresizingMask = [.width, .height]
            screen.addSubview(view)
            display = view
        }
        if display?.virtualMachine !== machine {
            display?.virtualMachine = machine
        }
    }

    private func sink(_ event: NSEvent) {
        pressed = true
        tile.lost = { [weak self] in
            self?.pressed = false
            self?.tile.release(bloom: false)
        }
        tile.press(in: backdrop, below: screen, frame: backdrop.bounds, content: nil, at: backdrop.convert(event.locationInWindow, from: nil), ink: SettingsTheme.monochrome ? presentation.colors.text : presentation.colors.accent)
    }

    override func mouseDown(with event: NSEvent) {
        sink(event)
    }

    override func mouseDragged(with event: NSEvent) {
        guard pressed else { return }
        let point = backdrop.convert(event.locationInWindow, from: nil)
        if !backdrop.bounds.contains(point) {
            tile.release(bloom: false)
        } else if tile.isDown {
            tile.track(point)
        } else {
            sink(event)
        }
    }

    override func mouseUp(with event: NSEvent) {
        let inside = pressed && backdrop.bounds.contains(backdrop.convert(event.locationInWindow, from: nil))
        pressed = false
        tile.release(bloom: inside)
        if inside, let item = item as? SettingsDesktopItem {
            item.open(screen)
        }
    }

    override func layout() {
        super.layout()
        guard let item = item as? SettingsDesktopItem else { return }
        let thumb = SettingsDesktopItem.thumb
        backdrop.frame = NSMakeRect(SettingsTheme.inset(frame.width), 0, frame.width - SettingsTheme.inset(frame.width) * 2, frame.height)
        screen.frame = NSMakeRect(SettingsTheme.padding, 12, thumb.width, thumb.height)
        glyph.setFrameOrigin(NSMakePoint(floor((thumb.width - 30) / 2), floor((thumb.height - 30) / 2)))
        let left = screen.frame.maxX + 16
        let height = item.title.layoutSize.height + 4 + item.subtitle.layoutSize.height
        let top = floor((backdrop.frame.height - height) / 2)
        title.setFrameOrigin(NSMakePoint(left, top))
        subtitle.setFrameOrigin(NSMakePoint(left, top + item.title.layoutSize.height + 4))
        chevron.setFrameOrigin(NSMakePoint(backdrop.frame.width - SettingsTheme.padding - 8, floor((backdrop.frame.height - 12) / 2)))
    }
}
