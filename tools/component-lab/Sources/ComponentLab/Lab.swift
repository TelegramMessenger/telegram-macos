import AppKit
import ColorPalette
import LoomCompiler
import LoomCore
import LoomTelegram
import LoomUI
import TGUIKit

enum LabInput {
    case none
    case hover(CGPoint)
    case press(CGPoint)
    case release(CGPoint)
    case leave
    case drag(CGPoint, CGPoint, clicks: Int)
    case update
    case change
    case act(legacy: (NSView) -> Void, loom: (NSView) -> Void)
}

struct LabEnv {
    let palette: ColorPalette
    let dark: Bool
    let images: LabImages
}

struct LabVariant {
    var name: String
    var size: NSSize
    var legacy: ((LabEnv) -> NSView)? = nil
    var loom: String
    var decls: String = ""
    var state: [String: Value] = [:]
    var inputs: [LabInput] = []
    var animate: LabInput? = nil
    var perfLegacyUpdate: ((NSView) -> Void)? = nil
    var perfLegacyRevert: ((NSView) -> Void)? = nil
    var perfLoomUpdate: [String: Value]? = nil
    var perfLoomAction: ((LoomView) -> Void)? = nil
    var hideParticles = false
    var tgWindow = false
    var loomTGWindow = false
    var loomSetup: ((LoomView) -> Void)? = nil
    var legacyChange: ((NSView) -> Void)? = nil
    var loomChange: [String: Value] = [:]
    var loomAction: ((LoomView) -> Void)? = nil
    var loomImages: LoomImageSource? = nil
    var loomWrap: ((LoomView, LabEnv) -> NSView)? = nil
    var legacyAdvance: ((NSView, Double) -> Double)? = nil
    var animDuration: Double? = nil
    var requiresAnimation = false
    var phaseKey: String? = nil
    var phaseAt: Double = 0.4
    var prepare: (() -> Void)? = nil
    var reportNote: String? = nil
}

protocol LabScene {
    static var name: String { get }
    static var summary: String { get }
    static func variants() -> [LabVariant]
}

enum LabRegistry {
    static let scenes: [LabScene.Type] = [
        ButtonsScene.self,
        OverlaysScene.self,
        TextScene.self,
        GlassScene.self,
        ImagesScene.self,
        SliderScene.self,
        CountersScene.self,
        DigitMorphScene.self,
        ControlsScene.self,
        ListsScene.self,
        ListsStabilityScene.self,
        StickyScene.self,
        HorizontalListsScene.self,
        NavigationScene.self,
        NavigationBackendScene.self,
        SectionsScene.self,
        PagerScene.self,
        NavigationBarsScene.self,
        SwipeScene.self,
        BackgroundsScene.self,
        ModalsScene.self,
        ModalChromeScene.self,
        OptionsScene.self,
        ProgressScene.self,
        SearchScene.self,
        TokensScene.self,
        SlidesScene.self,
        DatePickersScene.self,
        MagnifyScene.self,
        VoiceBlobsScene.self,
        NavigationHeadersScene.self,
        ChartsScene.self,
        BadgesScene.self,
        RemainingScene.self,
        LinearProgressScene.self,
        ShimmerScene.self,
        WalletFlightScene.self,
        MediaSpoilerScene.self,
        Transitions3DScene.self,
        DropZonesScene.self,
        FireTimersScene.self,
        InviteLinkRowsScene.self,
        TimePickersScene.self,
        ColorPickersScene.self,
        ColorStripScene.self,
        CodeFieldsScene.self,
        ChatHeaderPanelsScene.self,
        MainShellScene.self,
        ReplyKeyboardScene.self,
        InputAccessoryScene.self,
        InputChipsScene.self,
        InputStagedScene.self,
        InputPaidStarsScene.self,
        InputRecordingScene.self,
        InputSendScene.self,
        InputSlowModeScene.self,
        InputIconScene.self,
        TextQuoteScene.self,
        InputRecordModeScene.self,
        InputTrimPillScene.self,
        InputTrimWaveScene.self,
        VideoCropScene.self,
        AboveNativesScene.self,
        GlassGroupScene.self,
    ]
    static func scene(_ name: String) -> LabScene.Type? { scenes.first { $0.name == name } }
}

