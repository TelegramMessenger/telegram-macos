import AppKit
import AVFoundation
import CoreImage
import Metal
import QuartzCore
@testable import DuckKit
@testable import Legacy

let arguments = CommandLine.arguments
let here = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
let resources = here.appendingPathComponent("../../packages/AIAssistantUI/Sources/AIAssistantUI/Resources/Duck").standardized
let output = URL(fileURLWithPath: arguments.count > 1 ? arguments[1] : here.appendingPathComponent("frames").path)
try? FileManager.default.createDirectory(at: output, withIntermediateDirectories: true)
let space = CGColorSpace(name: CGColorSpace.sRGB)!
AIDuckSprites.shared.bundle = Bundle(path: resources.deletingLastPathComponent().path) ?? .main

func write(_ image: CGImage, _ name: String) {
    let url = output.appendingPathComponent(name)
    let destination = CGImageDestinationCreateWithURL(url as CFURL, "public.png" as CFString, 1, nil)!
    CGImageDestinationAddImage(destination, image, nil)
    CGImageDestinationFinalize(destination)
    print("WROTE", url.path)
}

func bitmap(_ width: Int, _ height: Int) -> CGContext {
    return CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0, space: space, bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue)!
}

func still(_ name: String) -> CGImage? {
    return AIDuckSprites.image(resources.appendingPathComponent("\(name).png"))
}

func decodeClip(_ url: URL) -> [CGImage] {
    let asset = AVURLAsset(url: url)
    guard let track = asset.tracks(withMediaType: .video).first, let reader = try? AVAssetReader(asset: asset) else {
        return []
    }
    let output = AVAssetReaderTrackOutput(track: track, outputSettings: [kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA])
    reader.add(output)
    reader.startReading()
    var frames: [CGImage] = []
    while let sample = output.copyNextSampleBuffer() {
        guard let buffer = CMSampleBufferGetImageBuffer(sample) else { continue }
        CVPixelBufferLockBaseAddress(buffer, .readOnly)
        let context = CGContext(data: CVPixelBufferGetBaseAddress(buffer), width: CVPixelBufferGetWidth(buffer), height: CVPixelBufferGetHeight(buffer), bitsPerComponent: 8, bytesPerRow: CVPixelBufferGetBytesPerRow(buffer), space: space, bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue)!
        if let image = context.makeImage() {
            frames.append(image)
        }
        CVPixelBufferUnlockBaseAddress(buffer, .readOnly)
    }
    return frames
}

func bytes(_ image: CGImage) -> [UInt8] {
    let context = bitmap(image.width, image.height)
    context.draw(image, in: CGRect(x: 0, y: 0, width: image.width, height: image.height))
    let pointer = context.data!.assumingMemoryBound(to: UInt8.self)
    return Array(UnsafeBufferPointer(start: pointer, count: context.bytesPerRow * image.height))
}

func difference(_ a: CGImage, _ b: CGImage) -> Int {
    let x = bytes(a), y = bytes(b)
    guard x.count == y.count else { return Int.max }
    var changed = 0
    for k in stride(from: 0, to: x.count, by: 4) where abs(Int(x[k]) - Int(y[k])) > 6 || abs(Int(x[k + 3]) - Int(y[k + 3])) > 6 {
        changed += 1
    }
    return changed
}

func avatar(_ letter: String, _ hue: CGFloat) -> CGImage {
    let side = 60
    let context = bitmap(side, side)
    let top = NSColor(hue: hue.truncatingRemainder(dividingBy: 1), saturation: 0.55, brightness: 0.95, alpha: 1).cgColor
    let bottom = NSColor(hue: hue.truncatingRemainder(dividingBy: 1), saturation: 0.75, brightness: 0.75, alpha: 1).cgColor
    let gradient = CGGradient(colorsSpace: space, colors: [top, bottom] as CFArray, locations: [0, 1])!
    context.drawLinearGradient(gradient, start: CGPoint(x: 0, y: CGFloat(side)), end: .zero, options: [])
    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = NSGraphicsContext(cgContext: context, flipped: false)
    let text = NSAttributedString(string: letter, attributes: [.font: NSFont.systemFont(ofSize: 26, weight: .semibold), .foregroundColor: NSColor.white])
    let size = text.size()
    text.draw(at: NSPoint(x: (CGFloat(side) - size.width) / 2, y: (CGFloat(side) - size.height) / 2))
    NSGraphicsContext.restoreGraphicsState()
    return context.makeImage()!
}

let letters = ["T", "A", "M", "K", "P", "R", "S", "D"]
func image(for id: Int64) -> CGImage {
    return avatar(letters[Int(id) % letters.count], CGFloat(id) * 0.17 + 0.55)
}

final class Stage {
    let device = MTLCreateSystemDefaultDevice()!
    lazy var queue = device.makeCommandQueue()!
    let size: CGSize
    let scale: CGFloat = 2
    let root = CALayer()
    let content = CALayer()
    let texture: MTLTexture
    var renderer: CARenderer!
    var clock = CACurrentMediaTime()

    init(size: CGSize, dark: Bool = true) {
        self.size = size
        let descriptor = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .bgra8Unorm, width: Int(size.width * scale), height: Int(size.height * scale), mipmapped: false)
        descriptor.usage = [.renderTarget, .shaderRead]
        descriptor.storageMode = .private
        texture = device.makeTexture(descriptor: descriptor)!
        renderer = CARenderer(mtlTexture: texture, options: [kCARendererMetalCommandQueue as String: queue, kCARendererColorSpace as String: space])
        root.bounds = CGRect(x: 0, y: 0, width: size.width * scale, height: size.height * scale)
        root.anchorPoint = .zero
        root.position = .zero
        let background = CAGradientLayer()
        background.frame = root.bounds
        background.colors = dark ? [CGColor(red: 0.10, green: 0.11, blue: 0.14, alpha: 1), CGColor(red: 0.18, green: 0.20, blue: 0.26, alpha: 1)] : [CGColor(red: 0.93, green: 0.94, blue: 0.97, alpha: 1), CGColor(red: 0.80, green: 0.85, blue: 0.93, alpha: 1)]
        root.addSublayer(background)
        content.bounds = CGRect(origin: .zero, size: size)
        content.anchorPoint = .zero
        content.position = .zero
        content.setAffineTransform(CGAffineTransform(scaleX: scale, y: scale))
        root.addSublayer(content)
        renderer.layer = root
        renderer.bounds = root.bounds
        CATransaction.flush()
        draw()
    }

    func draw(advancing elapsed: Double = 0) {
        clock += elapsed
        CATransaction.flush()
        renderer.beginFrame(atTime: clock, timeStamp: nil)
        renderer.addUpdate(renderer.bounds)
        renderer.render()
        renderer.endFrame()
        let fence = queue.makeCommandBuffer()!
        fence.commit()
        fence.waitUntilCompleted()
    }

    func snapshot() -> CGImage {
        let bytesPerRow = texture.width * 4
        let length = bytesPerRow * texture.height
        let buffer = device.makeBuffer(length: length, options: .storageModeShared)!
        let commands = queue.makeCommandBuffer()!
        let blit = commands.makeBlitCommandEncoder()!
        blit.copy(from: texture, sourceSlice: 0, sourceLevel: 0, sourceOrigin: MTLOrigin(x: 0, y: 0, z: 0), sourceSize: MTLSize(width: texture.width, height: texture.height, depth: 1), to: buffer, destinationOffset: 0, destinationBytesPerRow: bytesPerRow, destinationBytesPerImage: length)
        blit.endEncoding()
        commands.commit()
        commands.waitUntilCompleted()
        let context = bitmap(texture.width, texture.height)
        let target = context.data!
        for row in 0 ..< texture.height {
            memcpy(target.advanced(by: row * context.bytesPerRow), buffer.contents().advanced(by: (texture.height - 1 - row) * bytesPerRow), bytesPerRow)
        }
        return context.makeImage()!
    }
}

