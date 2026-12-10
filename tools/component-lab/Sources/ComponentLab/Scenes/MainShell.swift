import AppKit
import ColorPalette
import LoomCore
import LoomNativeShimmer
import LoomUI
import SwiftSignalKit
import TGUIKit

enum MainShellScene: LabScene {
    static let name = "mainshell"
    static let summary = "S-406 main window chrome on a window resize: a copy of the legacy UpdateTabView + UpdateTabController.updateLayout (glass capsule, title, glare; every resize re-sizes, re-centres and restarts the hourly shake signal) and of ConnectingStatusView (glass pill, progress; a resize moves it) against the main.update / main.connecting bodies (a resize runs the layout handler once per copy, the pill only moves)"
        + " The corner variants compare continuous corner antialiasing with legacy layer opacity, clipping, a plain CALayer, and native glass."

    static let size = NSSize(width: 400, height: 100)
    static let resizes = 1

    final class LegacyUpdate: View {
        let glass = LiquidGlassView(frame: .zero, cornerRadius: 20)
        let text = TextView()
        let shimmer = ShimmerEffectView()
        let capsule = View()
        let shake = MetaDisposable()

        init(env: LabEnv) {
            super.init(frame: NSRect(origin: .zero, size: MainShellScene.size))
            capsule.layer?.masksToBounds = false
            glass.isEventLess = true
            capsule.addSubview(glass)
            let layout = TextViewLayout(.initialize(string: "Update Telegram", color: .white, font: .medium(.title)), maximumNumberOfLines: 1)
            layout.measure(width: 280)
            text.update(layout)
            text.userInteractionEnabled = false
            capsule.addSubview(text)
            shimmer.isStatic = true
            capsule.addSubview(shimmer)
            addSubview(capsule)
            glass.customTint = env.palette.accent
            relayout(parent: frame.size)
        }

        required init?(coder: NSCoder) { nil }
        required init(frame frameRect: NSRect) { fatalError() }

        deinit { shake.dispose() }

        func relayout(parent: NSSize) {
            capsule.setFrameSize(NSMakeSize(text.frame.width + 40, 40))
            capsule.layer?.cornerRadius = 20
            capsule.centerX(y: parent.height - 40 - 30)
            glass.frame = capsule.bounds
            glass.updateLayout(size: capsule.bounds.size, transition: .immediate)
            shimmer.frame = capsule.bounds
            text.center()
            let shakeDelay: Double = 60 * 60
            let signal = Signal<Void, NoError>.single(Void()) |> delay(shakeDelay, queue: .mainQueue()) |> then(.single(Void()) |> delay(shakeDelay, queue: .mainQueue()) |> restart)
            shake.set(signal.start(next: {}))
        }
    }

    static let updateBody = """
    ZStack(alignment: .topLeading) {
        HStack(spacing: 0) {
            ZStack {
                VStack(spacing: 0) {
                    Text("Update Telegram").font(size: 14, weight: .medium).color("#ffffff").lineLimit(1).textAlign(.center).id("title")
                }.fillWidth().fillHeight().justify(.center).pixelCenter("round")
                Glare(radius: 20).fillWidth().fillHeight()
            }.frame(width: compact ? 40 : 150, height: 40).glass(radius: 20, tint: "accent")
                .animation(duration: 0.3, curve: "spring")
                .id("install-update")
        }.fillWidth().justify(.center).padding(top: 30)
    }.fillWidth().fillHeight()
    """

    static let parent = NSSize(width: 380, height: 200)

    static func updateTitle() -> TextViewLayout {
        let layout = TextViewLayout(.initialize(string: "Update Telegram", color: .white, font: .medium(.title)), maximumNumberOfLines: 1)
        layout.measure(width: 280)
        return layout
    }

    final class LegacyUpdateTab: Control {
        let glass = LiquidGlassView(frame: .zero, cornerRadius: 20)
        let text = TextView()
        let shimmer = ShimmerEffectView()

        init(env: LabEnv) {
            super.init(frame: .zero)
            backgroundColor = .clear
            layer?.masksToBounds = false
            glass.isEventLess = true
            glass.parksWhenHidden = true
            addSubview(glass)
            interactiveGlassView = glass
            scaleOnClick = true
            text.userInteractionEnabled = false
            text.isSelectable = false
            text.disableBackgroundDrawing = true
            addSubview(text)
            shimmer.isEventLess = true
            shimmer.layer?.masksToBounds = true
            addSubview(shimmer)
            shimmer.isStatic = true
            glass.customTint = env.palette.accent
            text.update(MainShellScene.updateTitle())
        }