func pump(_ seconds: Double = 0.02) {
    let end = Date().addingTimeInterval(seconds)
    while Date() < end { RunLoop.current.run(mode: .default, before: Date().addingTimeInterval(0.002)) }
}

final class LabCanvas: NSView {
    override var isFlipped: Bool { true }
}

final class LabTGWindow: Window {
    var pointer: NSPoint?
    override var mouseLocationOutsideOfEventStream: NSPoint { pointer ?? super.mouseLocationOutsideOfEventStream }
}

final class LabWindow: NSWindow {
    var pointer: NSPoint?
    override var mouseLocationOutsideOfEventStream: NSPoint { pointer ?? super.mouseLocationOutsideOfEventStream }
}

final class LabSide {
    let window: NSWindow
    let canvas: LabCanvas
    var root: NSView?
    var loomView: LoomView?

    init(origin: NSPoint, size: NSSize, env: LabEnv, tgWindow: Bool = false) {
        window = tgWindow ? LabTGWindow(contentRect: NSRect(origin: origin, size: size), styleMask: [.borderless], backing: .buffered, defer: false) : LabWindow(contentRect: NSRect(origin: origin, size: size), styleMask: [.borderless], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        if ProcessInfo.processInfo.environment["LAB_DISPLAY_SPACE"] == nil { window.colorSpace = .sRGB }
        window.appearance = NSAppearance(named: env.dark ? .darkAqua : .aqua)
        window.hasShadow = false
        canvas = LabCanvas(frame: NSRect(origin: .zero, size: size))
        canvas.wantsLayer = true
        canvas.layer?.backgroundColor = env.palette.background.cgColor
        window.contentView = canvas
        window.orderFrontRegardless()
    }

    func install(_ view: NSView) {
        root?.removeFromSuperview()
        root = view
        canvas.addSubview(view)
    }

    var hideParticles = false
    var offscreenCapture = false

    func capture() -> CGImage? {
        if hideParticles, let l = canvas.layer {
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            LabAnimations.emitters(l).forEach { $0.isHidden = true }
            CATransaction.commit()
        }
        CATransaction.flush()
        if offscreenCapture {
            return captureOffscreen()
        }
        return CGWindowListCreateImage(.null, .optionIncludingWindow, CGWindowID(window.windowNumber), [.boundsIgnoreFraming, .bestResolution])
    }

    private func captureOffscreen() -> CGImage? {
        canvas.layoutSubtreeIfNeeded()
        window.displayIfNeeded()
        let scale = window.backingScaleFactor
        let space = CGColorSpace(name: CGColorSpace.sRGB)!
        func bitmap(_ size: CGSize) -> CGContext? {
            guard size.width > 0, size.height > 0 else { return nil }
            return CGContext(
                data: nil, width: Int(ceil(size.width * scale)), height: Int(ceil(size.height * scale)),
                bitsPerComponent: 8, bytesPerRow: 0, space: space,
                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
            )
        }
        guard let layer = canvas.layer, let context = bitmap(canvas.bounds.size) else { return nil }
        var temporaryLayers: [CALayer] = []
        func drawTitleBars(_ view: NSView) {
            guard !view.isHidden else { return }
            if let title = (view as? TitledBarView)?.containerView, let titleLayer = title.layer,
               titleLayer.contents == nil, let imageContext = bitmap(title.bounds.size) {
                imageContext.translateBy(x: 0, y: CGFloat(imageContext.height))
                imageContext.scaleBy(x: scale, y: -scale)
                NSGraphicsContext.saveGraphicsState()
                NSGraphicsContext.current = NSGraphicsContext(cgContext: imageContext, flipped: true)
                title.draw(titleLayer, in: imageContext)
                NSGraphicsContext.restoreGraphicsState()
                let backing = CALayer()
                backing.frame = titleLayer.bounds
                backing.contentsScale = scale
                backing.contents = imageContext.makeImage()
                titleLayer.addSublayer(backing)
                temporaryLayers.append(backing)
            }
            view.subviews.forEach(drawTitleBars)
        }
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        defer {
            for backing in temporaryLayers { backing.removeFromSuperlayer() }
            CATransaction.commit()
        }
        drawTitleBars(canvas)
        context.translateBy(x: 0, y: CGFloat(context.height))
        context.scaleBy(x: scale, y: -scale)
        layer.render(in: context)
        return context.makeImage()
    }

    func close() {
        root?.removeFromSuperview()
        root = nil
        loomView = nil
        window.orderOut(nil)
        window.close()
    }
}

enum LabLoom {
    static func theme(_ env: LabEnv) -> LoomTheme {
        let colors = env.palette
        let map: [String: NSColor] = [
            "text": colors.text, "secondary": colors.grayText, "listGray": colors.listGrayText, "accent": colors.accent,
            "accentText": colors.underSelectedColor, "background": colors.listBackground, "card": colors.background,
            "surface": colors.grayBackground, "separator": colors.border, "track": colors.grayForeground,
            "disabledTrack": colors.grayTransparent, "highlight": colors.grayHighlight, "red": colors.redUI, "green": colors.greenUI, "link": colors.link, "selection": colors.selectText, "focus": colors.focusAnimationColor,
            "grayIcon": colors.grayIcon, "indicator": colors.indicatorColor,
            "white": .white, "black": .black, "clear": .clear, "gray": colors.grayText, "blue": colors.accent,
            "orange": NSColor(0xff9500), "purple": NSColor(0xaf52de), "pink": NSColor(0xff2d55),
            "indigo": NSColor(0x5856d6), "teal": NSColor(0x30b0c7), "yellow": NSColor(0xffcc00),
            "avatarOrange": colors.peerAvatarOrangeBottom, "grayForeground": colors.grayForeground, "accentIcon": colors.accentIcon, "redUI": colors.redUI, "underSelected": colors.underSelectedColor, "accentSelect": colors.accentSelect,
        ]
        var cg: [String: CGColor] = [:]
        for (k, v) in map { cg[k] = v.cgColor }
        let fonts: [String: (CGFloat, String)] = [
            "largeTitle": (18, "semibold"), "title": (15, "medium"), "title2": (14, "medium"), "headline": (13, "medium"),
            "body": (13, "regular"), "row": (14, "regular"), "callout": (12, "regular"), "subheadline": (12, "regular"),
            "caption": (11.5, "regular"), "footnote": (11, "regular"),
        ]
        let images = env.images
        return LoomTheme(colors: cg, fontSizes: fonts, isDark: colors.isDark, images: { images.image($0) })
    }

