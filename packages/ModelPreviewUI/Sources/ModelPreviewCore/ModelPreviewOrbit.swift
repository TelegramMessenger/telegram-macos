import Foundation

public struct ModelPreviewOrbit: Equatable {
    public static let defaultYaw: Float = .pi / 5
    public static let defaultPitch: Float = 0.38
    public static let maxPitch: Float = .pi / 2 - 0.02
    public static let rotationSpeed: Float = 0.01

    public var yaw: Float
    public var pitch: Float
    public var distance: Float
    public var target: SIMD3<Float>
    public let radius: Float
    public let fieldOfView: Float
    public private(set) var framedDistance: Float

    public init(radius: Float, fieldOfView: Float = 35, aspect: Float = 1) {
        let radius = radius.isFinite && radius > 0 ? radius : 1
        self.radius = radius
        self.fieldOfView = fieldOfView
        self.yaw = ModelPreviewOrbit.defaultYaw
        self.pitch = ModelPreviewOrbit.defaultPitch
        self.target = .zero
        let distance = ModelPreviewOrbit.framingDistance(radius: radius, fieldOfView: fieldOfView, aspect: aspect)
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

    public var minDistance: Float {
        return radius * 0.25
    }

    public var maxDistance: Float {
        return framedDistance * 8
    }

    public var direction: SIMD3<Float> {
        return SIMD3<Float>(cos(pitch) * sin(yaw), sin(pitch), cos(pitch) * cos(yaw))
    }

    public var position: SIMD3<Float> {
        return target + direction * distance
    }

    public var right: SIMD3<Float> {
        return SIMD3<Float>(cos(yaw), 0, -sin(yaw))
    }

    public var up: SIMD3<Float> {
        let sinPitch = sin(pitch)
        return SIMD3<Float>(-sinPitch * sin(yaw), cos(pitch), -sinPitch * cos(yaw))
    }

    public var zoomFactor: Float {
        return framedDistance / distance
    }

    public mutating func refit(aspect: Float) {
        let distance = ModelPreviewOrbit.framingDistance(radius: radius, fieldOfView: fieldOfView, aspect: aspect)
        let factor = self.distance / framedDistance
        framedDistance = distance
        self.distance = clampDistance(distance * factor)
    }

    public mutating func rotate(dx: Float, dy: Float) {
        yaw -= dx * ModelPreviewOrbit.rotationSpeed
        pitch = min(max(pitch + dy * ModelPreviewOrbit.rotationSpeed, -ModelPreviewOrbit.maxPitch), ModelPreviewOrbit.maxPitch)
    }

    public mutating func zoom(scale: Float) {
        guard scale.isFinite, scale > 0 else {
            return
        }
        distance = clampDistance(distance / scale)
    }

    public mutating func pan(dx: Float, dy: Float, viewHeight: Float) {
        guard viewHeight > 0 else {
            return
        }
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
        yaw = ModelPreviewOrbit.defaultYaw
        pitch = ModelPreviewOrbit.defaultPitch
        target = .zero
        distance = framedDistance
    }

    private func clampDistance(_ value: Float) -> Float {
        return min(max(value, minDistance), maxDistance)
    }
}