func label(_ image: CGImage, _ text: String) -> CGImage {
    let context = bitmap(image.width, image.height)
    context.draw(image, in: CGRect(x: 0, y: 0, width: image.width, height: image.height))
    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = NSGraphicsContext(cgContext: context, flipped: false)
    NSAttributedString(string: text, attributes: [.font: NSFont.monospacedSystemFont(ofSize: 18, weight: .medium), .foregroundColor: NSColor(white: 1, alpha: 0.85)]).draw(at: NSPoint(x: 10, y: 8))
    NSGraphicsContext.restoreGraphicsState()
    return context.makeImage()!
}

func sheet(_ images: [CGImage], columns: Int) -> CGImage {
    let width = images[0].width
    let height = images[0].height
    let rows = (images.count + columns - 1) / columns
    let context = bitmap(width * columns, height * rows)
    for (index, image) in images.enumerated() {
        let column = index % columns
        let row = rows - 1 - index / columns
        context.draw(image, in: CGRect(x: column * width, y: row * height, width: width, height: height))
    }
    return context.makeImage()!
}

final class Scene {
    let stage: Stage
    let group = CALayer()
    let duck = CALayer()
    let renderer = AIDuckChatBubbleRenderer()
    let bubble = CALayer()

    init(size: CGSize, duckAt center: CGPoint, members: [Int64], busy: Bool = false, pose: String = "duck-blue-chat") {
        stage = Stage(size: size)
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        group.frame = stage.content.bounds
        stage.content.addSublayer(group)
        bubble.frame = group.bounds
        bubble.addSublayer(renderer.back)
        bubble.addSublayer(renderer.front)
        renderer.back.frame = bubble.bounds
        renderer.front.frame = bubble.bounds
        group.addSublayer(bubble)
        duck.bounds = CGRect(x: 0, y: 0, width: 121, height: 121)
        duck.position = center
        duck.contents = still(pose)
        duck.contentsGravity = .resizeAspect
        group.addSublayer(duck)
        for id in members {
            renderer.setImage(image(for: id), for: id)
        }
        renderer.configure(members: members, duckCenter: center, duckRadius: 26, bounds: group.bounds, busy: busy)
        renderer.setContentsScale(2)
        CATransaction.commit()
    }

    func moveDuck(_ center: CGPoint) {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        duck.position = center
        CATransaction.commit()
        renderer.move(duckCenter: center, bounds: group.bounds)
    }

    func tick(_ dt: Double) {
        renderer.advance(dt)
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        bubble.zPosition = (renderer.physics?.front ?? false) ? 1 : -1
        CATransaction.commit()
    }

    func shot(_ text: String) -> CGImage {
        stage.draw(advancing: 0)
        return label(stage.snapshot(), text)
    }
}

func clips() {
    for name in ["blue-chat", "blue-laptop", "blue-detective", "clear-chat", "clear-laptop", "clear-detective"] {
        let frames = decodeClip(resources.appendingPathComponent("duck-\(name).mov"))
        let layout = AIDuckClipLayout.of(name)
        var distinct = 0
        for index in 1 ..< frames.count where difference(frames[index - 1], frames[index]) > 10 {
            distinct += 1
        }
        print("CLIP", name, "frames", frames.count, "layout", layout.count, "size", frames.first?.width ?? 0, "distinct consecutive", distinct, "of", frames.count - 1)
        if name == "blue-laptop" {
            let start = layout.loopForward.lowerBound + 30
            let run = (0 ..< 12).map { frames[start + $0] }
            let cell = 128
            let context = bitmap(cell * run.count, cell)
            context.setFillColor(CGColor(gray: 0.12, alpha: 1))
            context.fill(CGRect(x: 0, y: 0, width: cell * run.count, height: cell))
            for (index, frame) in run.enumerated() {
                context.draw(frame, in: CGRect(x: index * cell, y: 0, width: cell, height: cell))
            }
            write(context.makeImage()!, "clip-laptop-12-consecutive-60fps.png")
        }
    }
}

func orbit() {
    let scene = Scene(size: CGSize(width: 260, height: 170), duckAt: CGPoint(x: 130, y: 85), members: [1, 2, 3])
    var shots: [CGImage] = []
    let dt = 1.0 / 60
    for step in 0 ..< 60 * 14 {
        scene.tick(dt)
        if step % 70 == 0, let physics = scene.renderer.physics {
            shots.append(scene.shot(String(format: "t %.1fs %@ s%.2f", Double(step) * dt, physics.front ? "front" : "behind", physics.scale)))
        }
    }
    write(sheet(shots, columns: 4), "orbit.png")
    let edge = Scene(size: CGSize(width: 260, height: 170), duckAt: CGPoint(x: 34, y: 85), members: [1, 2])
    var edgeShots: [CGImage] = []
    for step in 0 ..< 60 * 14 {
        edge.tick(dt)
        if step % 105 == 0, let physics = edge.renderer.physics {
            edgeShots.append(edge.shot(String(format: "edge %.1fs %@", Double(step) * dt, physics.front ? "front" : "behind")))
        }
    }
    write(sheet(edgeShots, columns: 4), "orbit-edge.png")
    for count in [1, 2, 3, 5] {
        let layout = AIDuckBubblePhysics.Layout.make(count: count, core: false)
        let busy = AIDuckBubblePhysics.Layout.make(count: count, core: true)
        print("SIZE", count, "avatars: bubble ⌀", Int(layout.bubble * 2), "avatar ⌀", String(format: "%.1f", layout.avatar * 2), "| busy bubble ⌀", Int(busy.bubble * 2), "avatar ⌀", String(format: "%.1f", busy.avatar * 2), "core ⌀", Int(busy.core * 2), "| duck body ⌀ 52")
    }
}

