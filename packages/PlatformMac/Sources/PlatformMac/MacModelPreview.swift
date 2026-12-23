import PlatformServices
import SceneKit

final class MacModelPreview: PlatformModelPreview {
    private let lock = NSLock()
    private lazy var renderer = SCNRenderer(device: MTLCreateSystemDefaultDevice(), options: nil)

    func makeInteractiveView() -> PlatformModelPreviewView { ModelPreviewSceneView.make() }

    func makeModel(_ payload: PlatformModelSceneData) -> AnyObject {
        let images = payload.textures.map(Self.image(from:))
        let materials = payload.materials.map { Self.material(from: $0, images: images) }
        let body = SCNNode()
        for mesh in payload.meshes {
            let geometry = Self.geometry(from: mesh)
            if mesh.material >= 0 { geometry.materials = [materials[Int(mesh.material)]] }
            body.addChildNode(SCNNode(geometry: geometry))
        }
        body.simdPosition = -payload.center
        let container = SCNNode()
        container.addChildNode(body)
        return container
    }

    func renderSnapshot(model: AnyObject, orbit: PlatformModelCameraState, size: CGSize, scale: CGFloat, isDark: Bool) -> PlatformModelSnapshot? {
        guard let stage = MacModelStage(model: model, orbit: orbit, isDark: isDark) else { return nil }
        lock.lock()
        defer { lock.unlock() }
        (renderer.scene, renderer.pointOfView) = (stage.scene, stage.cameraNode)
        let image = renderer.snapshot(atTime: 0, with: CGSize(width: size.width * scale, height: size.height * scale), antialiasingMode: .multisampling4X)
        (renderer.scene, renderer.pointOfView) = (nil, nil)
        guard let cgImage = image.cgImage(forProposedRect: nil, context: nil, hints: nil) else { return nil }
        return PlatformModelSnapshot(image: cgImage, size: size, pixelsWide: cgImage.width, pixelsHigh: cgImage.height, bytesPerRow: cgImage.bytesPerRow)
    }

    private static func geometry(from mesh: PlatformModelMesh) -> SCNGeometry {
        let vertexCount = mesh.positions.count / 3
        let triangleCount = mesh.indices.count / 3
        var sources = [source(mesh.positions, semantic: .vertex, components: 3, count: vertexCount),
                       source(mesh.normals, semantic: .normal, components: 3, count: vertexCount)]
        if mesh.texcoords.count == vertexCount * 2 { sources.append(source(mesh.texcoords, semantic: .texcoord, components: 2, count: vertexCount)) }
        let indexData = littleEndianData(mesh.indices) { $0 }
        let element = SCNGeometryElement(data: indexData, primitiveType: .triangles, primitiveCount: triangleCount, bytesPerIndex: 4)
        return SCNGeometry(sources: sources, elements: [element])
    }

    private static func littleEndianData<T>(_ values: [T], _ bits: (T) -> UInt32) -> Data {
        #if compiler(>=6.4)
        if #available(macOS 10.14.4, *) {
            var data = Data(count: values.count * 4)
            var bytes = data.mutableSpan
            var offset = 0
            for value in values {
                let word = bits(value)
                for byte in 0..<4 { bytes[offset + byte] = UInt8(truncatingIfNeeded: word >> (8 * byte)) }
                offset += 4
            }
            return data
        }
        #endif
        var bytes: [UInt8] = []
        bytes.reserveCapacity(values.count * 4)
        for value in values {
            let word = bits(value)
            for byte in 0..<4 { bytes.append(UInt8(truncatingIfNeeded: word >> (8 * byte))) }
        }
        return Data(bytes)
    }

    private static func source(_ values: [Float], semantic: SCNGeometrySource.Semantic, components: Int, count: Int) -> SCNGeometrySource {
        let data = littleEndianData(values) { $0.bitPattern }
        let stride = components * MemoryLayout<Float>.size
        return SCNGeometrySource(data: data, semantic: semantic, vectorCount: count, usesFloatComponents: true, componentsPerVector: components, bytesPerComponent: MemoryLayout<Float>.size, dataOffset: 0, dataStride: stride)
    }

    private static func image(from texture: PlatformModelTexture) -> CGImage? {
        guard let provider = CGDataProvider(data: texture.pixels as CFData), let space = CGColorSpace(name: CGColorSpace.sRGB) else { return nil }
        return CGImage(width: texture.width, height: texture.height, bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: texture.width * 4, space: space, bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.premultipliedLast.rawValue), provider: provider, decode: nil, shouldInterpolate: true, intent: .defaultIntent)
    }

    private static func material(from value: PlatformModelMaterial, images: [CGImage?]) -> SCNMaterial {
        let material = SCNMaterial()
        switch value.lighting {
        case .blinn: material.lightingModel = .blinn
        case .physicallyBased: material.lightingModel = .physicallyBased
        case .lambert: material.lightingModel = .lambert
        case .phong: material.lightingModel = .phong
        case .constant: material.lightingModel = .constant
        }
        if value.texture >= 0, let image = images[Int(value.texture)] { material.diffuse.contents = image } else {
            material.diffuse.contents = NSColor(srgbRed: CGFloat(value.color.x), green: CGFloat(value.color.y), blue: CGFloat(value.color.z), alpha: 1)
        }
        if value.color.w < 1 { material.transparency = CGFloat(value.color.w) }
        material.metalness.contents = NSNumber(value: value.metalness)
        material.roughness.contents = NSNumber(value: value.roughness)
        material.isDoubleSided = value.isDoubleSided
        return material
    }
}

