import AppKit
import SwiftUI
import MetalKit
import QuartzCore

final class Settings: ObservableObject {
    @Published var character = 0
    @Published var direction = 1
    @Published var shape: Float = 1
    @Published var scale: Float = 1
    @Published var grain: Float = 0.3
    @Published var speed: Float = 0.65
    @Published var follow = true
    @Published var airplane = true
    @Published var smile = true
    @Published var paused = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
    @Published var palette = 0
    @Published var error: String?
    weak var renderer: MascotRenderer?

    func reset() {
        character = 0
        direction = 1
        shape = 1
        scale = 1
        grain = 0.3
        speed = 0.65
        follow = true
        airplane = true
        smile = true
        paused = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
        palette = 0
    }

    func export() {
        let panel = NSSavePanel()
        panel.allowedContentTypes = [.png]
        panel.nameFieldStringValue = "Teleharness-mascot.png"
        guard panel.runModal() == .OK, let url = panel.url else { return }
        do {
            try renderer?.snapshot(to: url, transparent: true)
        } catch {
            self.error = error.localizedDescription
        }
    }
}

struct Uniforms {
    var viewport: SIMD4<Float>
    var motion: SIMD4<Float>
    var appearance: SIMD4<Float>
    var options: SIMD4<Float>
    var tint: SIMD4<Float>
    var flightPosition: SIMD4<Float>
    var flightForward: SIMD4<Float>
    var flightRight: SIMD4<Float>
    var flightUp: SIMD4<Float>
}

struct LabError: LocalizedError {
    let message: String
    var errorDescription: String? { message }
}

final class MascotRenderer: NSObject, MTKViewDelegate {
    let device: MTLDevice
    let queue: MTLCommandQueue
    let pipeline: MTLRenderPipelineState
    let settings: Settings
    private var lastFrame = CACurrentMediaTime()
    private var time: Float = 0
    private var flight = FlightSimulation()
    private var gaze = SIMD2<Float>(0,0)
    private var blinkStart: Float = -10
    private var nextBlink: Float = 2.8

    init(settings: Settings) throws {
        guard let device = MTLCreateSystemDefaultDevice(), let queue = device.makeCommandQueue() else {
            throw LabError(message: "Metal недоступен на этом Mac.")
        }
        guard let url = Bundle.module.url(forResource: "Mascot", withExtension: "metal") else {
            throw LabError(message: "Не найден шейдер персонажа.")
        }
        let library = try device.makeLibrary(source: String(contentsOf: url, encoding: .utf8), options: nil)
        let descriptor = MTLRenderPipelineDescriptor()
        descriptor.vertexFunction = library.makeFunction(name: "mascotVertex")
        descriptor.fragmentFunction = library.makeFunction(name: "mascotFragment")
        descriptor.colorAttachments[0].pixelFormat = .bgra8Unorm
        self.device = device
        self.queue = queue
        self.pipeline = try device.makeRenderPipelineState(descriptor: descriptor)
        self.settings = settings
        super.init()
    }

    func mtkView(_ view: MTKView, drawableSizeWillChange size: CGSize) {}

    func draw(in view: MTKView) {
        let now = CACurrentMediaTime()
        let dt = Float(min(max(now-lastFrame,0),0.05))
        lastFrame = now
        guard let window = view.window, window.occlusionState.contains(.visible), view.drawableSize.width > 0, view.drawableSize.height > 0 else { return }
        if !settings.paused {
            time += dt
            flight.advance(delta: dt, speed: settings.speed)
            if time >= nextBlink {
                blinkStart = time
                nextBlink = time + Float.random(in: 2.6...5.2)
            }
        }
        let location = window.convertPoint(fromScreen: NSEvent.mouseLocation)
        let point = view.convert(location, from: nil)
        let dimension = max(min(view.bounds.width,view.bounds.height),1)
        var target = SIMD2<Float>(Float((point.x-view.bounds.midX)/dimension)*2, Float((point.y-view.bounds.midY)/dimension)*2)
        let magnitude = simd_length(target)
        if magnitude > 1 { target /= magnitude }
        if !settings.follow { target = .zero }
        gaze += (target-gaze) * (1-exp(-dt*9))
        guard let drawable = view.currentDrawable, let pass = view.currentRenderPassDescriptor, let command = queue.makeCommandBuffer() else { return }
        encode(pass: pass, command: command, size: view.drawableSize, transparent: false)
        command.present(drawable)
        command.commit()
    }

    func advancePreview(seconds: Float) {
        for _ in 0..<Int(max(0, seconds)*120) {
            time += 1/120
            flight.advance(delta: 1/120, speed: settings.speed)
        }
    }

    func blink() {
        blinkStart = time
    }