func water() {
    let scene = Scene(size: CGSize(width: 260, height: 170), duckAt: CGPoint(x: 150, y: 85), members: [1, 2, 3, 4])
    let dt = 1.0 / 60
    var drift: [CGImage] = []
    var trace: [[CGPoint]] = []
    for step in 0 ..< 60 * 6 {
        scene.tick(dt)
        if step % 30 == 0 {
            drift.append(scene.shot(String(format: "drift %.1fs", Double(step) * dt)))
            trace.append(scene.renderer.physics!.avatars.map(\.position))
        }
    }
    write(sheet(drift, columns: 4), "water-drift.png")
    let speeds = zip(trace.dropFirst(), trace).map { pair in zip(pair.0, pair.1).map { hypot($0.x - $1.x, $0.y - $1.y) / 0.5 }.max() ?? 0 }
    print("WATER drift local speed pt/s max", String(format: "%.1f", speeds.max() ?? 0), "mean", String(format: "%.1f", speeds.reduce(0, +) / CGFloat(max(1, speeds.count))))
    var drag: [CGImage] = []
    let start = CGPoint(x: 150, y: 85)
    for step in 0 ..< 90 {
        let t = Double(step) * dt
        let x = t < 0.25 ? 150 - 300 * t : 75
        scene.moveDuck(CGPoint(x: x, y: start.y))
        scene.tick(dt)
        if step % 6 == 0 {
            drag.append(scene.shot(String(format: "drag %.2fs", t)))
        }
    }
    write(sheet(drag, columns: 5), "water-drag.png")
}

func dragPath(_ step: Int) -> CGPoint {
    let t = Double(step) / 60
    var x = 200 + 120 * sin(t * 9)
    let y = 120 + 60 * sin(t * 13)
    if step >= 60 && step < 66 {
        x += Double(step - 60) * 60
    }
    if step >= 80 {
        x += 160
    }
    return CGPoint(x: min(380, max(20, x)), y: y)
}

func fastDrag() {
    let dt = 1.0 / 60
    let scene = Scene(size: CGSize(width: 400, height: 240), duckAt: dragPath(0), members: [1, 2, 3])
    var shots: [CGImage] = []
    var worstJump: CGFloat = 0
    var tangled = 0
    var escaped = 0
    var previous = scene.renderer.physics!.nodes.map(\.position)
    for step in 0 ..< 120 {
        scene.moveDuck(dragPath(step))
        scene.tick(dt)
        let physics = scene.renderer.physics!
        let nodes = physics.nodes.map(\.position)
        worstJump = max(worstJump, zip(previous, nodes).map { hypot($1.x - $0.x, $1.y - $0.y) }.max() ?? 0)
        previous = nodes
        tangled += physics.isTangled ? 1 : 0
        escaped += physics.avatarScreenPositions.filter { !physics.contains($0) }.count
        if step >= 54 && step < 102 && step % 4 == 0 {
            shots.append(scene.shot("new \(step)"))
        }
    }
    print("FASTDRAG new: tangled frames", tangled, "escaped avatar-frames", escaped, "max substeps", scene.renderer.physics!.maxStep, "max node move per frame", Int(worstJump))
    write(sheet(shots, columns: 4), "fastdrag-new.png")

    let legacyStage = Stage(size: CGSize(width: 400, height: 240))
    let legacy = LegacyBubbleLayer()
    let duck = CALayer()
    CATransaction.begin()
    CATransaction.setDisableActions(true)
    legacy.frame = legacyStage.content.bounds
    legacyStage.content.addSublayer(legacy)
    duck.bounds = CGRect(x: 0, y: 0, width: 84, height: 84)
    duck.contents = still("duck-blue-chat")
    duck.contentsGravity = .resizeAspect
    legacyStage.content.addSublayer(duck)
    legacy.configure(duckCenter: dragPath(0), duckRadius: 30, images: [image(for: 1), image(for: 2), image(for: 3)], preferredAngle: .pi * 0.25)
    legacy.setContentsScale(2)
    CATransaction.commit()
    var legacyShots: [CGImage] = []
    var tangles = 0
    var legacyEscaped = 0
    for step in 0 ..< 120 {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        duck.position = dragPath(step)
        CATransaction.commit()
        legacy.move(duckCenter: dragPath(step))
        legacy.advance(dt)
        if let physics = legacy.physics {
            tangles += physics.isTangled ? 1 : 0
            legacyEscaped += physics.bodies.filter { !physics.contains($0.position) }.count
        }
        if step >= 54 && step < 102 && step % 4 == 0 {
            legacyStage.draw()
            legacyShots.append(label(legacyStage.snapshot(), "legacy \(step)"))
        }
    }
    print("FASTDRAG legacy: tangled frames", tangles, "escaped avatar-frames", legacyEscaped, "ring rebuilds", legacy.physics?.untangled ?? 0)
    write(sheet(legacyShots, columns: 4), "fastdrag-legacy.png")
}

func chatSwitch() {
    let scene = Scene(size: CGSize(width: 260, height: 170), duckAt: CGPoint(x: 150, y: 85), members: [1, 2])
    let dt = 1.0 / 60
    for _ in 0 ..< 120 {
        scene.tick(dt)
    }
    var shots: [CGImage] = [scene.shot("2 avatars")]
    scene.renderer.setImage(image(for: 3), for: 3)
    scene.renderer.configure(members: [1, 2, 3], duckCenter: CGPoint(x: 150, y: 85), duckRadius: 26, bounds: scene.group.bounds, busy: false)
    for step in 1 ... 48 {
        scene.tick(dt)
        if [3, 8, 14, 22, 32, 48].contains(step) {
            shots.append(scene.shot(String(format: "+1 %.2fs", Double(step) * dt)))
        }
    }
    for id: Int64 in [5, 6, 7] {
        scene.renderer.setImage(image(for: id), for: id)
    }
    scene.renderer.configure(members: [5, 6, 7], duckCenter: CGPoint(x: 150, y: 85), duckRadius: 26, bounds: scene.group.bounds, busy: false)
    for step in 1 ... 60 {
        scene.tick(dt)
        if [3, 8, 14, 22, 32, 44, 60].contains(step) {
            shots.append(scene.shot(String(format: "swap %.2fs", Double(step) * dt)))
        }
    }
    scene.renderer.setOverflow(3)
    scene.renderer.configure(members: [5, 6, AIDuckChatBubbleRenderer.overflowId], duckCenter: CGPoint(x: 150, y: 85), duckRadius: 26, bounds: scene.group.bounds, busy: false)
    for step in 1 ... 60 {
        scene.tick(dt)
        if [14, 60].contains(step) {
            shots.append(scene.shot(String(format: "5 → 2 + bead %.2fs", Double(step) * dt)))
        }
    }
    write(sheet(shots, columns: 4), "switch.png")
}