        required init?(coder: NSCoder) { nil }
        required init(frame frameRect: NSRect) { fatalError() }

        override func layout() {
            super.layout()
            layer?.cornerRadius = 20
            glass.cornerRadius = 20
            glass.frame = bounds
            glass.updateLayout(size: bounds.size, transition: .immediate)
            shimmer.frame = bounds
            shimmer.layer?.cornerRadius = 20
            if bounds.width > 0, bounds.height > 0 {
                shimmer.updateAbsoluteRect(bounds, within: bounds.size)
                shimmer.update(backgroundColor: .clear, foregroundColor: .clear, shimmeringColor: NSColor.white.withAlphaComponent(0.3), shapes: [.roundedRect(rect: bounds, cornerRadius: 20)], horizontal: true, size: bounds.size)
            }
            text.center()
        }
    }

    static func updateCanvas(_ env: LabEnv) -> LabCanvas {
        let canvas = LabCanvas(frame: NSRect(origin: .zero, size: parent))
        canvas.wantsLayer = true
        canvas.layer?.backgroundColor = env.palette.background.cgColor
        return canvas
    }

    static var updateWidth: CGFloat { updateTitle().layoutSize.width + 40 }

    static let updateParityBody = """
    HStack(spacing: 0) {
        ZStack {
            VStack(spacing: 0) {
                Text("Update Telegram").font(size: 14, weight: .medium).color("#ffffff").lineLimit(1).textAlign(.center).accessibilityRole("none").id("title")
            }.fillWidth().fillHeight().justify(.center).pixelCenter("round")
            Glare(radius: 20).fillWidth().fillHeight().opacity(1).animation(0.2)
        }.frame(width: w, height: 40).glass(radius: 20, tint: "accent", clip: true)
            .animation(duration: 0.3, curve: "spring")
            .id("install-update").pressScale(1.03)
    }.fillWidth().justify(.center).padding(top: 20, bottom: 20)
    """

    final class FlippedChrome: NSView {
        override var isFlipped: Bool { true }
    }

    final class LegacyConnecting: View {
        let pill: Control
        init(env: LabEnv) {
            pill = Control(frame: NSMakeRect(20, 30, 40, 40))
            super.init(frame: NSRect(origin: .zero, size: MainShellScene.size))
            let glass = LiquidGlassView(frame: pill.bounds, cornerRadius: 20, hasShadow: true, hasBorder: true, tintAlpha: 0.5)
            pill.addSubview(glass)
            let progress = InfiniteProgressView(color: env.palette.text, lineWidth: 2)
            progress.progress = nil
            progress.frame = NSMakeRect(10, 10, 20, 20)
            pill.addSubview(progress)
            addSubview(pill)
        }
        required init?(coder: NSCoder) { nil }
        required init(frame frameRect: NSRect) { fatalError() }
    }

    static let connectingBody = """
    ZStack(alignment: .topLeading) {
        HStack(spacing: 0) {
            ZStack {
                InfiniteProgress(nil, lineWidth: 2).color(.text).frame(width: 20, height: 20)
            }.frame(width: 20, height: 20)
        }.padding(leading: 10, trailing: 2).frame(width: 40, height: 40)
            .glass(radius: 20, tintAlpha: 0.5, shadow: true, border: true)
            .id("connecting")
            .margin(leading: 20, top: 30)
    }.fillWidth().fillHeight()
    """

    final class LegacyShell: View {
        let bg = View()
        let content = View()
        let glass: LiquidGlassView

        init(env: LabEnv, frame: NSRect = NSRect(origin: .zero, size: MainShellScene.size)) {
            glass = MainShellScene.makeShellGlass(frame: NSRect(origin: .zero, size: frame.size), env: env)
            super.init(frame: frame)
            layer?.masksToBounds = false
            bg.backgroundColor = env.palette.background
            bg.layer?.cornerRadius = 20
            bg.layer?.masksToBounds = true
            content.layer?.cornerRadius = 20
            content.layer?.masksToBounds = true
            addSubview(bg)
            addSubview(glass)
            addSubview(content)
            relayout(size: frame.size)
        }

