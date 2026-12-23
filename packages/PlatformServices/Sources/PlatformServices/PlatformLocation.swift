import Foundation

public struct PlatformLocationFix: Equatable {
    public let latitude: Double
    public let longitude: Double
    public let accuracy: Double
    public let altitude: Double?
    public let altitudeAccuracy: Double?
    public let course: Double?
    public let courseAccuracy: Double?
    public let speed: Double?
    public let speedAccuracy: Double?
    public let date: Date

    public init?(latitude: Double, longitude: Double, accuracy: Double, altitude: Double? = nil, altitudeAccuracy: Double? = nil, course: Double? = nil, courseAccuracy: Double? = nil, speed: Double? = nil, speedAccuracy: Double? = nil, date: Date) {
        guard (-90 ... 90).contains(latitude), (-180 ... 180).contains(longitude), accuracy.isFinite, accuracy >= 0 else { return nil }
        func measured(_ value: Double?) -> Double? { value.flatMap { $0.isFinite && $0 >= 0 ? $0 : nil } }
        self.latitude = latitude
        self.longitude = longitude
        self.accuracy = accuracy
        self.altitude = altitude.flatMap { $0.isFinite ? $0 : nil }
        self.altitudeAccuracy = measured(altitudeAccuracy)
        self.course = measured(course).flatMap { $0 < 360 ? $0 : nil }
        self.courseAccuracy = self.course == nil ? nil : measured(courseAccuracy)
        self.speed = measured(speed)
        self.speedAccuracy = self.speed == nil ? nil : measured(speedAccuracy)
        self.date = date
    }
}

public enum PlatformLocationAccuracy: Hashable {
    case neighborhood, street
}

public enum PlatformLocationError: Error, Hashable {
    case disabled, restricted, denied, unavailable
}

public protocol PlatformLocation: AnyObject {
    func requestFix(accuracy: PlatformLocationAccuracy, completion: @escaping (Result<PlatformLocationFix, PlatformLocationError>) -> Void) -> PlatformObservation
}

public final class HeadlessLocation: PlatformLocation {
    public var result: Result<PlatformLocationFix, PlatformLocationError>

    public init(result: Result<PlatformLocationFix, PlatformLocationError> = .failure(.disabled)) {
        self.result = result
    }

    public func requestFix(accuracy: PlatformLocationAccuracy, completion: @escaping (Result<PlatformLocationFix, PlatformLocationError>) -> Void) -> PlatformObservation {
        let work = DispatchWorkItem { [result] in completion(result) }
        DispatchQueue.main.async(execute: work)
        return PlatformBlockObservation { work.cancel() }
    }
}