func morph() {
    let size = CGSize(width: 300, height: 360)
    let duckCenter = CGPoint(x: 230, y: 60)
    let collapsed = CGRect(x: duckCenter.x - 26, y: duckCenter.y - 26, width: 52, height: 52)
    let open = CGRect(x: 20, y: 100, width: 220, height: 240)
    var shots: [CGImage] = []
    for opening in [true, false] {
        let plan = AIFloatingMorphPlan(from: AIFloatingMorphState(rect: opening ? collapsed : open, cornerRadius: opening ? 26 : 18, openness: opening ? 0 : 1), to: AIFloatingMorphState(rect: opening ? open : collapsed, cornerRadius: opening ? 18 : 26, openness: opening ? 1 : 0), expanding: opening)
        let stage = Stage(size: size)
        let panel = CALayer()
        let header = CALayer()
        let duck = CALayer()
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        panel.backgroundColor = CGColor(red: 0.16, green: 0.17, blue: 0.21, alpha: 0.96)
        panel.borderColor = CGColor(gray: 1, alpha: 0.12)
        panel.borderWidth = 1
        panel.masksToBounds = true
        header.backgroundColor = CGColor(red: 0.3, green: 0.5, blue: 0.9, alpha: 0.6)
        panel.addSublayer(header)
        stage.content.addSublayer(panel)
        duck.bounds = CGRect(x: 0, y: 0, width: 121, height: 121)
        duck.position = duckCenter
        duck.contents = still("duck-blue-chat")
        duck.contentsGravity = .resizeAspect
        stage.content.addSublayer(duck)
        CATransaction.commit()
        for fraction in [0.0, 0.08, 0.16, 0.28, 0.45, 0.7, 1.0] {
            let state = plan.state(at: plan.duration * fraction)
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            panel.frame = state.rect
            panel.cornerRadius = state.cornerRadius
            panel.opacity = Float(AIFloatingMorphPlan.glassOpacity(state.openness))
            header.frame = CGRect(x: 0, y: state.rect.height - 34, width: state.rect.width, height: 34)
            header.opacity = Float(AIFloatingMorphPlan.contentOpacity(state.openness))
            duck.opacity = Float(AIFloatingMorphPlan.duckOpacity(state.openness))
            let scale = AIFloatingMorphPlan.duckScale(state.openness)
            duck.setAffineTransform(CGAffineTransform(scaleX: scale, y: scale))
            CATransaction.commit()
            stage.draw()
            shots.append(label(stage.snapshot(), String(format: "%@ o=%.2f", opening ? "open" : "close", state.openness)))
        }
    }
    write(sheet(shots, columns: 7), "morph-duck.png")

    let dt = 1.0 / 60
    let settled: [Int64: CGRect] = [1: CGRect(x: 86, y: 302, width: 32, height: 32), 2: CGRect(x: 52, y: 302, width: 32, height: 32), 3: CGRect(x: 69, y: 302, width: 32, height: 32)]
    for live in [false, true] {
        let scene = Scene(size: size, duckAt: duckCenter, members: [1, 2, 3])
        for _ in 0 ..< 60 * 3 {
            scene.tick(dt)
        }
        var clock = 0.0
        var flight: [CGImage] = [scene.shot("before open")]
        let frames = scene.renderer.avatarFrames()
        func target(_ id: Int64) -> CGRect {
            let early = settled[id]!.offsetBy(dx: -16, dy: 0)
            return live ? (clock < 0.1 ? early : settled[id]!) : early
        }
        let ids = scene.renderer.members
        scene.renderer.morphMembrane(opening: true, capsule: { ids.dropFirst().reduce(target(ids[0])) { $0.union(target($1)) } }, fallback: settled[1]!, duration: 0.42 + 0.06, now: clock)
        var landed = 0
        for (index, id) in ids.enumerated() {
            scene.renderer.fly(id, from: frames[id]!, to: { target(id) }, fallback: target(id), duration: 0.42, delay: Double(index) * 0.03, holds: true, now: clock) {
                landed += 1
                if landed == ids.count {
                    scene.renderer.popMembrane()
                }
            }
        }
        for step in 1 ... 45 {
            clock = Double(step) * dt
            scene.renderer.advanceFlights(clock)
            scene.stage.draw(advancing: dt)
            if [5, 10, 15, 20, 25, 29, 33, 37, 45].contains(step) {
                let image = scene.stage.snapshot()
                let context = bitmap(image.width, image.height)
                context.draw(image, in: CGRect(x: 0, y: 0, width: image.width, height: image.height))
                context.setStrokeColor(CGColor(red: 1, green: 0.4, blue: 0.3, alpha: 0.9))
                context.setLineWidth(2)
                for rect in settled.values {
                    context.strokeEllipse(in: CGRect(x: rect.minX * 2, y: rect.minY * 2, width: rect.width * 2, height: rect.height * 2))
                }
                flight.append(label(context.makeImage()!, String(format: "%@ %.2fs", live ? "live target" : "fixed target", clock)))
            }
        }
        let error = scene.renderer.members.map { id -> CGFloat in
            let frame = scene.renderer.avatarFrames()[id]!
            return abs(frame.midX - settled[id]!.midX)
        }.max() ?? 0
        print("FIRST OPEN", live ? "live target" : "fixed target", "lands", String(format: "%.1f", error), "pt from the settled header avatars;", landed, "of 3 handed off")
        write(sheet(flight, columns: 5), live ? "morph-first-open-live.png" : "morph-first-open-fixed.png")
    }

    for busy in [false, true] {
        let back = Scene(size: size, duckAt: duckCenter, members: [1, 2, 3], busy: busy)
        var emerge: [CGImage] = []
        let landing = back.renderer.avatarFrames()
        var clock = 0.0
        var resumed = 0
        let union = settled.values.dropFirst().reduce(settled.values.first!) { $0.union($1) }
        let duration = 0.46 + AIDuckChatBubbleRenderer.gather + 0.06
        back.renderer.morphMembrane(opening: false, capsule: { union }, fallback: union, duration: duration, now: clock)
        for (index, id) in back.renderer.members.enumerated() {
            let to = landing[id]!
            back.renderer.fly(id, from: settled[id]!, to: { to }, fallback: to, duration: 0.46, delay: AIDuckChatBubbleRenderer.gather + Double(index) * 0.03, holds: false, now: clock) {
                resumed += 1
            }
        }
        var sizes: [CGFloat] = []
        var step = 0
        var after = 0
        while after < 5 {
            step += 1
            clock = Double(step) * dt
            let flying = back.renderer.isMorphing || resumed < 3
            if flying {
                back.renderer.advanceFlights(clock)
            } else {
                back.tick(dt)
                after += 1
            }
            back.stage.draw(advancing: dt)
            let width = back.renderer.membraneBounds.width
            sizes.append(width)
            let late = clock >= duration - 0.06
            if [2, 6, 10, 14, 18, 24, 30].contains(step) || late && step % 2 == 0 || !flying {
                emerge.append(label(back.stage.snapshot(), String(format: "%@%.2fs ⌀%.1f", flying ? "" : "after ", clock, width)))
            }
        }
        let jumps = zip(sizes, sizes.dropFirst()).map { abs($1 - $0) }
        let tail = Array(jumps.suffix(8))
        print("MORPH close", busy ? "busy" : "idle", "last frames ⌀", sizes.suffix(9).map { String(format: "%.2f", $0) }.joined(separator: " "), "largest step over the landing", String(format: "%.2f", tail.max() ?? 0))
        write(sheet(emerge, columns: 6), busy ? "morph-bubble-close-busy.png" : "morph-bubble-close.png")
    }
}