        required init?(coder: NSCoder) { nil }
        required init(frame frameRect: NSRect) { fatalError() }

        func relayout(size: NSSize) {
            setFrameSize(size)
            bg.frame = NSRect(origin: .zero, size: size)
            glass.frame = NSRect(origin: .zero, size: size)
            glass.updateLayout(size: size, transition: .immediate)
            content.frame = NSRect(origin: .zero, size: size)
        }
    }

    final class ShellGlass: LoomNativeControl {
        let glass = LiquidGlassView(frame: .zero, cornerRadius: 20, hasShadow: true, hasBorder: true, tintAlpha: 0, customTint: .white, forceBlur: true)
        var view: NSView { glass }
        func update(_ element: Element, theme: LoomTheme, animated: Bool) {}
    }

    static let shellBody = """
    ZStack(alignment: .topLeading) {
        Rect().background(.background).cornerRadius(20).fillWidth().fillHeight().id("background")
        Media("main-shell-glass").fillWidth().fillHeight().id("glass")
    }.fillWidth().fillHeight()
    """

    private static let cornerCanvasSize = NSSize(width: 400, height: 300)
    private static let cornerShellFrame = NSRect(x: 30, y: 30, width: 340, height: 240)
    private static let cornerBody = """
    ZStack(alignment: .topLeading) {
        Rect().background(.background).cornerRadius(20, curve: "continuous").fillWidth().fillHeight().id("background")
    }.fillWidth().fillHeight()
    """

    private final class PlainLayerView: NSView {
        override func makeBackingLayer() -> CALayer { CALayer() }
    }

    private final class ShellBackdropContainer: NSView {
        override var wantsDefaultClipping: Bool { false }
    }

    private static func makeShellGlass(frame: NSRect, env: LabEnv) -> LiquidGlassView {
        LiquidGlassView(frame: frame, cornerRadius: 20, hasShadow: true, hasBorder: true, tintAlpha: 0, customTint: env.palette.background, forceBlur: true)
    }

    private static func cornerCanvas(_ env: LabEnv) -> LabCanvas {
        let canvas = LabCanvas(frame: NSRect(origin: .zero, size: cornerCanvasSize))
        canvas.wantsLayer = true
        canvas.layer?.backgroundColor = env.palette.grayBackground.cgColor
        return canvas
    }

    private static func legacyCornerBackground(_ env: LabEnv) -> View {
        let view = View(frame: cornerShellFrame)
        view.backgroundColor = env.palette.background
        view.layer?.cornerRadius = 20
        view.layer?.masksToBounds = true
        return view
    }

    private static func cornerVariant(_ name: String, glass: Bool = false, follows: Bool = false, glassFromZero: Bool = false, legacy: @escaping (LabEnv) -> NSView) -> LabVariant {
        LabVariant(
            name: name,
            size: cornerCanvasSize,
            legacy: { env in
                let canvas = cornerCanvas(env)
                canvas.addSubview(legacy(env))
                return canvas
            },
            loom: cornerBody,
            decls: "meta background = \"clear\"\nmeta acceptsFocus = false\nmeta structuralAnimation = 0",
            loomWrap: { loom, env in
                let canvas = cornerCanvas(env)
                loom.hostedViewsFollowScroll = follows
                loom.backgroundToken = "clear"
                loom.theme.colors["background"] = env.palette.background.cgColor
                if glass {
                    let backdrop = ShellBackdropContainer(frame: cornerShellFrame)
                    loom.frame = backdrop.bounds
                    loom.autoresizingMask = [.width, .height]
                    let glassView = makeShellGlass(frame: glassFromZero ? .zero : backdrop.bounds, env: env)
                    backdrop.addSubview(loom)
                    backdrop.addSubview(glassView)
                    glassView.frame = backdrop.bounds
                    glassView.updateLayout(size: backdrop.bounds.size, transition: .immediate)
                    canvas.addSubview(backdrop)
                } else {
                    loom.frame = cornerShellFrame
                    canvas.addSubview(loom)
                }
                return canvas
            }
        )
    }