final class MacModelStage {
    let scene = SCNScene(), cameraNode = SCNNode(), turntable: SCNNode
    private let lightsNode = SCNNode()

    private(set) var lighting: PlatformModelLighting
    private(set) var isDark: Bool

    init?(model: AnyObject, orbit: PlatformModelCameraState, lighting: PlatformModelLighting = .studio, isDark: Bool) {
        guard let node = model as? SCNNode else { return nil }
        self.turntable = node.clone()
        (self.lighting, self.isDark) = (lighting, isDark)
        scene.background.contents = NSColor.clear
        scene.rootNode.addChildNode(turntable)
        let camera = SCNCamera()
        camera.fieldOfView = CGFloat(orbit.fieldOfView)
        camera.automaticallyAdjustsZRange = true
        cameraNode.camera = camera
        cameraNode.addChildNode(lightsNode)
        scene.rootNode.addChildNode(cameraNode)
        apply(orbit: orbit)
        configureLights()
    }

    func apply(orbit: PlatformModelCameraState) {
        cameraNode.simdPosition = orbit.position
        cameraNode.simdLook(at: orbit.target, up: orbit.up, localFront: SCNNode.simdLocalFront)
    }

    func update(lighting: PlatformModelLighting, isDark: Bool) {
        guard lighting != self.lighting || isDark != self.isDark else { return }
        (self.lighting, self.isDark) = (lighting, isDark)
        configureLights()
    }

    private func configureLights() {
        lightsNode.childNodes.forEach { $0.removeFromParentNode() }
        let (ambientIntensity, environmentIntensity, directional): (CGFloat, CGFloat, [(intensity: CGFloat, euler: SCNVector3)]) = switch lighting {
        case .studio:
            (280, 1.2, [(900, SCNVector3(-0.6, -0.5, 0)), (380, SCNVector3(-0.2, 0.9, 0)), (300, SCNVector3(-0.5, CGFloat.pi, 0))])
        case .soft:
            (620, 1.6, [(450, SCNVector3(-0.4, -0.3, 0))])
        case .dramatic:
            (90, 0.5, [(1400, SCNVector3(-0.3, -1.2, 0)), (220, SCNVector3(-0.4, 2.6, 0))])
        }
        let ambient = SCNNode()
        ambient.light = SCNLight()
        ambient.light?.type = .ambient
        ambient.light?.intensity = ambientIntensity
        ambient.light?.color = NSColor(white: isDark ? 0.92 : 1.0, alpha: 1)
        lightsNode.addChildNode(ambient)
        for value in directional {
            let node = SCNNode()
            let light = SCNLight()
            light.type = .directional
            light.intensity = value.intensity
            light.color = NSColor.white
            node.light = light
            node.eulerAngles = value.euler
            lightsNode.addChildNode(node)
        }
        scene.lightingEnvironment.contents = isDark ? Self.dark : Self.light
        scene.lightingEnvironment.intensity = environmentIntensity
    }