struct PixelDelta {
    let mean: Double
    let p99: Double
    let heat: CGImage
}

func pixelDelta(_ a: CGImage, _ b: CGImage) -> PixelDelta {
    let x = bytes(a), y = bytes(b)
    let width = a.width, height = a.height
    let row = x.count / height
    var values: [Int] = []
    values.reserveCapacity(width * height)
    let heat = bitmap(width, height)
    let target = heat.data!.assumingMemoryBound(to: UInt8.self)
    var sum = 0
    for py in 0 ..< height {
        for px in 0 ..< width {
            let i = py * row + px * 4
            let d = max(abs(Int(x[i]) - Int(y[i])), abs(Int(x[i + 1]) - Int(y[i + 1])), abs(Int(x[i + 2]) - Int(y[i + 2])), abs(Int(x[i + 3]) - Int(y[i + 3])))
            values.append(d)
            sum += d
            let o = py * heat.bytesPerRow + px * 4
            let v = UInt8(min(255, d * 8))
            target[o] = v / 4
            target[o + 1] = v / 4
            target[o + 2] = v
            target[o + 3] = 255
        }
    }
    values.sort()
    let p99 = Double(values[min(values.count - 1, Int(Double(values.count) * 0.995))])
    return PixelDelta(mean: Double(sum) / Double(values.count), p99: p99, heat: heat.makeImage()!)
}

func handoff(_ name: String, legacyZ: Bool) {
    let size = CGSize(width: 300, height: 360)
    let duckCenter = CGPoint(x: 230, y: 60)
    let settled: [Int64: CGRect] = [1: CGRect(x: 86, y: 302, width: 32, height: 32), 2: CGRect(x: 52, y: 302, width: 32, height: 32), AIDuckChatBubbleRenderer.overflowId: CGRect(x: 69, y: 302, width: 32, height: 32)]
    let back = Scene(size: size, duckAt: duckCenter, members: [1, 2, 3])
    back.renderer.setOverflow(3)
    back.renderer.configure(members: [1, 2, AIDuckChatBubbleRenderer.overflowId], duckCenter: duckCenter, duckRadius: 26, bounds: back.group.bounds, busy: false)
    let dt = 1.0 / 60
    let panel = CALayer()
    let open = CGRect(x: 20, y: 100, width: 220, height: 240)
    let collapsed = CGRect(x: duckCenter.x - 26, y: duckCenter.y - 26, width: 52, height: 52)
    let collapse = 0.9
    CATransaction.begin()
    CATransaction.setDisableActions(true)
    panel.backgroundColor = CGColor(red: 0.16, green: 0.17, blue: 0.21, alpha: 0.96)
    panel.frame = open
    panel.cornerRadius = 18
    back.group.addSublayer(panel)
    CATransaction.commit()
    let landing = back.renderer.avatarFrames()
    var clock = 0.0
    var resumed = 0
    let union = settled.values.dropFirst().reduce(settled.values.first!) { $0.union($1) }
    let stagger = AIDuckChatBubbleRenderer.closeStagger
    let duration = 0.46 + stagger * 2
    CATransaction.begin()
    CATransaction.setDisableActions(true)
    back.bubble.zPosition = 2
    CATransaction.commit()
    back.renderer.morphMembrane(opening: false, capsule: { union }, fallback: union, duration: duration, now: clock)
    for (index, id) in back.renderer.members.enumerated() {
        let to = landing[id]!
        back.renderer.fly(id, from: settled[id]!, to: { to }, fallback: to, duration: 0.46, delay: Double(index) * stagger, holds: false, now: clock) {
            resumed += 1
        }
    }
    var droplets: Double?
    var lift: Double?
    var formed: Double?
    var landed: Double?
    var frames: [(String, CGImage)] = []
    var resting = 0
    var step = 0
    let start = back.renderer.avatarFrames()
    while resting < 30 {
        step += 1
        clock = Double(step) * dt
        let flying = back.renderer.isMorphing || resumed < 3
        let progress = min(1, clock / collapse)
        let eased = 1 - pow(1 - progress, 3)
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        panel.frame = CGRect(x: open.minX + (collapsed.minX - open.minX) * eased, y: open.minY + (collapsed.minY - open.minY) * eased, width: open.width + (collapsed.width - open.width) * eased, height: open.height + (collapsed.height - open.height) * eased)
        panel.cornerRadius = 18 + (26 - 18) * eased
        panel.opacity = Float(AIFloatingMorphPlan.glassOpacity(1 - eased))
        if progress >= 1 {
            panel.removeFromSuperlayer()
        }
        CATransaction.commit()
        if flying {
            if !legacyZ {
                back.renderer.advancePhysics(dt)
            }
            back.renderer.advanceFlights(clock)
        } else {
            if landed == nil {
                landed = clock
            }
            back.tick(dt)
            resting += 1
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            if legacyZ {
                back.bubble.zPosition = -1
            } else if progress < 1 {
                back.bubble.zPosition = 2
            }
            CATransaction.commit()
        }
        if droplets == nil, back.renderer.dropletOpacity > 0.05 {
            droplets = clock
        }
        if lift == nil, let moved = back.renderer.avatarFrames().map({ id, frame in hypot(frame.midX - start[id]!.midX, frame.midY - start[id]!.midY) }).max(), moved > 0.5 {
            lift = clock
        }
        if formed == nil, back.renderer.filmOpacity >= 0.99 {
            formed = clock
        }
        back.stage.draw(advancing: dt)
        frames.append((String(format: "%@ %.3fs", flying ? "film" : "rest", clock), back.stage.snapshot()))
    }
    let handoffIndex = frames.firstIndex { $0.0.hasPrefix("rest") } ?? frames.count - 1
    let window = Array(frames[max(0, handoffIndex - 10) ..< frames.count])
    let bubble = back.renderer.membraneBounds.insetBy(dx: -8, dy: -8)
    let region = CGRect(x: 2 * bubble.minX, y: 2 * (size.height - bubble.maxY), width: 2 * bubble.width, height: 2 * bubble.height).integral
    var deltas: [(String, PixelDelta)] = []
    for (a, b) in zip(window, window.dropFirst()) {
        deltas.append((b.0, pixelDelta(a.1.cropping(to: region) ?? a.1, b.1.cropping(to: region) ?? b.1)))
    }
    let restDeltas = deltas.filter { $0.0.hasPrefix("rest") }.dropFirst(2)
    let handoffDelta = deltas.first { $0.0.hasPrefix("rest") }!
    let baseline = (mean: restDeltas.map(\.1.mean).max() ?? 0, p99: restDeltas.map(\.1.p99).max() ?? 0)
    print(String(format: "HANDOFF %@: handoff frame mean %.3f p99.5 %.0f; resting frames max mean %.3f max p99.5 %.0f; max film-frame mean %.3f", name, handoffDelta.1.mean, handoffDelta.1.p99, baseline.mean, baseline.p99, deltas.filter { $0.0.hasPrefix("film") }.map(\.1.mean).max() ?? 0))
    if !legacyZ, handoffDelta.1.mean > 1.5 * baseline.mean || handoffDelta.1.p99 > 1.5 * baseline.p99 {
        print("HANDOFF CHECK FAILED", name)
        exit(1)
    }
    print(String(format: "TIMELINE %@: panel collapse 0.000 s, droplets %.3f s, avatars lift %.3f s, film formed %.3f s, landing %.3f s", name, droplets ?? -1, lift ?? -1, formed ?? -1, landed ?? -1))
    let crop = CGRect(x: 2 * (duckCenter.x - 120), y: 2 * (size.height - duckCenter.y - 50), width: 2 * 120, height: 2 * 100)
    let strip = deltas.prefix(20).map { pair -> CGImage in
        let context = bitmap(region.width.rounded() > 0 ? Int(region.width) * 3 : 60, Int(region.height) * 3)
        context.interpolationQuality = .none
        context.draw(pair.1.heat, in: CGRect(x: 0, y: 0, width: context.width, height: context.height))
        return label(context.makeImage()!, String(format: "%@ %.2f", String(pair.0.prefix(4)) + String(pair.0.suffix(6)), pair.1.mean))
    }
    let shots = window.prefix(20).map { label($0.1.cropping(to: crop) ?? $0.1, $0.0) }
    write(sheet(shots, columns: 8), "handoff-\(name)-frames.png")
    write(sheet(strip, columns: 10), "handoff-\(name)-heat.png")
    print(name, "per-frame bubble-region mean delta:", deltas.prefix(20).map { String(format: "%@%.2f", $0.0.hasPrefix("rest") ? "r" : "f", $0.1.mean) }.joined(separator: " "))
}

