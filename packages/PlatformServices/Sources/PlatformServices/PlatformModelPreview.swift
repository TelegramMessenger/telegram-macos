import Foundation

public typealias PlatformModelMesh = (positions: [Float], normals: [Float], texcoords: [Float], indices: [UInt32], material: Int32)
public typealias PlatformModelMaterial = (color: SIMD4<Float>, metalness: Float, roughness: Float, texture: Int32, lighting: PlatformModelLightingModel, isDoubleSided: Bool)
public typealias PlatformModelTexture = (width: Int, height: Int, pixels: Data)
public typealias PlatformModelSceneData = (meshes: [PlatformModelMesh], materials: [PlatformModelMaterial], textures: [PlatformModelTexture], center: SIMD3<Float>)
public enum PlatformModelLightingModel: UInt32 { case blinn, physicallyBased, lambert, phong, constant }
public enum PlatformModelLighting: Int { case studio, soft, dramatic }

public protocol PlatformModelPreview: AnyObject {
    func makeModel(_ data: PlatformModelSceneData) -> AnyObject
    func renderSnapshot(model: AnyObject, orbit: PlatformModelCameraState, size: CGSize, scale: CGFloat, isDark: Bool) -> PlatformModelSnapshot?
    func makeInteractiveView() -> PlatformModelPreviewView
}

public protocol PlatformModelPreviewView: AnyObject {
    var host: PlatformHost { get }
    var onClick: (() -> Void)? { get set }
    var onInteraction: ((Bool) -> Void)? { get set }
    var orbit: PlatformModelCameraState? { get }
    var isInteracting: Bool { get }
    var lighting: PlatformModelLighting { get }
    var isDark: Bool { get }
    var isWireframe: Bool { get set }
    var isAutoRotating: Bool { get set }
    var backgroundTint: PlatformColor? { get set }
    var previewOpacity: Float { get set }
    var isViewer: Bool { get set }
    func currentImage() -> AnyObject?
    func set(content: AnyObject?, orbit: PlatformModelCameraState?, lighting: PlatformModelLighting, isDark: Bool, onFirstRender: (() -> Void)?)
    func update(lighting: PlatformModelLighting, isDark: Bool)
    func resetCamera()
}

public extension Platform {
    static var modelPreview: PlatformModelPreview?
}

public final class PlatformModelSnapshot {
    public let image: AnyObject
    public let size: CGSize
    public let pixelsWide: Int, pixelsHigh: Int, byteCost: Int

    public init(image: AnyObject, size: CGSize, pixelsWide: Int = 0, pixelsHigh: Int = 0, bytesPerRow: Int = 0) {
        self.image = image
        self.size = size
        self.pixelsWide = pixelsWide
        self.pixelsHigh = pixelsHigh
        let pixelBytes = (bytesPerRow > 0 ? bytesPerRow : pixelsWide * 4) * pixelsHigh
        let fallback = Int(ceil(size.width) * ceil(size.height)) * 4
        self.byteCost = max(1, pixelBytes > 0 ? pixelBytes : fallback)
    }
}

public struct PlatformModelCameraState: Equatable {
    public static let defaultYaw: Float = .pi / 5
    public static let defaultPitch: Float = 0.38
    public static let maxPitch: Float = .pi / 2 - 0.05
    public static let rotationSpeed: Float = 0.01

    public var yaw: Float, pitch: Float, distance: Float
    public var target: SIMD3<Float>
    public let radius: Float, fieldOfView: Float
    public private(set) var framedDistance: Float

    public init(radius: Float, fieldOfView: Float = 35, aspect: Float = 1) {
        let radius = radius.isFinite && radius > 0 ? radius : 1
        self.radius = radius
        self.fieldOfView = fieldOfView
        self.yaw = Self.defaultYaw
        self.pitch = Self.defaultPitch
        self.target = .zero
        let distance = Self.framingDistance(radius: radius, fieldOfView: fieldOfView, aspect: aspect)
        self.distance = distance
        self.framedDistance = distance
    }

    public static func framingDistance(radius: Float, fieldOfView: Float, aspect: Float, margin: Float = 1.12) -> Float {
        let aspect = aspect.isFinite && aspect > 0 ? aspect : 1
        let vertical = fieldOfView * .pi / 180
        let horizontal = 2 * atan(tan(vertical / 2) * aspect)
        let fov = min(vertical, horizontal)
        return radius * margin / sin(fov / 2)
    }

    public var minDistance: Float { radius * 0.25 }

    public var maxDistance: Float { framedDistance * 8 }

    public var direction: SIMD3<Float> { SIMD3<Float>(cos(pitch) * sin(yaw), sin(pitch), cos(pitch) * cos(yaw)) }

    public var position: SIMD3<Float> { target + direction * distance }

    public var right: SIMD3<Float> { SIMD3<Float>(cos(yaw), 0, -sin(yaw)) }

    public var up: SIMD3<Float> {
        let sinPitch = sin(pitch)
        return SIMD3<Float>(-sinPitch * sin(yaw), cos(pitch), -sinPitch * cos(yaw))
    }

    public var zoomFactor: Float { framedDistance / distance }

    public mutating func refit(aspect: Float) {
        let distance = Self.framingDistance(radius: radius, fieldOfView: fieldOfView, aspect: aspect)
        let factor = self.distance / framedDistance
        framedDistance = distance
        self.distance = clampDistance(distance * factor)
    }

    public mutating func rotate(dx: Float, dy: Float) {
        yaw -= dx * Self.rotationSpeed
        pitch = min(max(pitch + dy * Self.rotationSpeed, -Self.maxPitch), Self.maxPitch)
    }

    public mutating func zoom(scale: Float) {
        guard scale.isFinite, scale > 0 else { return }
        distance = clampDistance(distance / scale)
    }

    public mutating func pan(dx: Float, dy: Float, viewHeight: Float) {
        guard viewHeight > 0 else { return }
        let visibleHeight = 2 * distance * tan(fieldOfView * .pi / 180 / 2)
        let unitsPerPoint = visibleHeight / viewHeight
        target -= right * dx * unitsPerPoint
        target -= up * dy * unitsPerPoint
        let limit = radius * 3
        let length = hypot(target.x, hypot(target.y, target.z))
        if length > limit {
            target = target / length * limit
        }
    }

    public mutating func reset() {
        yaw = Self.defaultYaw
        pitch = Self.defaultPitch
        target = .zero
        distance = framedDistance
    }

    private func clampDistance(_ value: Float) -> Float { min(max(value, minDistance), maxDistance) }
}