    private static let dark = gradient(isDark: true), light = gradient(isDark: false)
    private static func gradient(isDark: Bool) -> CGImage? {
        let width = 256, height = 128
        let space = CGColorSpaceCreateDeviceRGB()
        guard let context = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0, space: space, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
        let shades: [CGFloat] = isDark ? [0.12, 0.45, 0.75] : [0.35, 0.82, 1]
        let colors = shades.map { CGColor(red: $0, green: $0, blue: $0, alpha: 1) } as CFArray
        if let gradient = CGGradient(colorsSpace: space, colors: colors, locations: [0, 0.5, 1]) { context.drawLinearGradient(gradient, start: CGPoint(x: 0, y: 0), end: CGPoint(x: 0, y: height), options: []) }
        return context.makeImage()
    }
}

final class ModelPreviewSceneView: SCNView, SCNSceneRendererDelegate, PlatformModelPreviewView {
    static func make() -> PlatformModelPreviewView { Self(frame: .zero) }

    var host: PlatformHost { self }
    var previewOpacity: Float {
        get { layer?.opacity ?? 1 }
        set { layer?.opacity = newValue }
    }
    func currentImage() -> AnyObject? { snapshot().cgImage(forProposedRect: nil, context: nil, hints: nil) }
    var isViewer = false

    var onClick: (() -> Void)?
    var onInteraction: ((Bool) -> Void)?
    var backgroundTint: AnyObject? {
        didSet {
            if let backgroundTint, let oldValue, CFEqual(backgroundTint, oldValue) { return }
            guard let backgroundTint, CFGetTypeID(backgroundTint) == CGColor.typeID else {
                backgroundColor = .clear
                return
            }
            let color = backgroundTint as! CGColor
            backgroundColor = NSColor(cgColor: color) ?? .clear
        }
    }
    private(set) var orbit: PlatformModelCameraState?
    private(set) var isInteracting: Bool = false
    private(set) var lighting: PlatformModelLighting = .studio
    private(set) var isDark: Bool = false
    private var stage: MacModelStage?
    private var firstRenderHandler: (() -> Void)? {
        didSet {
            firstRenderLock.lock()
            waitsForFirstRender = firstRenderHandler != nil
            firstRenderLock.unlock()
        }
    }
    private let firstRenderLock = NSLock()
    private var waitsForFirstRender: Bool = false
    private func reset() {
        (orbit, stage, scene, isPlaying, firstRenderHandler) = (nil, nil, nil, false, nil)
    }
    private let rotationKey = "autoRotate"

    var isWireframe: Bool = false {
        didSet {
            if isWireframe { debugOptions.insert(.renderAsWireframe) }
            else { debugOptions.remove(.renderAsWireframe) }
        }
    }

    var isAutoRotating = false { didSet { updateAutoRotation() } }

    override init(frame: NSRect, options: [String: Any]? = nil) {
        super.init(frame: frame, options: options)
        backgroundColor = .clear
        antialiasingMode = .multisampling4X
        allowsCameraControl = false
        rendersContinuously = false
        isPlaying = false
        preferredFramesPerSecond = 60
        delegate = self
    }

    required convenience init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    func set(content: AnyObject?, orbit: PlatformModelCameraState?, lighting: PlatformModelLighting = .studio, isDark: Bool, onFirstRender: (() -> Void)? = nil) {
        (self.lighting, self.isDark) = (lighting, isDark)
        guard let model = content, var orbit else {
            reset()
            return
        }
        orbit.refit(aspect: aspect)
        guard let stage = MacModelStage(model: model, orbit: orbit, lighting: lighting, isDark: isDark) else {
            reset()
            return
        }
        self.orbit = orbit
        self.stage = stage
        self.firstRenderHandler = onFirstRender
        self.scene = stage.scene
        self.pointOfView = stage.cameraNode
        updateAutoRotation()
    }

    func update(lighting: PlatformModelLighting, isDark: Bool) {
        (self.lighting, self.isDark) = (lighting, isDark)
        stage?.update(lighting: lighting, isDark: isDark)
    }

    func resetCamera() {
        guard var orbit = orbit else { return }
        orbit.reset()
        stage?.turntable.eulerAngles = SCNVector3Zero
        update(orbit: orbit, animated: true)
    }

    private var aspect: Float { bounds.height > 0 ? Float(bounds.width / bounds.height) : 1 }