    private func uniforms(size: CGSize, transparent: Bool, look: SIMD2<Float>? = nil) -> Uniforms {
        let age = time-blinkStart
        let blink: Float = age >= 0 && age < 0.22 ? 1-sin(age/0.22 * .pi)*0.96 : 1
        let eye = look ?? gaze
        let blue: SIMD4<Float> = settings.character == 0 ? SIMD4(0.62,0.84,0.95,1) : SIMD4(0.55,0.70,0.82,1)
        let color: SIMD4<Float> = settings.palette == 0 ? blue : SIMD4(0.96,0.975,0.985,1)
        let angle: Float = settings.direction == 1 ? .pi / 2 : settings.direction == 2 ? -.pi / 2 : 0
        return Uniforms(viewport: SIMD4(Float(size.width),Float(size.height),time,settings.speed), motion: SIMD4(eye.x,eye.y,blink,0), appearance: SIMD4(settings.shape,settings.scale,settings.grain,angle), options: SIMD4(settings.airplane && settings.character == 1 ? 1:0,settings.smile ? 1:0,settings.character == 0 ? 1:0,transparent ? 1:0), tint: color, flightPosition: SIMD4(flight.position,1), flightForward: SIMD4(flight.forward,0), flightRight: SIMD4(flight.right,0), flightUp: SIMD4(flight.up,0))
    }

    private func encode(pass: MTLRenderPassDescriptor, command: MTLCommandBuffer, size: CGSize, transparent: Bool, look: SIMD2<Float>? = nil) {
        guard let encoder = command.makeRenderCommandEncoder(descriptor: pass) else { return }
        var values = uniforms(size: size, transparent: transparent, look: look)
        encoder.setRenderPipelineState(pipeline)
        encoder.setFragmentBytes(&values, length: MemoryLayout<Uniforms>.stride, index: 0)
        encoder.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: 3)
        encoder.endEncoding()
    }

    func snapshot(to url: URL, transparent: Bool, look: SIMD2<Float>? = nil) throws {
        let size = 1024
        let descriptor = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .bgra8Unorm, width: size, height: size, mipmapped: false)
        descriptor.storageMode = .shared
        descriptor.usage = [.renderTarget]
        guard let texture = device.makeTexture(descriptor: descriptor), let command = queue.makeCommandBuffer() else {
            throw LabError(message: "Не удалось создать изображение.")
        }
        let pass = MTLRenderPassDescriptor()
        pass.colorAttachments[0].texture = texture
        pass.colorAttachments[0].loadAction = .clear
        pass.colorAttachments[0].storeAction = .store
        encode(pass: pass, command: command, size: CGSize(width: size,height: size), transparent: transparent, look: look)
        command.commit()
        command.waitUntilCompleted()
        if let error = command.error { throw error }
        var bytes = [UInt8](repeating: 0, count: size*size*4)
        bytes.withUnsafeMutableBytes { texture.getBytes($0.baseAddress!, bytesPerRow: size*4, from: MTLRegionMake2D(0,0,size,size), mipmapLevel: 0) }
        let data = Data(bytes)
        guard let provider = CGDataProvider(data: data as CFData), let cg = CGImage(width: size, height: size, bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: size*4, space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.premultipliedFirst.rawValue).union(.byteOrder32Little), provider: provider, decode: nil, shouldInterpolate: true, intent: .defaultIntent), let png = NSBitmapImageRep(cgImage: cg).representation(using: .png, properties: [:]) else {
            throw LabError(message: "Не удалось сохранить PNG.")
        }
        try png.write(to: url)
    }
}

final class MascotView: MTKView {
    override func mouseDown(with event: NSEvent) {
        (delegate as? MascotRenderer)?.blink()
    }
}

struct MetalCanvas: NSViewRepresentable {
    @ObservedObject var settings: Settings

    func makeCoordinator() -> Coordinator { Coordinator() }

    func makeNSView(context: Context) -> MTKView {
        let view = MascotView()
        do {
            let renderer = try MascotRenderer(settings: settings)
            context.coordinator.renderer = renderer
            settings.renderer = renderer
            view.device = renderer.device
            view.colorPixelFormat = .bgra8Unorm
            view.preferredFramesPerSecond = 60
            view.delegate = renderer
        } catch {
            DispatchQueue.main.async { settings.error = error.localizedDescription }
        }
        return view
    }

    func updateNSView(_ view: MTKView, context: Context) {}

    final class Coordinator {
        var renderer: MascotRenderer?
    }
}

struct LabView: View {
    @StateObject var settings = Settings()