func decodeFrames(_ url: URL, count: Int) -> [CGImage] {
    let generator = AVAssetImageGenerator(asset: AVURLAsset(url: url))
    generator.requestedTimeToleranceBefore = .zero
    generator.requestedTimeToleranceAfter = .zero
    return (0 ..< count).compactMap { try? generator.copyCGImage(at: CMTime(value: CMTimeValue($0), timescale: 60), actualTime: nil) }
}

func eyesStudy() {
    func cursor(_ t: Double) -> CGVector {
        switch t {
        case ..<3:
            return CGVector(dx: 300 * sin(t * 2 * .pi / 1.5), dy: 30)
        case ..<6:
            return CGVector(dx: 30, dy: 260 * sin((t - 3) * 2 * .pi / 1.5))
        case ..<9:
            let a = (t - 6) * 2 * .pi / 1.2
            return CGVector(dx: 140 * cos(a), dy: 120 * sin(a))
        default:
            let flick = Int((t - 9) / 0.35) % 4
            return [CGVector(dx: -320, dy: 200), CGVector(dx: 320, dy: -180), CGVector(dx: -260, dy: -200), CGVector(dx: 300, dy: 220)][flick]
        }
    }
    let skins: [AIDuckStyle] = [.blue, .yellow]
    var rigs: [AIDuckStyle: AIDuckEyeRig] = [:]
    let rigStart = CACurrentMediaTime()
    for skin in skins {
        rigs[skin] = AIDuckEyeRig.load(skin)
    }
    let rigMs = (CACurrentMediaTime() - rigStart) * 1000
    let rigBytes = rigs.values.reduce(0) { $0 + $1.eyeless.bytesPerRow * $1.eyeless.height + $1.left.bytesPerRow * $1.left.height + $1.right.bytesPerRow * $1.right.height }
    print(String(format: "EYES setup: eye rigs for both skins load in %.1f ms and hold %.0f KB", rigMs, Double(rigBytes) / 1024))

    let probe = CALayer()
    probe.frame = CGRect(x: 0, y: 0, width: 121, height: 121)
    let eyeless = CALayer(), left = CALayer(), right = CALayer()
    [eyeless, left, right].forEach { probe.addSublayer($0) }
    let rig = rigs[.blue]!
    let iterations = 20000
    let start = CACurrentMediaTime()
    for i in 0 ..< iterations {
        let offset = CGVector(dx: CGFloat(i % 9) - 4, dy: CGFloat(i % 7) - 3)
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        eyeless.frame = rig.frame(CGRect(x: 0, y: 0, width: 256, height: 256), in: probe.bounds, flipped: false, offset: CGVector(dx: offset.dx * 0.25, dy: offset.dy * 0.25))
        left.frame = rig.frame(rig.leftRect, in: probe.bounds, flipped: false, offset: offset)
        right.frame = rig.frame(rig.rightRect, in: probe.bounds, flipped: false, offset: offset)
        CATransaction.commit()
    }
    let eyeMicros = (CACurrentMediaTime() - start) / Double(iterations) * 1_000_000
    print(String(format: "EYES per-frame update on the main thread: %.1f µs (layer updates and commit, measured over %d frames)", eyeMicros, iterations))

    let background = CGColor(red: 0.09, green: 0.13, blue: 0.17, alpha: 1)
    func makeMovie(scale: CGFloat, name: String) {
        let cell = CGFloat(160)
        let width = Int(cell * 2 * scale), height = Int((cell + 24) * scale)
        let url = output.appendingPathComponent(name)
        try? FileManager.default.removeItem(at: url)
        let writer = try! AVAssetWriter(outputURL: url, fileType: .mp4)
        let input = AVAssetWriterInput(mediaType: .video, outputSettings: [AVVideoCodecKey: AVVideoCodecType.h264, AVVideoWidthKey: width, AVVideoHeightKey: height, AVVideoCompressionPropertiesKey: [AVVideoAverageBitRateKey: scale > 1 ? 6_000_000 : 2_500_000]])
        let adaptor = AVAssetWriterInputPixelBufferAdaptor(assetWriterInput: input, sourcePixelBufferAttributes: [kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA, kCVPixelBufferWidthKey as String: width, kCVPixelBufferHeightKey as String: height])
        writer.add(input)
        writer.startWriting()
        writer.startSession(atSourceTime: .zero)
        var eye = [AIDuckStyle: (x: CGFloat, y: CGFloat, vx: CGFloat, vy: CGFloat)]()
        for skin in skins {
            eye[skin] = (0, 0, 0, 0)
        }
        var lockWorst: CGFloat = 0
        for frame in 0 ..< 720 {
            let t = Double(frame) / 60
            let vector = cursor(t)
            let context = bitmap(width, height)
            context.setFillColor(background)
            context.fill(CGRect(x: 0, y: 0, width: width, height: height))
            context.scaleBy(x: scale, y: scale)
            context.interpolationQuality = .high
            for (column, skin) in skins.enumerated() {
                var e = eye[skin]!
                let target = AIDuckEyeRig.offset(toward: vector)
                for _ in 0 ..< 4 {
                    let w = AIDuckEyeRig.omega
                    e.vx += (-w * w * (e.x - target.dx) - 2 * w * e.vx) / 240
                    e.vy += (-w * w * (e.y - target.dy) - 2 * w * e.vy) / 240
                    e.x += e.vx / 240
                    e.y += e.vy / 240
                }
                eye[skin] = e
                let rig = rigs[skin]!
                let box = CGRect(x: CGFloat(column) * cell, y: 24, width: cell, height: cell)
                let offset = CGVector(dx: e.x, dy: e.y)
                context.draw(rig.eyeless, in: rig.frame(CGRect(x: 0, y: 0, width: 256, height: 256), in: box, flipped: false, offset: CGVector(dx: e.x * 0.3, dy: e.y * 0.3)))
                let leftFrame = rig.frame(rig.leftRect, in: box, flipped: false, offset: offset)
                context.draw(rig.left, in: leftFrame)
                context.draw(rig.right, in: rig.frame(rig.rightRect, in: box, flipped: false, offset: offset))
                let expected = rig.frame(rig.leftRect, in: box, flipped: false, offset: .zero).offsetBy(dx: e.x * box.width / 256, dy: e.y * box.width / 256)
                lockWorst = max(lockWorst, abs(expected.minX - leftFrame.minX) + abs(expected.minY - leftFrame.minY))
                context.setAlpha(1)
            }
            NSGraphicsContext.saveGraphicsState()
            NSGraphicsContext.current = NSGraphicsContext(cgContext: context, flipped: false)
            for (index, title) in ["Ghost · eyes", "Classic · eyes"].enumerated() {
                NSAttributedString(string: title, attributes: [.font: NSFont.systemFont(ofSize: 10, weight: .medium), .foregroundColor: NSColor(white: 1, alpha: 0.6)]).draw(at: NSPoint(x: CGFloat(index) * cell + 8, y: 6))
            }
            NSGraphicsContext.restoreGraphicsState()
            let image = context.makeImage()!
            if scale > 1, [60, 240, 450, 600].contains(frame) {
                write(image, String(format: "eyes-still-%.1fs.png", t))
            }
            var buffer: CVPixelBuffer?
            CVPixelBufferPoolCreatePixelBuffer(nil, adaptor.pixelBufferPool!, &buffer)
            guard let buffer else { continue }
            CVPixelBufferLockBaseAddress(buffer, [])
            let target = CGContext(data: CVPixelBufferGetBaseAddress(buffer), width: width, height: height, bitsPerComponent: 8, bytesPerRow: CVPixelBufferGetBytesPerRow(buffer), space: space, bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue)!
            target.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
            CVPixelBufferUnlockBaseAddress(buffer, [])
            while !input.isReadyForMoreMediaData {
                Thread.sleep(forTimeInterval: 0.002)
            }
            adaptor.append(buffer, withPresentationTime: CMTime(value: CMTimeValue(frame), timescale: 60))
        }
        input.markAsFinished()
        let done = DispatchSemaphore(value: 0)
        writer.finishWriting { done.signal() }
        done.wait()
        print("EYES movie", url.path, width, "x", height, writer.status == .completed ? "ok" : "failed", String(format: "eye-to-body lock error %.3f pt", lockWorst))
    }
    makeMovie(scale: 2, name: "eyes-2x.mp4")
    makeMovie(scale: 1, name: "eyes-1x.mp4")
}

