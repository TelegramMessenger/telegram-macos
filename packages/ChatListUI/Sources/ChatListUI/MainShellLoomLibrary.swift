import AppKit
import InputDataUI
import Localization
import LoomCore
import LoomTelegram
import LoomUI
import SwiftSignalKit
import TelegramContext
import TelegramTheme
import TGUIKit

public struct MainConnectingStatus: Equatable {
    public let text: String
    public let progress: Bool

    public init(text: String, progress: Bool) {
        self.text = text
        self.progress = progress
    }
}

public enum MainUpdatePhase: String {
    case unavailable
    case ready
    case critical
    case installing
}

public struct MainUpdateContext {
    let status: Signal<MainUpdatePhase, NoError>
    let install: () -> Void
    let agesUpdate: Bool

    public init(status: Signal<MainUpdatePhase, NoError>, install: @escaping () -> Void, agesUpdate: Bool = true) {
        self.status = status
        self.install = install
        self.agesUpdate = agesUpdate
    }
}

final class MainUpdateCaption {
    let registry = LoomHostText(limit: 2, keepsTextForRegistration: true)
    var capsuleWidth: CGFloat = 40
    private var age = 0
    private var latest: (MainUpdatePhase, TelegramPresentationTheme, Bool)?
    var push: ((Value) -> Void)?

    func publish(_ phase: MainUpdatePhase, theme: TelegramPresentationTheme, agesUpdate: Bool) {
        latest = (phase, theme, agesUpdate)
        push?(MainShellLoomLibrary.updateRecord(phase, theme: theme, agesUpdate: agesUpdate,
                                               maximumWidth: max(280, capsuleWidth), registry: registry))
    }

    func updateAge(_ value: Int, visible: Bool, critical: Bool) {
        guard value != age else { return }
        age = value
        guard age > 0, visible, !critical, let (phase, theme, agesUpdate) = latest,
              agesUpdate, phase == .ready || phase == .installing else { return }
        publish(phase, theme: theme, agesUpdate: agesUpdate)
    }
}

public enum MainShellLoomLibrary {
    public static func shellCornerRadius(compact: Bool) -> CGFloat {
        if compact {
            return 0
        }
        if #available(macOS 26.0, *) {
            return 20
        }
        return 8
    }

    static let collapsedSide: CGFloat = 40
    static let shadowInset: CGFloat = 20
    static let chromeWidth: CGFloat = 340

    static func connectingRecord(_ status: MainConnectingStatus?, measureWidth: Bool, palette: LoomTheme?, titleRegistry: LoomHostText) -> Value {
        guard let status else {
            titleRegistry.unregister("status")
            return .record(["visible": .bool(false), "text": .string(""), "progress": .bool(false), "width": .int(40)])
        }
        var fields: [String: Value] = ["visible": .bool(true), "text": .string(status.text), "progress": .bool(status.progress), "width": .double(collapsedSide)]
        guard measureWidth, let palette else { return .record(fields) }
        let attributed = NSAttributedString.initialize(string: status.text, color: theme.colors.text, font: .medium(.text))
        let title = TextSystem.shapeAttributedText(attributed, maxWidth: 200, alignment: .natural)
        fields["width"] = .double(52 + (title?.size.width ?? 0))
        guard let title else {
            titleRegistry.unregister("status")
            return .record(fields)
        }
        let generation = titleRegistry.register("status", title.withPaletteIdentity(palette.identity))
        fields["textHeight"] = .double(title.size.height)
        fields["textSpans"] = LoomHostText.spans(id: "status", generation: generation, text: status.text)
        return .record(fields)
    }

    static func updateRecord(_ phase: MainUpdatePhase, theme: TelegramPresentationTheme, agesUpdate: Bool = true,
                             title: String = L.update.updateTelegram, maximumWidth: CGFloat = 280, registry: LoomHostText? = nil) -> Value {
        func foreground(_ tint: NSColor) -> Value {
            .string(tint.lightness > 0.8 ? "#000000" : "#ffffff")
        }
        var fields: [String: Value] = [
            "phase": .string(phase.rawValue),
            "agesUpdate": .bool(agesUpdate),
            "commonForeground": foreground(theme.colors.accent),
            "importantForeground": foreground(theme.colors.greenUI),
            "criticalForeground": foreground(theme.colors.redUI),
        ]
        switch phase {
        case .ready, .critical:
            let font = NSFont.medium(.title)
            let whiteText = NSAttributedString.initialize(string: title, color: .white, font: font)
            let white = TextSystem.shapeAttributedText(whiteText, maxWidth: maximumWidth, alignment: .natural, lineLimit: 1)
            fields["width"] = .double((white?.size.width ?? 0) + collapsedSide)
            if let registry {
                fields["titleHeight"] = .double(Double(white?.size.height ?? 0))
                if let white {
                    let blackText = NSAttributedString.initialize(string: title, color: .black, font: font)
                    let black = TextSystem.shapeAttributedText(blackText, maxWidth: maximumWidth, alignment: .natural, lineLimit: 1)
                    fields["whiteTitle"] = registerTitle(white, id: "white", registry: registry)
                    if let black {
                        fields["blackTitle"] = registerTitle(black, id: "black", registry: registry)
                    }
                } else {
                    registry.unregister("white")
                    registry.unregister("black")
                }
            }
        case .unavailable:
            registry?.unregister("white")
            registry?.unregister("black")
            fields["width"] = .double(collapsedSide)
        case .installing:
            fields["width"] = .double(60)
        }
        return .record(fields)
    }

    private static func registerTitle(_ layout: LoomHostTextLayout, id: String, registry: LoomHostText) -> Value {
        let generation = registry.register(id, layout.withFixedColors())
        return LoomHostText.spans(id: id, generation: generation, text: layout.string as String)
    }

    static func make(update: MainUpdateContext, caption: MainUpdateCaption? = nil) -> LoomLibraries {
        let libraries = LoomLibraries([LoomTelegramLibraries.mainShell, LoomStandardLibrary.time])
        libraries.implementSource("mainShell.update") { _, _, push in
            caption?.push = push
            let disposable = (combineLatest(update.status, appearanceSignal) |> deliverOnMainQueue).start(next: { phase, appearance in
                if let caption {
                    caption.publish(phase, theme: appearance.presentation, agesUpdate: update.agesUpdate)
                } else {
                    push(updateRecord(phase, theme: appearance.presentation, agesUpdate: update.agesUpdate))
                }
            })
            return {
                disposable.dispose()
                caption?.push = nil
            }
        }
        libraries.implementAction("mainShell.install") { _, _ in
            update.install()
        }
        return libraries
    }

    static func make(connecting: Signal<Value, NoError>) -> LoomLibraries {
        let libraries = LoomLibraries([LoomTelegramLibraries.mainShell])
        libraries.implementSource("mainShell.connecting") { _, _, update in
            let disposable = (connecting |> deliverOnMainQueue).start(next: update)
            return { disposable.dispose() }
        }
        return libraries
    }
}