    static func variants() -> [LabVariant] {
        [
            LabVariant(
                name: "shell",
                size: size,
                legacy: { env in LegacyShell(env: env) },
                loom: shellBody,
                perfLegacyUpdate: { view in
                    guard let view = view as? LegacyShell else { return }
                    for i in 0 ..< 40 {
                        view.relayout(size: NSMakeSize(MainShellScene.size.width - CGFloat(i % 2) * 10, MainShellScene.size.height - CGFloat(i % 2) * 6))
                    }
                },
                perfLoomAction: { lv in
                    for i in 0 ..< 40 {
                        lv.setFrameSize(NSMakeSize(MainShellScene.size.width - CGFloat(i % 2) * 10, MainShellScene.size.height - CGFloat(i % 2) * 6))
                        lv.layoutSubtreeIfNeeded()
                    }
                },
                loomSetup: { lv in
                    lv.media = { element, _ in
                        guard element.style.image == "main-shell-glass" else { return nil }
                        return ShellGlass()
                    }
                }
            ),
            LabVariant(
                name: "update",
                size: size,
                legacy: { env in LegacyUpdate(env: env) },
                loom: updateBody,
                decls: "state compact = false\nstate run = 0\non layout(isCompact) {\n    compact = isCompact\n    run += 0\n}",
                perfLegacyUpdate: { view in (view as? LegacyUpdate)?.relayout(parent: NSMakeSize(400, 100)) },
                perfLoomAction: { lv in
                    for _ in 0 ..< 40 {
                        lv.setFrameSize(NSMakeSize(lv.frame.width, lv.frame.height))
                        lv.setFrameOrigin(NSMakePoint(floor((400 - lv.frame.width) / 2) + lv.frame.minX - floor((400 - lv.frame.width) / 2), lv.frame.minY))
                    }
                }
            ),
            LabVariant(
                name: "update-parity",
                size: parent,
                legacy: { env in
                    let page = updateCanvas(env)
                    let tab = LegacyUpdateTab(env: env)
                    page.addSubview(tab)
                    tab.setFrameSize(NSMakeSize(updateWidth, 40))
                    tab.centerX(y: parent.height - 40 - 60)
                    return page
                },
                loom: updateParityBody,
                decls: "meta background = \"clear\"\nstate w = \(Double(updateWidth))",
                loomWrap: { lv, env in
                    let page = updateCanvas(env)
                    let w = updateWidth
                    let chrome = FlippedChrome(frame: NSMakeRect(floor((parent.width - w) / 2), parent.height - 40 - 60, w, 40))
                    lv.backgroundToken = "clear"
                    lv.frame = NSMakeRect(floor((w - 400) / 2), -20, 400, 80)
                    chrome.addSubview(lv)
                    page.addSubview(chrome)
                    return page
                }
            ),
            LabVariant(
                name: "connecting",
                size: size,
                legacy: { env in LegacyConnecting(env: env) },
                loom: connectingBody,
                perfLegacyUpdate: { view in (view as? LegacyConnecting)?.pill.setFrameOrigin(NSMakePoint(20, 31)) },
                perfLoomAction: { lv in
                    for _ in 0 ..< 40 {
                        lv.setFrameOrigin(NSMakePoint(lv.frame.minX, lv.frame.minY))
                    }
                }
            ),
            cornerVariant("corner-bg", legacy: legacyCornerBackground),
            cornerVariant("corner-bg-transparent") { env in
                let view = legacyCornerBackground(env)
                view.layer?.isOpaque = false
                return view
            },
            cornerVariant("corner-bg-nomask") { env in
                let view = legacyCornerBackground(env)
                view.layer?.masksToBounds = false
                return view
            },
            cornerVariant("corner-bg-calayer") { env in
                let view = PlainLayerView(frame: cornerShellFrame)
                view.wantsLayer = true
                if let layer = view.layer {
                    layer.backgroundColor = env.palette.background.cgColor
                    layer.cornerRadius = 20
                    if #available(macOS 10.15, *) {
                        layer.cornerCurve = .continuous
                    }
                    layer.isOpaque = false
                    layer.masksToBounds = false
                }
                return view
            },
            cornerVariant("corner-glass", glass: true) { env in
                LegacyShell(env: env, frame: cornerShellFrame)
            },
            cornerVariant("corner-bg-native", follows: true, legacy: legacyCornerBackground),
            cornerVariant("corner-glass-zero", glass: true, follows: true, glassFromZero: true) { env in
                LegacyShell(env: env, frame: cornerShellFrame)
            },
            cornerVariant("corner-glass-native", glass: true, follows: true) { env in
                LegacyShell(env: env, frame: cornerShellFrame)
            },
        ]
    }
}