func footprint() -> Int {
    var info = task_vm_info_data_t()
    var count = mach_msg_type_number_t(MemoryLayout<task_vm_info_data_t>.size / MemoryLayout<integer_t>.size)
    let result = withUnsafeMutablePointer(to: &info) {
        $0.withMemoryRebound(to: integer_t.self, capacity: Int(count)) {
            task_info(mach_task_self_, task_flavor_t(TASK_VM_INFO), $0, &count)
        }
    }
    return result == KERN_SUCCESS ? Int(info.phys_footprint) : 0
}

typealias WindowCapture = @convention(c) (CGRect, UInt32, UInt32, UInt32) -> Unmanaged<CGImage>?
let capture: WindowCapture = {
    let handle = dlopen("/System/Library/Frameworks/CoreGraphics.framework/CoreGraphics", RTLD_NOW)
    return unsafeBitCast(dlsym(handle, "CGWindowListCreateImage"), to: WindowCapture.self)
}()

func live() {
    let app = NSApplication.shared
    app.setActivationPolicy(.accessory)
    let window = NSPanel(contentRect: NSRect(x: 80, y: 80, width: 300, height: 200), styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
    window.isOpaque = false
    window.backgroundColor = NSColor(red: 0.12, green: 0.13, blue: 0.17, alpha: 1)
    window.level = .floating
    let root = NSView(frame: NSRect(x: 0, y: 0, width: 300, height: 200))
    root.wantsLayer = true
    window.contentView = root
    let bubble = AIDuckChatBubbleView(frame: root.bounds)
    root.addSubview(bubble)
    let holder = NSView(frame: NSRect(x: 150 - 50.5, y: 100 - 50.5, width: 121, height: 121))
    holder.wantsLayer = true
    root.addSubview(holder)
    let before = footprint()
    let duck = AIDuckSpriteLayer()
    duck.frame = holder.bounds
    holder.layer?.addSublayer(duck)
    window.orderFrontRegardless()
    bubble.layoutSubtreeIfNeeded()
    for id: Int64 in [1, 2, 3] {
        bubble.renderer.setImage(image(for: id), for: id)
    }
    bubble.renderer.configure(members: [1, 2, 3], duckCenter: CGPoint(x: 150, y: 100), duckRadius: 26, bounds: bubble.bounds, busy: true)
    bubble.renderer.setContentsScale(2)
    duck.set(style: .blue, pose: .laptop)
    var last = CACurrentMediaTime()
    let timer = Timer(timeInterval: 1.0 / 60, repeats: true) { _ in
        let now = CACurrentMediaTime()
        bubble.advance(now - last)
        bubble.layer?.zPosition = bubble.front ? 1 : -1
        last = now
    }
    RunLoop.main.add(timer, forMode: .common)
    var shots: [(String, CGImage)] = []
    func grab(_ name: String) {
        if let image = capture(.null, 1 << 3, UInt32(window.windowNumber), 1 | 8)?.takeRetainedValue() {
            shots.append((name, image))
        }
    }
    var burst: [CGImage] = []
    var burstTimes: [Double] = []
    let script: [(Double, () -> Void)] = [
        (1.5, { grab("laptop core") }),
        (2.0, {
            let start = CACurrentMediaTime()
            while CACurrentMediaTime() - start < 0.5 {
                if let image = capture(.null, 1 << 3, UInt32(window.windowNumber), 1 | 8)?.takeRetainedValue() {
                    burst.append(image)
                    burstTimes.append(CACurrentMediaTime() - start)
                }
            }
        }),
        (3.0, { duck.set(style: .blue, pose: .rest); grab("rest 0.0") }),
        (3.4, { grab("rest 0.4") }),
        (3.8, { grab("rest 0.8") }),
        (4.6, { grab("rest 1.6"); duck.set(style: .blue, pose: .detective) }),
        (5.6, { grab("detective 1.0"); bubble.renderer.setBusy(false) }),
        (7.0, { grab("core faded"); duck.set(style: .clear, pose: .detective) }),
        (8.0, { grab("clear duck") }),
        (10.5, {
            print("MEMORY footprint delta MB", String(format: "%.1f", Double(footprint() - before) / 1_048_576), "compressed clips + stills KB", AIDuckSprites.shared.residentBytes / 1024)
            let side = 120
            let crop = burst.compactMap { $0.cropping(to: CGRect(x: $0.width / 2 - side, y: $0.height / 2 - side, width: side * 2, height: side * 2)) }
            var distinct = 0
            for index in 1 ..< max(1, crop.count) where difference(crop[index - 1], crop[index]) > 30 {
                distinct += 1
            }
            print("PLAYER burst captures", crop.count, "in", String(format: "%.2f", burstTimes.last ?? 0), "s, distinct consecutive", distinct, "→", String(format: "%.0f", Double(distinct) / max(0.001, burstTimes.last ?? 1)), "fps observed")
            if crop.count > 8 {
                write(sheet(Array(crop.prefix(8)), columns: 8), "player-burst.png")
            }
            write(sheet(shots.map { label($0.1, $0.0) }, columns: 4), "live.png")
            app.terminate(nil)
        })
    ]
    let started = Date()
    for (time, action) in script {
        let item = Timer(fire: started.addingTimeInterval(time), interval: 0, repeats: false) { _ in action() }
        RunLoop.main.add(item, forMode: .common)
    }
    app.run()
}

func player() {
    let app = NSApplication.shared
    app.setActivationPolicy(.accessory)
    let window = NSPanel(contentRect: NSRect(x: 80, y: 80, width: 140, height: 140), styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
    window.isOpaque = false
    window.backgroundColor = NSColor(red: 0.12, green: 0.13, blue: 0.17, alpha: 1)
    window.level = .floating
    let root = NSView(frame: NSRect(x: 0, y: 0, width: 140, height: 140))
    root.wantsLayer = true
    window.contentView = root
    window.orderFrontRegardless()
    let before = footprint()
    let duck = AIDuckSpriteLayer()
    duck.frame = CGRect(x: 19.5, y: 19.5, width: 121, height: 121)
    root.layer?.addSublayer(duck)
    duck.set(style: .blue, pose: .laptop)
    var counts: [Int] = []
    let script: [(Double, () -> Void)] = [
        (2.0, {
            guard !arguments.contains("noburst") else {
                return
            }
            var images: [CGImage] = []
            var times: [Double] = []
            let start = CACurrentMediaTime()
            while CACurrentMediaTime() - start < 1.0 {
                if let image = capture(.null, 1 << 3, UInt32(window.windowNumber), 1 | 8)?.takeRetainedValue() {
                    images.append(image)
                    times.append(CACurrentMediaTime() - start)
                }
            }
            var distinct = 0
            for index in 1 ..< images.count where difference(images[index - 1], images[index]) > 30 {
                distinct += 1
            }
            print("PLAYER only: captures", images.count, "in", String(format: "%.2f", times.last ?? 0), "s, frame changes", distinct, "→", String(format: "%.0f", Double(distinct) / max(0.001, times.last ?? 1)), "fps on screen")
            counts.append(distinct)
        }),
        (3.5, { print("PLAYER only: footprint delta after 3.5 s of the laptop loop MB", String(format: "%.1f", Double(footprint() - before) / 1_048_576)); duck.set(style: .blue, pose: .detective) }),
        (5.0, { duck.set(style: .blue, pose: .chat) }),
        (6.5, { duck.set(style: .clear, pose: .laptop) }),
        (8.0, { duck.set(style: .blue, pose: .rest) }),
        (9.5, {
            print("PLAYER only: footprint delta after every pose and both styles MB", String(format: "%.1f", Double(footprint() - before) / 1_048_576), "compressed clips + stills KB", AIDuckSprites.shared.residentBytes / 1024)
            app.terminate(nil)
        })
    ]
    let started = Date()
    for (time, action) in script {
        let item = Timer(fire: started.addingTimeInterval(time), interval: 0, repeats: false) { _ in action() }
        RunLoop.main.add(item, forMode: .common)
    }
    app.run()
}

func mirrorScene() {
    let poses: [(String, String)] = [("blue-chat", "chat"), ("blue-laptop", "laptop"), ("blue-detective", "detective"), ("clear-chat", "clear")]
    var shots: [CGImage] = []
    for (name, title) in poses {
        guard let image = still("duck-\(name)") else {
            continue
        }
        for phase in ["right half · native", "left half · mirrored", "turning · 0.06 s", "turning · 0.11 s", "turning · 0.20 s"] {
            let stage = Stage(size: CGSize(width: 160, height: 160))
            let duck = AIDuckSpriteLayer()
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            duck.bounds = CGRect(x: 0, y: 0, width: 121, height: 121)
            duck.position = CGPoint(x: 80, y: 80)
            duck.contents = image
            duck.contentsGravity = .resizeAspect
            stage.content.addSublayer(duck)
            CATransaction.commit()
            CATransaction.flush()
            stage.clock = CACurrentMediaTime()
            stage.draw()
            var wait = 0.0
            switch phase {
            case "left half · mirrored":
                duck.setMirrored(true, animated: false)
                CATransaction.flush()
                stage.clock = CACurrentMediaTime()
            case "turning · 0.06 s":
                wait = 0.06
            case "turning · 0.11 s":
                wait = 0.11
            case "turning · 0.20 s":
                wait = 0.20
            default:
                break
            }
            if wait > 0 {
                CATransaction.flush()
                stage.clock = CACurrentMediaTime()
                duck.setMirrored(true, animated: true)
                CATransaction.flush()
                stage.draw(advancing: wait)
            } else {
                stage.draw()
            }
            shots.append(label(stage.snapshot(), "\(title): \(phase)"))
        }
    }
    write(sheet(shots, columns: 5), "mirror.png")
}

let scenes = arguments.count > 2 ? Array(arguments[2...]) : ["clips", "orbit", "water", "fastdrag", "switch", "morph"]
if scenes.contains("clips") { clips() }
if scenes.contains("orbit") { orbit() }
if scenes.contains("water") { water() }
if scenes.contains("fastdrag") { fastDrag() }
if scenes.contains("switch") { chatSwitch() }
if scenes.contains("morph") { morph() }
if scenes.contains("live") { live() }
if scenes.contains("player") { player() }
if scenes.contains("eyes") { eyesStudy() }
if scenes.contains("mirror") { mirrorScene() }
if scenes.contains("handoff") {
    handoff("old-depth", legacyZ: true)
    handoff("now", legacyZ: false)
}
