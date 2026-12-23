import SceneKit

public enum ModelPreviewLighting: Int {
    case studio
    case soft
    case dramatic
}

public final class ModelPreviewStage {
    public let scene: SCNScene
    public let cameraNode: SCNNode
    public let turntable: SCNNode
    private let lightsNode: SCNNode

    public private(set) var lighting: ModelPreviewLighting
    public private(set) var isDark: Bool

    public init(model: ModelPreviewModel, orbit: ModelPreviewOrbit, lighting: ModelPreviewLighting = .studio, isDark: Bool) {
        self.scene = SCNScene()
        self.cameraNode = SCNNode()
        self.turntable = model.makeContentNode()
        self.lightsNode = SCNNode()
        self.lighting = lighting
        self.isDark = isDark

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

    public func apply(orbit: ModelPreviewOrbit) {
        cameraNode.simdPosition = orbit.position
        cameraNode.simdLook(at: orbit.target, up: orbit.up, localFront: SCNNode.simdLocalFront)
    }

    public func update(lighting: ModelPreviewLighting, isDark: Bool) {
        guard lighting != self.lighting || isDark != self.isDark else {
            return
        }
        self.lighting = lighting
        self.isDark = isDark
        configureLights()
    }

    private func configureLights() {
        lightsNode.childNodes.forEach { $0.removeFromParentNode() }

        let ambientIntensity: CGFloat
        let environmentIntensity: CGFloat
        let directional: [(intensity: CGFloat, euler: SCNVector3)]

        switch lighting {
        case .studio:
            ambientIntensity = 280
            environmentIntensity = 1.2
            directional = [
                (900, SCNVector3(-0.6, -0.5, 0)),
                (380, SCNVector3(-0.2, 0.9, 0)),
                (300, SCNVector3(-0.5, CGFloat.pi, 0)),
            ]
        case .soft:
            ambientIntensity = 620
            environmentIntensity = 1.6
            directional = [
                (450, SCNVector3(-0.4, -0.3, 0)),
            ]
        case .dramatic:
            ambientIntensity = 90
            environmentIntensity = 0.5
            directional = [
                (1400, SCNVector3(-0.3, -1.2, 0)),
                (220, SCNVector3(-0.4, 2.6, 0)),
            ]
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

        scene.lightingEnvironment.contents = ModelPreviewStage.environment(isDark: isDark)
        scene.lightingEnvironment.intensity = environmentIntensity
    }

    private static var environments: [Bool: CGImage] = [:]
    private static let environmentLock = NSLock()

    static func environment(isDark: Bool) -> CGImage? {
        environmentLock.lock()
        defer { environmentLock.unlock() }
        if let image = environments[isDark] {
            return image
        }
        let width = 256, height = 128
        let space = CGColorSpaceCreateDeviceRGB()
        guard let context = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0, space: space, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else {
            return nil
        }
        let top: CGFloat = isDark ? 0.75 : 1.0
        let horizon: CGFloat = isDark ? 0.45 : 0.82
        let bottom: CGFloat = isDark ? 0.12 : 0.35
        let colors = [
            CGColor(red: bottom, green: bottom, blue: bottom, alpha: 1),
            CGColor(red: horizon, green: horizon, blue: horizon, alpha: 1),
            CGColor(red: top, green: top, blue: top, alpha: 1),
        ] as CFArray
        if let gradient = CGGradient(colorsSpace: space, colors: colors, locations: [0, 0.5, 1]) {
            context.drawLinearGradient(gradient, start: CGPoint(x: 0, y: 0), end: CGPoint(x: 0, y: height), options: [])
        }
        let image = context.makeImage()
        environments[isDark] = image
        return image
    }

}

public final class ModelPreviewSnapshot {
    public let image: AnyObject
    public let size: CGSize
    public let pixelsWide: Int, pixelsHigh: Int, byteCost: Int

    public init(image: AnyObject, size: CGSize, pixelsWide: Int = 0, pixelsHigh: Int = 0, bytesPerRow: Int = 0) {
        self.image = image; self.size = size; self.pixelsWide = pixelsWide; self.pixelsHigh = pixelsHigh
        let pixelBytes = (bytesPerRow > 0 ? bytesPerRow : pixelsWide * 4) * pixelsHigh
        let fallback = Int(ceil(size.width) * ceil(size.height)) * 4
        self.byteCost = max(1, pixelBytes > 0 ? pixelBytes : fallback)
    }
}

public final class ModelPreviewSnapshotRenderer {
    private lazy var renderer: SCNRenderer = SCNRenderer(device: MTLCreateSystemDefaultDevice(), options: nil)
    public init() {}
    public func render(model: ModelPreviewModel, size: CGSize, scale: CGFloat, isDark: Bool) -> ModelPreviewSnapshot? {
        guard size.width >= 1, size.height >= 1 else { return nil }
        let stage = ModelPreviewStage(model: model, orbit: ModelPreviewOrbit(radius: model.radius, aspect: Float(size.width / size.height)), isDark: isDark)
        renderer.scene = stage.scene; renderer.pointOfView = stage.cameraNode
        let image = renderer.snapshot(atTime: 0, with: CGSize(width: size.width * scale, height: size.height * scale), antialiasingMode: .multisampling4X)
        renderer.scene = nil; renderer.pointOfView = nil
        guard let cgImage = image.cgImage(forProposedRect: nil, context: nil, hints: nil) else { return nil }
        return ModelPreviewSnapshot(image: cgImage, size: size, pixelsWide: cgImage.width, pixelsHigh: cgImage.height, bytesPerRow: cgImage.bytesPerRow)
    }
}