    var body: some View {
        HStack(spacing: 0) {
            ZStack(alignment: .bottomLeading) {
                MetalCanvas(settings: settings)
                VStack(alignment: .leading, spacing: 6) {
                    Text("TELEHARNESS").font(.system(size: 11, weight: .semibold, design: .monospaced)).tracking(3).foregroundStyle(.white.opacity(0.45))
                    Text(settings.character == 0 ? "Gramy · бумажный друг" : "Маленький помощник").font(.system(size: 22, weight: .medium)).foregroundStyle(.white.opacity(0.85))
                    Text("Следит за курсором · Нажмите, чтобы моргнуть").font(.system(size: 12)).foregroundStyle(.white.opacity(0.4))
                }
                .padding(28)
                .allowsHitTesting(false)
            }
            .frame(minWidth: 500, minHeight: 520)
            VStack(alignment: .leading, spacing: 16) {
                VStack(alignment: .leading, spacing: 5) {
                    Text("Mascot Lab").font(.title2.weight(.semibold))
                    Text("Форма, характер и движение").font(.caption).foregroundStyle(.secondary)
                }
                Picker("Персонаж", selection: $settings.character) {
                    Text("Самолётик").tag(0)
                    Text("Кубик").tag(1)
                }.pickerStyle(.segmented)
                Picker("Цвет", selection: $settings.palette) {
                    Text(settings.character == 0 ? "Два цвета" : "Голубой").tag(0)
                    Text("Молочный").tag(1)
                }.pickerStyle(.segmented)
                if settings.character == 0 {
                    Picker("Носик", selection: $settings.direction) {
                        Text("Вправо").tag(0)
                        Text("Вверх").tag(1)
                        Text("Вниз").tag(2)
                    }.pickerStyle(.segmented)
                } else {
                    control("Круг → скруглённый квадрат", value: $settings.shape, range: 0...1)
                }
                control("Размер", value: $settings.scale, range: 0.65...1.15)
                control("Зернистость", value: $settings.grain, range: 0...1)
                Divider()
                Toggle("Глаза следят за мышью", isOn: $settings.follow)
                if settings.character == 1 {
                    Toggle("Самолётик вокруг", isOn: $settings.airplane)
                }
                control("Темп движения", value: $settings.speed, range: 0.15...1.5)
                Toggle("Улыбка", isOn: $settings.smile)
                Toggle("Пауза анимации", isOn: $settings.paused)
                Spacer(minLength: 8)
                Button("Сохранить PNG", action: settings.export).buttonStyle(.borderedProminent).controlSize(.large).frame(maxWidth: .infinity)
                Button("Сбросить настройки", action: settings.reset).buttonStyle(.plain).foregroundStyle(.secondary)
            }
            .padding(24)
            .frame(width: 290)
            .background(Color(nsColor: .windowBackgroundColor))
        }
        .preferredColorScheme(.dark)
        .alert("Не удалось выполнить действие", isPresented: Binding(get: { settings.error != nil }, set: { if !$0 { settings.error = nil } })) {
            Button("OK") { settings.error = nil }
        } message: { Text(settings.error ?? "") }
    }

    private func control(_ label: String, value: Binding<Float>, range: ClosedRange<Float>) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(label).font(.caption).foregroundStyle(.secondary)
            Slider(value: value, in: range)
        }
    }
}

final class AppDelegate: NSObject, NSApplicationDelegate {
    var window: NSWindow?

    func applicationDidFinishLaunching(_ notification: Notification) {
        let window = NSWindow(contentRect: NSRect(x: 0,y: 0,width: 1000,height: 680), styleMask: [.titled,.closable,.miniaturizable,.resizable], backing: .buffered, defer: false)
        window.title = "Teleharness · Mascot Lab"
        window.contentView = NSHostingView(rootView: LabView())
        window.minSize = NSSize(width: 840,height: 650)
        window.center()
        window.makeKeyAndOrderFront(nil)
        self.window = window
        NSApp.activate(ignoringOtherApps: true)
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { true }
}

let args = CommandLine.arguments
if let index = args.firstIndex(of: "--snapshot"), args.count > index+1 {
    do {
        let settings = Settings()
        if args.contains("--cube") { settings.character = 1 }
        if args.contains("--right") { settings.direction = 0 }
        if args.contains("--up") { settings.direction = 1 }
        if args.contains("--down") { settings.direction = 2 }
        if args.contains("--milk") { settings.palette = 1 }
        let renderer = try MascotRenderer(settings: settings)
        if let t = args.firstIndex(of: "--time"), args.count > t+1, let seconds = Float(args[t+1]) { renderer.advancePreview(seconds: min(seconds,60)) }
        let look = SIMD2<Float>(args.contains("--look-left") ? -1 : args.contains("--look-right") ? 1 : 0,0)
        try renderer.snapshot(to: URL(fileURLWithPath: args[index+1]), transparent: args.contains("--transparent"), look: look)
        print("Rendered \(args[index+1])")
    } catch {
        fputs("\(error.localizedDescription)\n", stderr)
        exit(1)
    }
} else {
    let app = NSApplication.shared
    let delegate = AppDelegate()
    app.setActivationPolicy(.regular)
    app.delegate = delegate
    let menu = NSMenu()
    let item = NSMenuItem()
    menu.addItem(item)
    let applicationMenu = NSMenu()
    applicationMenu.addItem(withTitle: "Завершить Mascot Lab", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
    item.submenu = applicationMenu
    app.mainMenu = menu
    app.run()
}