    static func compile(_ source: String) throws -> Document {
        try LoomCompiler.compile(source, prelude: LoomPrelude.telegram, libraries: LoomTelegramLibraries.registry(), trust: .app)
    }

    static func source(_ v: LabVariant) -> String {
        v.decls + "\n" + v.loom
    }

    static func make(_ doc: Document, env: LabEnv, size: NSSize, state: [String: Value], images: LoomImageSource? = nil) -> LoomView {
        var context = LoomUIContext(theme: theme(env), localize: { $0 })
        LabGlass.install(&context, env: env)
        let source: LoomImageSource = images ?? LabImageSource(env.images)
        let view = LoomView(document: doc, context: context, initialState: state, frame: NSRect(origin: .zero, size: size), images: source, trust: .app)
        objc_setAssociatedObject(view, &LabImageSource.key, source, .OBJC_ASSOCIATION_RETAIN)
        return view
    }
}

final class LabImageSource: LoomImageSource {
    static var key = 0
    let images: LabImages
    init(_ images: LabImages) { self.images = images }

    func handles(_ name: String) -> Bool { name.hasPrefix("emoji:") }

    func loadImage(_ name: String, size: CGSize, scale: CGFloat, update: @escaping (CGImage?, Bool) -> Void) -> LoomImageRequest? {
        update(images.image("lab.circle.accent"), false)
        return LoomImageRequest(cancel: {})
    }
}

final class LabImages {
    private var cache: [String: CGImage] = [:]
    let palette: ColorPalette
    init(palette: ColorPalette) { self.palette = palette }

    func image(_ name: String) -> CGImage? {
        if let c = cache[name] { return c }
        let made = LabImages.draw(name, palette: palette)
        cache[name] = made
        return made
    }

    static let repo = ProcessInfo.processInfo.environment["COMPONENTLAB_REPO"].map { URL(fileURLWithPath: $0) } ?? URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()

    static func asset(_ path: String) -> CGImage? {
        NSImage(contentsOf: repo.appendingPathComponent(path))?.cgImage(forProposedRect: nil, context: nil, hints: nil)
    }