public final class MainConnectingStatusChrome: NSView {
    public static let pillHeight = MainShellLoomLibrary.collapsedSide

    private static let source = LoomScreenSource.bundled(id: "main.connecting", bundle: .module)

    private let environment: LoomUIEnvironment
    private weak var context: (any AccountContextProtocol)?
    private var screen: LoomEmbeddedScreen?
    private var record: ValuePromise<Value>?
    private let titleRegistry = LoomHostText(limit: 1, keepsTextForRegistration: true)
    private let appearanceDisposable = MetaDisposable()
    private var status: MainConnectingStatus?
    private var measuringExpandedWidth = false
    public private(set) var isShowingStatus = false

    init?(context: (any AccountContextProtocol)?, environment: LoomUIEnvironment, initial: MainConnectingStatus?) {
        guard (try? Self.source.bundledDocument()) != nil else { return nil }
        self.environment = environment
        self.context = context
        self.status = initial
        self.isShowingStatus = initial != nil
        super.init(frame: NSMakeRect(0, 0, MainShellLoomLibrary.chromeWidth, MainShellLoomLibrary.collapsedSide + MainShellLoomLibrary.shadowInset * 2))
        isHidden = initial == nil
        if initial != nil || environment.resolver.directory != nil {
            mount(with: currentRecord(palette: nil))
        }
    }

    required init?(coder: NSCoder) { nil }