    private func update(orbit: PlatformModelCameraState, animated: Bool = false) {
        self.orbit = orbit
        SCNTransaction.begin()
        if animated { SCNTransaction.animationDuration = 0.25 }
        else { SCNTransaction.disableActions = true }
        stage?.apply(orbit: orbit)
        SCNTransaction.commit()
    }

    private func updateAutoRotation() {
        guard let turntable = stage?.turntable else { return }
        if isAutoRotating {
            if turntable.action(forKey: rotationKey) == nil { turntable.runAction(.repeatForever(.rotateBy(x: 0, y: CGFloat.pi * 2, z: 0, duration: 14)), forKey: rotationKey) }
            isPlaying = true
        } else {
            turntable.removeAction(forKey: rotationKey)
            isPlaying = false
        }
    }

    override func setFrameSize(_ newSize: NSSize) {
        let changed = newSize != frame.size
        super.setFrameSize(newSize)
        if changed, var orbit = orbit, newSize.height > 0 {
            orbit.refit(aspect: Float(newSize.width / newSize.height))
            update(orbit: orbit)
        }
    }

    func renderer(_ renderer: SCNSceneRenderer, didRenderScene scene: SCNScene, atTime time: TimeInterval) {
        firstRenderLock.lock()
        let waits = waitsForFirstRender
        firstRenderLock.unlock()
        guard waits else { return }
        DispatchQueue.main.async { [weak self] in
            guard let self = self, let handler = self.firstRenderHandler, self.scene === scene else { return }
            self.firstRenderHandler = nil
            handler()
        }
    }

    private func setInteracting(_ value: Bool) {
        isInteracting = value
        onInteraction?(value)
    }

    private func track(_ event: NSEvent, pan: Bool, matching mask: NSEvent.EventTypeMask, upType: NSEvent.EventType) -> Bool {
        guard let window = window else { return false }
        let start = event.locationInWindow
        var last = start
        var dragged = false
        setInteracting(true)
        while let next = window.nextEvent(matching: mask) {
            if next.type == upType { break }
            let point = next.locationInWindow
            if !dragged, hypot(point.x - start.x, point.y - start.y) < 3 { continue }
            dragged = true
            let dx = Float(point.x - last.x)
            let dy = Float(point.y - last.y)
            last = point
            guard var orbit else { continue }
            if pan { orbit.pan(dx: dx, dy: dy, viewHeight: Float(bounds.height)) } else {
                orbit.rotate(dx: dx, dy: -dy)
            }
            update(orbit: orbit)
        }
        setInteracting(false)
        return dragged
    }

    override func mouseDown(with event: NSEvent) {
        guard orbit != nil else {
            nextResponder?.mouseDown(with: event)
            return
        }
        if event.clickCount == 2, isViewer {
            resetCamera()
            return
        }
        let pan = event.modifierFlags.contains(.shift) || event.modifierFlags.contains(.option) || event.modifierFlags.contains(.command)
        let dragged = track(event, pan: pan, matching: [.leftMouseDragged, .leftMouseUp], upType: .leftMouseUp)
        if !dragged, event.clickCount == 1 { onClick?() }
    }

    override func mouseDragged(with event: NSEvent) {}

    override func mouseUp(with event: NSEvent) {}

    override func rightMouseDown(with event: NSEvent) {
        if isViewer, orbit != nil { _ = track(event, pan: true, matching: [.rightMouseDragged, .rightMouseUp], upType: .rightMouseUp) } else {
            nextResponder?.rightMouseDown(with: event)
        }
    }

    override func rightMouseUp(with event: NSEvent) {
        if !isViewer { nextResponder?.rightMouseUp(with: event) }
    }

    override func scrollWheel(with event: NSEvent) {
        let modifierZoom = event.modifierFlags.contains(.command) || event.modifierFlags.contains(.option)
        guard var orbit = orbit, isViewer || modifierZoom else {
            nextResponder?.scrollWheel(with: event)
            return
        }
        let delta = event.hasPreciseScrollingDeltas ? event.scrollingDeltaY : event.scrollingDeltaY * 8
        orbit.zoom(scale: exp(Float(delta) * 0.01))
        update(orbit: orbit)
    }

    override func magnify(with event: NSEvent) {
        guard var orbit = orbit else {
            nextResponder?.magnify(with: event)
            return
        }
        orbit.zoom(scale: 1 + Float(event.magnification))
        update(orbit: orbit)
    }

    override func smartMagnify(with event: NSEvent) { resetCamera() }
}