    static func draw(_ name: String, palette: ColorPalette) -> CGImage? {
        if name.hasPrefix("lab.modalClose") || name.hasPrefix("lab.modalRight") {
            let path = name.hasPrefix("lab.modalClose") ? "Telegram-Mac/Assets.xcassets/Icon_Pip_Close.imageset/pip_cross@2x.png" : "Telegram-Mac/Assets.xcassets/Icon_Menu_More.imageset/More@2x.png"
            guard let image = NSImage(contentsOf: repo.appendingPathComponent(path)), let rep = image.representations.first else { return nil }
            image.size = NSSize(width: CGFloat(rep.pixelsWide) / 2, height: CGFloat(rep.pixelsHigh) / 2)
            if name.hasSuffix(".raw") { return image.cgImage(forProposedRect: nil, context: nil, hints: nil) }
            if name.hasSuffix(".white") { return NSImage(cgImage: image.cgImage(forProposedRect: nil, context: nil, hints: nil)!, size: image.size).precomposed(palette.underSelectedColor) }
            return NSImage(cgImage: image.cgImage(forProposedRect: nil, context: nil, hints: nil)!, size: image.size).precomposed(palette.text)
        }
        if name == "icon.quote" { return asset("Telegram-Mac/Assets.xcassets/Icon_Quote.imageset/ic_quote_10@2x.png") }
        if name == "icon.navigationBack", let image = NSImage(contentsOf: repo.appendingPathComponent("Telegram-Mac/Assets.xcassets/Icon_NavigationBack.imageset/ic_back@2x.png")), let rep = image.representations.first {
            image.size = NSSize(width: CGFloat(rep.pixelsWide) / 2, height: CGFloat(rep.pixelsHigh) / 2)
            return image.precomposed(palette.text)
        }
        if name == "icon.menuMore" || name == "icon.menuSelected", let image = NSImage(contentsOf: repo.appendingPathComponent(name == "icon.menuMore" ? "Telegram-Mac/Assets.xcassets/Icon_Menu_More.imageset/More@2x.png" : "Telegram-Mac/Assets.xcassets/Icon_Menu_Selected.imageset/selected@2x.png")), let rep = image.representations.first {
            image.size = NSSize(width: CGFloat(rep.pixelsWide) / 2, height: CGFloat(rep.pixelsHigh) / 2)
            return image.precomposed(palette.text, scale: 2)
        }
        if name == "icon.searchField" { return SearchScene.asset("Icon_SearchField.imageset/search-icon@2x.png", palette.grayIcon) }
        if name == "icon.searchClear" { return SearchScene.asset("Icon_SearchClear.imageset/ic_delete@2x.png", palette.grayIcon) }
        if name == "icon.wallpaperColorAdd" { return SearchScene.asset("Icon_GradientAdd.imageset/ic_input_add@2x.png", palette.grayIcon) }
        if name == "icon.stickerPanelClear" { return SearchScene.asset("Icon_GradientClose.imageset/ic_input_close@2x.png", palette.grayIcon) }
        if name == "icon.mediaSensitive" { return SearchScene.asset("Icon_Media_SensitiveContent.imageset/eye_slash_18@2x.png", .white) }
        if name == "icon.copyCode" { return asset("Telegram-Mac/Assets.xcassets/Icon_CopyCode.imageset/copy_16@2x.png") }
        if name == "lab.slice" { return RemainingScene.sliceImage(palette) }
        if name.hasPrefix("icon.inviteLink") { return InviteLinkRowsScene.image(name, palette: palette) }
        if name == "wallpaper.pattern" { return BackgroundsScene.pattern() }
        if name == "effect.mask" { return BackgroundsScene.effectMask() }
        if name.hasPrefix("wallet.star.") { return WalletFlightScene.image(name) }
        let parts = name.split(separator: ".").map(String.init)
        guard parts.count >= 2, parts[0] == "lab" else { return nil }
        let size = CGSize(width: 24, height: 24)
        let color: NSColor
        switch parts.count > 2 ? parts[2] : "icon" {
        case "accent": color = palette.accent
        case "white": color = .white
        case "red": color = palette.redUI
        default: color = palette.accentIcon
        }
        let scale: CGFloat = 2
        guard let ctx = CGContext(data: nil, width: Int(size.width * scale), height: Int(size.height * scale), bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue) else { return nil }
        ctx.scaleBy(x: scale, y: scale)
        ctx.setFillColor(color.cgColor)
        ctx.setStrokeColor(color.cgColor)
        ctx.setLineWidth(2)
        ctx.setLineCap(.round)
        switch parts[1] {
        case "plus":
            ctx.move(to: CGPoint(x: 12, y: 5)); ctx.addLine(to: CGPoint(x: 12, y: 19))
            ctx.move(to: CGPoint(x: 5, y: 12)); ctx.addLine(to: CGPoint(x: 19, y: 12))
            ctx.strokePath()
        case "close":
            ctx.move(to: CGPoint(x: 7, y: 7)); ctx.addLine(to: CGPoint(x: 17, y: 17))
            ctx.move(to: CGPoint(x: 17, y: 7)); ctx.addLine(to: CGPoint(x: 7, y: 17))
            ctx.strokePath()
        case "more":
            for x in [6.0, 12.0, 18.0] { ctx.fillEllipse(in: CGRect(x: x - 2, y: 10, width: 4, height: 4)) }
        case "ring":
            ctx.setStrokeColor(palette.grayIcon.cgColor)
            ctx.setLineWidth(1.5)
            ctx.strokeEllipse(in: CGRect(x: 1.75, y: 1.75, width: 20.5, height: 20.5))
        case "check":
            ctx.fillEllipse(in: CGRect(x: 1, y: 1, width: 22, height: 22))
            ctx.setStrokeColor(NSColor.white.cgColor)
            ctx.setLineWidth(2)
            ctx.move(to: CGPoint(x: 7, y: 12.5)); ctx.addLine(to: CGPoint(x: 10.5, y: 9)); ctx.addLine(to: CGPoint(x: 17.5, y: 16))
            ctx.strokePath()
        case "avatar":
            ctx.fillEllipse(in: CGRect(x: 0, y: 0, width: 24, height: 24))
            ctx.setFillColor(NSColor.white.cgColor)
            ctx.fillEllipse(in: CGRect(x: 8, y: 8, width: 8, height: 8))
        case "small":
            let small = CGContext(data: nil, width: 32, height: 32, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue)!
            small.scaleBy(x: 2, y: 2)
            small.setFillColor(color.cgColor)
            small.fillEllipse(in: CGRect(x: 3, y: 3, width: 10, height: 10))
            return small.makeImage()
        default:
            ctx.fillEllipse(in: CGRect(x: 4, y: 4, width: 16, height: 16))
        }
        return ctx.makeImage()
    }
}

struct DiffResult {
    var over: Int
    var maxDelta: Int
    var width: Int
    var height: Int
    var rawMax: Int = -1
    var line: String { "\(over) px over 2/255, max delta \(maxDelta)/255 (\(width)x\(height))" + (rawMax >= 0 ? ", capture samples max \(rawMax)/255" : "") }
}

enum LabImage {
    static func rgba(_ image: CGImage) -> [UInt8] {
        var data = [UInt8](repeating: 0, count: image.width * image.height * 4)
        let ctx = CGContext(data: &data, width: image.width, height: image.height, bitsPerComponent: 8, bytesPerRow: image.width * 4, space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        ctx.draw(image, in: CGRect(x: 0, y: 0, width: image.width, height: image.height))
        return data
    }

    static func diff(_ a: CGImage, _ b: CGImage, out: URL?) -> DiffResult {
        let w = min(a.width, b.width), h = min(a.height, b.height)
        let pa = rgba(a), pb = rgba(b)
        var over = 0, maxDelta = 0
        var marks = [UInt8](repeating: 0, count: w * h * 4)
        for y in 0..<h {
            for x in 0..<w {
                let ia = (y * a.width + x) * 4, ib = (y * b.width + x) * 4, im = (y * w + x) * 4
                var d = 0
                for c in 0..<3 { d = max(d, abs(Int(pa[ia + c]) - Int(pb[ib + c]))) }
                maxDelta = max(maxDelta, d)
                if d > 2 {
                    over += 1
                    marks[im] = 255; marks[im + 3] = 255
                } else {
                    let g = UInt8((Int(pa[ia]) + Int(pa[ia + 1]) + Int(pa[ia + 2])) / 3 / 3 + 170)
                    marks[im] = g; marks[im + 1] = g; marks[im + 2] = g; marks[im + 3] = 255
                }
            }
        }
        if let out = out {
            let ctx = CGContext(data: &marks, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w * 4, space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
            if let img = ctx.makeImage() { write(img, out) }
        }
        return DiffResult(over: over, maxDelta: maxDelta, width: w, height: h, rawMax: rawMax(a, b))
    }

    static func rawMax(_ a: CGImage, _ b: CGImage) -> Int {
        guard a.width == b.width, a.height == b.height, a.bitsPerPixel == 32, b.bitsPerPixel == 32, a.bitmapInfo == b.bitmapInfo,
              let da = a.dataProvider?.data, let db = b.dataProvider?.data, let pa = CFDataGetBytePtr(da), let pb = CFDataGetBytePtr(db) else { return -1 }
        var m = 0
        for y in 0..<a.height {
            let ra = pa + y * a.bytesPerRow, rb = pb + y * b.bytesPerRow
            for i in 0..<(a.width * 4) { m = max(m, abs(Int(ra[i]) - Int(rb[i]))) }
        }
        return m
    }

    static func write(_ image: CGImage, _ url: URL) {
        let rep = NSBitmapImageRep(cgImage: image)
        try? rep.representation(using: .png, properties: [:])?.write(to: url)
    }
}

enum LabInputDriver {
    static func controls(_ view: NSView) -> [Control] {
        var out: [Control] = []
        func visit(_ v: NSView) {
            if let c = v as? Control { out.append(c) }
            v.subviews.forEach(visit)
        }
        visit(view)
        return out
    }

    static func legacyControl(_ root: NSView, at p: CGPoint) -> Control? {
        let candidates = controls(root).filter { c in
            let r = c.convert(c.bounds, to: root)
            return r.contains(p) && c.userInteractionEnabled
        }
        return candidates.last
    }

    static func applyLegacy(_ input: LabInput, root: NSView) {
        switch input {
        case .none, .update, .change, .act: break
        case let .hover(p):
            for c in controls(root) where c.controlState != .Normal && !(c.frameIn(root).contains(p)) { c.controlState = .Normal }
            if let c = legacyControl(root, at: p), c.isEnabled { c.controlState = .Hover }
        case let .press(p):
            if let c = legacyControl(root, at: p), c.isEnabled { c.controlState = .Highlight }
        case let .release(p):
            if let c = legacyControl(root, at: p) { c.controlState = c.isEnabled ? .Hover : .Normal }
        case .leave:
            for c in controls(root) { c.controlState = .Normal }
        case let .drag(a, b, clicks):
            guard let target = deepest(root, at: a) else { break }
            func event(_ type: NSEvent.EventType, _ p: CGPoint) -> NSEvent? {
                NSEvent.mouseEvent(with: type, location: root.convert(p, to: nil), modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: root.window?.windowNumber ?? 0, context: nil, eventNumber: 0, clickCount: clicks, pressure: 1)
            }
            if let e = event(.leftMouseDown, a) { target.mouseDown(with: e) }
            if a != b, let e = event(.leftMouseDragged, b) { target.mouseDragged(with: e) }
            if let e = event(.leftMouseUp, b) { target.mouseUp(with: e) }
        }
    }

    static func deepest(_ root: NSView, at p: CGPoint) -> NSView? {
        var found: NSView?
        func visit(_ v: NSView) {
            if v.frameIn(root).contains(p) { found = v }
            v.subviews.forEach(visit)
        }
        visit(root)
        return found
    }

    static func apply(_ input: LabInput, _ v: LabVariant, legacy root: NSView, loom view: LoomView) {
        if case let .act(legacy, loom) = input {
            legacy(root)
            loom(view.enclosingWrap ?? view)
            view.updateNow()
            return
        }
        if case .change = input {
            v.legacyChange?(root)
            for (k, value) in v.loomChange { view.runtime.set(k, value) }
            v.loomAction?(view)
            view.updateNow()
            return
        }
        applyLegacy(input, root: root)
        applyLoom(input, view: view)
    }

    static func applyLoom(_ input: LabInput, view: LoomView) {
        guard let window = view.window else { return }
        func event(_ type: NSEvent.EventType, _ p: CGPoint, clicks: Int = 1) -> NSEvent? {
            let inWindow = view.convert(NSPoint(x: p.x, y: p.y), to: nil)
            return NSEvent.mouseEvent(with: type, location: inWindow, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber, context: nil, eventNumber: 0, clickCount: clicks, pressure: 1)
        }
        switch input {
        case .none, .update, .change, .act: break
        case let .hover(p): if let e = event(.mouseMoved, p) { view.mouseMoved(with: e) }
        case let .press(p): if let e = event(.leftMouseDown, p) { view.mouseDown(with: e) }
        case let .release(p): if let e = event(.leftMouseUp, p) { view.mouseUp(with: e) }
        case .leave: if let e = event(.mouseMoved, CGPoint(x: -100, y: -100)) { view.mouseExited(with: e) }
        case let .drag(a, b, clicks):
            if let e = event(.leftMouseDown, a, clicks: clicks) { view.mouseDown(with: e) }
            if a != b, let e = event(.leftMouseDragged, b, clicks: clicks) { view.mouseDragged(with: e) }
            if let e = event(.leftMouseUp, b, clicks: clicks) { view.mouseUp(with: e) }
        }
        view.updateNow()
    }
}

final class LabWrapBox {
    static var key = 0
    weak var view: NSView?
    init(_ view: NSView) { self.view = view }
}

extension LoomView {
    var enclosingWrap: NSView? {
        get { (objc_getAssociatedObject(self, &LabWrapBox.key) as? LabWrapBox)?.view }
        set { objc_setAssociatedObject(self, &LabWrapBox.key, newValue.map(LabWrapBox.init), .OBJC_ASSOCIATION_RETAIN) }
    }
}

extension NSView {
    func frameIn(_ root: NSView) -> CGRect { convert(bounds, to: root) }
}

struct AnimationInfo: CustomStringConvertible {
    var keyPath: String
    var begin: Double
    var duration: Double
    var curve: String
    var spring: String
    var from: String
    var to: String
    var description: String {
        String(format: "%@ begin %.3f s, duration %.3f s, curve %@%@, %@ -> %@", keyPath, begin, duration, curve, spring, from, to)
    }
}

enum LabAppKitAnimations {
    struct Frozen {
        let view: NSView
        let keyPath: String
        let animation: CABasicAnimation
    }

    static let keyPaths = ["frame", "frameOrigin", "frameSize", "bounds", "boundsOrigin", "boundsSize", "alphaValue", "frameRotation", "frameCenterRotation"]

    static func freeze(_ root: NSView) -> [Frozen] {
        guard let cls = NSClassFromString("NSAnimationManager") as AnyObject?, let manager = cls.perform(NSSelectorFromString("currentAnimationManager"))?.takeUnretainedValue() else { return [] }
        var out: [Frozen] = []
        func visit(_ v: NSView) {
            for k in keyPaths {
                guard let a = manager.perform(NSSelectorFromString("animationForObject:keyPath:"), with: v, with: k)?.takeUnretainedValue() as? CABasicAnimation else { continue }
                out.append(Frozen(view: v, keyPath: k, animation: a.copy() as! CABasicAnimation))
                _ = manager.perform(NSSelectorFromString("removeAnimationsForObject:keyPath:"), with: v, with: k)
            }
            v.subviews.forEach(visit)
        }
        visit(root)
        apply(out, time: 0)
        return out
    }

    static func apply(_ frozen: [Frozen], time: Double) {
        let sel = NSSelectorFromString("applyForTime:presentationObject:modelObject:")
        typealias F = @convention(c) (AnyObject, Selector, Double, AnyObject, AnyObject) -> Void
        for f in frozen {
            f.animation.beginTime = 0
            guard let m = class_getInstanceMethod(type(of: f.animation), sel) else { continue }
            let call = unsafeBitCast(method_getImplementation(m), to: F.self)
            call(f.animation, sel, min(time, f.animation.duration), f.view, f.view)
        }
    }

    static func describe(_ frozen: [Frozen]) -> [AnimationInfo] {
        frozen.map { f in
            var curve = "default"
            if let t = f.animation.timingFunction {
                var c1: [Float] = [0, 0], c2: [Float] = [0, 0]
                t.getControlPoint(at: 1, values: &c1)
                t.getControlPoint(at: 2, values: &c2)
                curve = String(format: "(%.2f,%.2f,%.2f,%.2f)", c1[0], c1[1], c2[0], c2[1])
            }
            return AnimationInfo(keyPath: "appkit " + f.keyPath, begin: 0, duration: f.animation.duration, curve: curve, spring: "", from: "\(f.animation.fromValue ?? "nil")", to: "\(f.animation.toValue ?? "nil")")
        }
    }
}

enum LabAnimations {
    static func collect(_ layer: CALayer, t0: Double) -> [AnimationInfo] {
        var out: [AnimationInfo] = []
        func visit(_ l: CALayer) {
            for key in l.animationKeys() ?? [] {
                guard let a = l.animation(forKey: key) else { continue }
                let speed = Double(a.speed == 0 ? 1 : a.speed)
                let duration = a.duration / speed
                let begin = a.beginTime == 0 ? 0 : max(0, a.beginTime - t0)
                var curve = "default"
                if let f = a.timingFunction {
                    var c1: [Float] = [0, 0], c2: [Float] = [0, 0]
                    f.getControlPoint(at: 1, values: &c1)
                    f.getControlPoint(at: 2, values: &c2)
                    curve = String(format: "(%.2f,%.2f,%.2f,%.2f)", c1[0], c1[1], c2[0], c2[1])
                }
                var spring = ""
                if let s = a as? CASpringAnimation {
                    spring = String(format: " spring m%.0f k%.0f c%.0f v%.1f settle %.3f speed %.3f", s.mass, s.stiffness, s.damping, s.initialVelocity, s.settlingDuration, s.speed)
                }
                var from = "-", to = "-"
                if let b = a as? CABasicAnimation {
                    from = describe(b.fromValue)
                    to = describe(b.toValue)
                }
                out.append(AnimationInfo(keyPath: (a as? CAPropertyAnimation)?.keyPath ?? key, begin: begin, duration: duration, curve: curve, spring: spring, from: from, to: to))
            }
            l.sublayers?.forEach(visit)
            if let m = l.mask { visit(m) }
        }
        visit(layer)
        return out
    }

    static func describe(_ v: Any?) -> String {
        guard let v = v else { return "nil" }
        if let n = v as? NSNumber { return String(format: "%.3f", n.doubleValue) }
        if let t = (v as? NSValue).map({ $0.caTransform3DValue }) { return String(format: "scale %.3f", t.m11) }
        if CFGetTypeID(v as CFTypeRef) == CGColor.typeID {
            let c = (v as! CGColor).converted(to: CGColorSpace(name: CGColorSpace.sRGB)!, intent: .defaultIntent, options: nil)?.components ?? []
            return c.map { String(format: "%.2f", $0) }.joined(separator: ",")
        }
        return "\(v)"
    }

    static func emitters(_ layer: CALayer) -> [CAEmitterLayer] {
        var out: [CAEmitterLayer] = []
        func visit(_ l: CALayer) {
            if let e = l as? CAEmitterLayer { out.append(e) }
            l.sublayers?.forEach(visit)
        }
        visit(layer)
        return out
    }

    static func describeEmitters(_ layer: CALayer) -> [String] {
        emitters(layer).map { e in
            let cells = (e.emitterCells ?? []).map { c in
                String(format: "cell birthRate %.1f lifetime %.2f scale %.2f velocityRange %.1f alphaRange %.2f emissionRange %.2f contentsScale %.2f mass %@ color %@", c.birthRate, c.lifetime, c.scale, c.velocityRange, c.alphaRange, c.emissionRange, c.contentsScale, "\(c.value(forKey: "mass") ?? "-")", c.color.map { describe($0) } ?? "nil")
            }.joined(separator: "; ")
            let behaviors = ((e.value(forKey: "emitterBehaviors") as? [NSObject]) ?? []).map { "\($0.value(forKey: "type") ?? "?")" }.joined(separator: ",")
            return String(format: "emitter %.1fx%.1f shape %@ lifetime %.2f speed %.1f behaviors [%@] rects %@ %@", e.bounds.width, e.bounds.height, e.emitterShape.rawValue, e.lifetime, e.speed, behaviors, "\(e.value(forKey: "emitterRects") ?? "-")", cells)
        }
    }

    static func begin(_ layer: CALayer, key: String) -> Double? {
        if let a = layer.animation(forKey: key) { return a.beginTime }
        for l in layer.sublayers ?? [] {
            if let b = begin(l, key: key) { return b }
        }
        return nil
    }

    static func pause(_ layer: CALayer) -> Double {
        let t = layer.convertTime(CACurrentMediaTime(), from: nil)
        layer.speed = 0
        layer.timeOffset = t
        return t
    }
}