    public override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        if window != nil, screen == nil {
            mount(with: currentRecord(palette: nil))
        }
    }

    deinit {
        appearanceDisposable.dispose()
    }

    private func currentRecord(palette: LoomTheme?) -> Value {
        MainShellLoomLibrary.connectingRecord(status, measureWidth: measuringExpandedWidth, palette: palette, titleRegistry: titleRegistry)
    }

    public func update(status: MainConnectingStatus?) {
        guard self.status != status else { return }
        self.status = status
        isShowingStatus = status != nil
        let next = currentRecord(palette: screen?.view.theme)
        if let record {
            record.set(next)
        } else if status != nil {
            mount(with: next)
        }
        isHidden = status == nil || screen == nil
    }

    private func mount(with initial: Value) {
        let record = ValuePromise(initial, ignoreRepeated: true)
        guard let screen = LoomEmbeddedScreen(Self.source, environment: environment, account: context, frame: bounds,
                                               state: ["status": initial], libraries: MainShellLoomLibrary.make(connecting: record.get()),
                                               hostTextRegistry: titleRegistry) else { return }
        self.record = record
        self.screen = screen
        screen.view.autoresizingMask = [.width, .height]
        addSubview(screen.view)
        screen.onEvent = { [weak self] event, args in
            guard event == "connectingWidth", case let .bool(expanded)? = args.first else { return }
            self?.setMeasuringExpandedWidth(expanded)
        }
        appearanceDisposable.set((appearanceSignal |> deliverOnMainQueue).start(next: { [weak self, weak screen] _ in
            guard let self, let screen, self.measuringExpandedWidth, self.status != nil else { return }
            record.set(self.currentRecord(palette: screen.view.theme))
            screen.view.updateNow()
        }))
    }

    private func setMeasuringExpandedWidth(_ expanded: Bool) {
        guard status != nil, measuringExpandedWidth != expanded else { return }
        measuringExpandedWidth = expanded
        record?.set(currentRecord(palette: screen?.view.theme))
    }

    public var isRendered: Bool {
        guard let view = screen?.view else { return !isShowingStatus }
        return view.renderPasses > 0 && !view.hasPendingUpdate
    }

    public var pillMinY: CGFloat { frame.minY + MainShellLoomLibrary.shadowInset }

    public func place(pillOrigin: NSPoint) {
        setFrameOrigin(NSMakePoint(pillOrigin.x - MainShellLoomLibrary.shadowInset, pillOrigin.y - MainShellLoomLibrary.shadowInset))
    }

    func hover(_ inside: Bool) {
        guard isShowingStatus else { return }
        screen?.handle("hover", [.bool(inside)])
    }

    public override var wantsDefaultClipping: Bool { false }

    public override func hitTest(_ point: NSPoint) -> NSView? {
        guard !isHidden, let view = screen?.view, let pill = view.element(id: "connecting") else { return nil }
        let local = view.convert(point, from: superview)
        guard view.rect(of: pill).contains(local) else { return nil }
        return super.hitTest(point)
    }
}

public final class MainUpdateChrome: NSView {
    private let screen: LoomScreenController
    private let caption: MainUpdateCaption
    private var compact = false
    private var parentWidth: CGFloat?
    public var bottomOverlayChanged: (() -> Void)?

    fileprivate init?(context: any AccountContextProtocol, update: MainUpdateContext) {
        guard let environment = (context as? LoomUIContextProviding)?.loomUI else { return nil }
        let caption = MainUpdateCaption()
        guard let screen = LoomScreens.make(.bundled(id: "main.update", bundle: .module), environment: environment,
                                           account: context, libraries: MainShellLoomLibrary.make(update: update, caption: caption),
                                           hostTextRegistry: caption.registry) as? LoomScreenController else { return nil }
        screen.isEmbeddedPage = true
        self.caption = caption
        self.screen = screen
        super.init(frame: NSMakeRect(0, 0, MainShellLoomLibrary.collapsedSide, MainShellLoomLibrary.collapsedSide))
        addSubview(screen.view)
        layoutScreen()
        isHidden = true
        screen.onStateUpdate = { [weak self] in self?.stateChanged() }
        updateTextSmoothing()
    }

    required init?(coder: NSCoder) { nil }

    public override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        updateTextSmoothing()
    }

    public override func viewDidChangeBackingProperties() {
        super.viewDidChangeBackingProperties()
        updateTextSmoothing()
    }

    private func updateTextSmoothing() {
        screen.set("smoothText", .bool(backingScaleFactor == 1))
    }

    private var isShowingUpdate: Bool { screen.currentState["visible"]?.isTruthy == true }

    public var preferredWidth: CGFloat {
        if compact { return MainShellLoomLibrary.collapsedSide }
        guard case let .record(update)? = screen.currentState["update"] else { return MainShellLoomLibrary.collapsedSide }
        if update["phase"]?.text == "installing" { return 60 }
        return CGFloat(update["width"]?.asDouble ?? Double(MainShellLoomLibrary.collapsedSide))
    }

    private func stateChanged() {
        let hidden = !isShowingUpdate
        let width = preferredWidth
        var changed = false
        if frame.width != width, let superview {
            setFrameSize(NSMakeSize(width, frame.height))
            setFrameOrigin(NSMakePoint(superview.bounds.focus(frame.size).minX, frame.minY))
            layoutScreen()
            changed = true
        }
        if isHidden != hidden {
            isHidden = hidden
            changed = true
        }
        if changed {
            bottomOverlayChanged?()
        }
        caption.updateAge(screen.currentState["age"]?.asInt ?? 0, visible: !hidden,
                          critical: screen.currentState["critical"]?.isTruthy == true)
    }

    private func layoutScreen() {
        let width: CGFloat = 400
        let x = parentWidth.map { floor(($0 - width) / 2) - frame.minX } ?? ceil((frame.width - width) / 2)
        let nextFrame = NSMakeRect(x, -MainShellLoomLibrary.shadowInset, width, MainShellLoomLibrary.collapsedSide + MainShellLoomLibrary.shadowInset * 2)
        if screen.view.frame != nextFrame {
            screen.view.frame = nextFrame
        }
    }

    public override func setFrameSize(_ newSize: NSSize) {
        super.setFrameSize(newSize)
        caption.capsuleWidth = newSize.width
    }

    public override var isFlipped: Bool { true }

    public override var wantsDefaultClipping: Bool { false }

    public func updateLayout(compact: Bool, parentSize: NSSize) {
        if self.compact != compact || parentWidth != parentSize.width {
            self.compact = compact
            parentWidth = parentSize.width
            _ = screen.handle("layout", [.bool(compact), .double(Double(parentSize.width))])
        }
        let side = MainShellLoomLibrary.collapsedSide
        setFrameSize(NSMakeSize(preferredWidth, side))
        let y = compact ? parentSize.height - side - 10 : parentSize.height - side - 60
        setFrameOrigin(NSMakePoint(parentSize.bounds.focus(frame.size).minX, y))
        layoutScreen()
    }

    public override func hitTest(_ point: NSPoint) -> NSView? {
        guard !isHidden, let view = screen.loomView, let capsule = view.element(id: "install-update") else { return nil }
        let local = view.convert(point, from: superview)
        guard view.rect(of: capsule).contains(local) else { return nil }
        return super.hitTest(point)
    }
}

public func makeMainUpdate(context: any AccountContextProtocol, update: MainUpdateContext) -> MainUpdateChrome? {
    MainUpdateChrome(context: context, update: update)
}

public func makeMainConnectingStatus(context: any AccountContextProtocol) -> MainConnectingStatusChrome? {
    guard let environment = (context as? LoomUIContextProviding)?.loomUI else { return nil }
    return MainConnectingStatusChrome(context: context, environment: environment, initial: nil)
}

public final class MainShellBackdrop: NSView, AppearanceViewProtocol {
    private let loomView: LoomView
    private let embedded: LoomEmbeddedScreen?
    private let environment: LoomUIEnvironment
    private var cornerRadius: CGFloat

    init?(context: (any AccountContextProtocol)?, environment: LoomUIEnvironment, cornerRadius: CGFloat) {
        let source = LoomScreenSource.bundled(id: "main.shell", bundle: .module)
        let state: [String: Value] = ["radius": .double(Double(cornerRadius))]
        let view: LoomView
        let embedded: LoomEmbeddedScreen?
        if environment.resolver.directory != nil {
            guard let screen = LoomEmbeddedScreen(source, environment: environment, account: context, frame: .zero, state: state) else { return nil }
            embedded = screen
            view = screen.view
        } else {
            guard let document = try? source.bundledDocument() else { return nil }
            let base = environment.tracksTheme ? environment.refreshTheme() : environment.context
            view = LoomView(document: document, context: base, initialState: state, trust: .app, startsSources: false, rendersInitially: false)
            view.adoptBacking(of: context?.window ?? NSApp.keyWindow ?? NSApp.mainWindow)
            view.backgroundToken = "clear"
            view.acceptsFocus = false
            embedded = nil
        }
        self.loomView = view
        self.embedded = embedded
        self.environment = environment
        self.cornerRadius = cornerRadius
        super.init(frame: .zero)
        wantsLayer = true
        layer?.masksToBounds = false
        view.layer?.masksToBounds = false
        if #available(macOS 14.0, *) {
            clipsToBounds = false
            view.clipsToBounds = false
        }
        view.autoresizingMask = [.width, .height]
        addSubview(view)
    }

    required init?(coder: NSCoder) { nil }

    public var isRendered: Bool { loomView.renderPasses > 0 && !loomView.bounds.isEmpty && !loomView.hasPendingUpdate }

    public override var wantsDefaultClipping: Bool { false }

    public func update(cornerRadius: CGFloat) {
        guard self.cornerRadius != cornerRadius else { return }
        self.cornerRadius = cornerRadius
        loomView.handle("corners", [.double(Double(cornerRadius))])
    }

    public func updateLocalizationAndTheme(theme: PresentationTheme) {
        if embedded == nil {
            loomView.update(theme: environment.refreshTheme())
        }
    }

    public override func hitTest(_ point: NSPoint) -> NSView? { nil }
}

public func makeMainShellBackdrop(context: any AccountContextProtocol, cornerRadius: CGFloat) -> MainShellBackdrop? {
    guard let environment = (context as? LoomUIContextProviding)?.loomUI else { return nil }
    return MainShellBackdrop(context: context, environment: environment, cornerRadius: cornerRadius)
}
