import Foundation
#if (os(Linux) || os(Windows)) && canImport(_FoundationICU)
import _FoundationICU
#endif

@available(macOS 13, *)
struct PlatformDistance {
    private let locale: Locale
    private let value: Double
    private let unit: String
    private let symbol: String

    init?(meters: Double, locale: Locale) {
        guard meters.isFinite, meters >= 0 else { return nil }
        self.locale = locale
        let system = locale.measurementSystem
        let us = system == .us, uk = system == .uk
        let cutoff: Double = us ? 289.56 : uk ? 304.8 : 950
        if meters >= cutoff {
            let miles = us || uk
            let distance = meters / (miles ? 1609.344 : 1000)
            value = distance < 10 ? (distance * 10).rounded() / 10 : distance.rounded()
            (unit, symbol) = miles ? ("mile", "mi") : ("kilometer", "km")
        } else {
            let distance = us ? (meters / 0.3048).nextUp : uk ? (meters / 0.9144).nextUp : abs(meters)
            (unit, symbol) = us ? ("foot", "ft") : uk ? ("yard", "yd") : ("meter", "m")
            if uk || us && distance < 30 {
                value = uk && distance >= 10 ? (distance / 10).rounded() * 10 : (distance / 5).rounded(.down) * 5
            } else if distance < 5 {
                value = distance.rounded(.down)
            } else {
                let step: Double = distance < 30 ? 5 : distance < 100 ? 10 : distance < 500 ? 50 : 100
                value = (distance / step).rounded() * step
            }
        }
    }

    var abbreviated: String {
        String(format: value == value.rounded() ? "%.0f" : "%.1f", locale: locale, value) + " " + symbol
    }

    var formatted: String {
        #if (os(Linux) || os(Windows)) && canImport(_FoundationICU)
        #if compiler(>=6.3)
        let unumf_openForSkeletonAndLocale = swift_unumf_openForSkeletonAndLocale
        let unumf_close = swift_unumf_close
        let unumf_openResult = swift_unumf_openResult
        let unumf_closeResult = swift_unumf_closeResult
        let unumf_formatDouble = swift_unumf_formatDouble
        let unumf_resultToString = swift_unumf_resultToString
        #endif
        var status = U_ZERO_ERROR
        let skeleton = Array("unit/\(unit) unit-width-full-name .#".utf16)
        guard let formatter = unumf_openForSkeletonAndLocale(skeleton, Int32(skeleton.count), locale.identifier, &status) else { return abbreviated }
        defer { unumf_close(formatter) }
        guard status.rawValue <= 0, let result = unumf_openResult(&status) else { return abbreviated }
        defer { unumf_closeResult(result) }
        guard status.rawValue <= 0 else { return abbreviated }
        unumf_formatDouble(formatter, value, result, &status)
        var buffer = [UInt16](repeating: 0, count: 512)
        let count = unumf_resultToString(result, &buffer, Int32(buffer.count), &status)
        guard status.rawValue <= 0, count > 0, count <= buffer.count else { return abbreviated }
        return String(decoding: buffer.prefix(Int(count)), as: UTF16.self)
        #else
        return abbreviated
        #endif
    }
}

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

package final class PendingLocationRequest<Value>: PlatformObservation {
    package enum CancellationOrder { case replyFirst, observationsFirst }

    private let cancellationOrder: CancellationOrder
    private var started = false
    private let onMain: (@escaping () -> Void) -> Void
    private let lock = NSLock()
    private var completion: ((Value) -> Void)?
    private var observations: [PlatformObservation]? = []

    package init(cancellationOrder: CancellationOrder, onMain: @escaping (@escaping () -> Void) -> Void = { DispatchQueue.main.async(execute: $0) }, completion: @escaping (Value) -> Void) {
        self.cancellationOrder = cancellationOrder
        self.onMain = onMain
        self.completion = completion
    }

    deinit {
        cancel()
    }

    package var isActive: Bool {
        lock.withLock { observations != nil }
    }

    package func beginNextStage() -> Bool {
        lock.withLock {
            guard observations != nil, !started else { return false }
            started = true
            return true
        }
    }

    @discardableResult
    package func keep(_ observation: PlatformObservation) -> Bool {
        let active: Bool = lock.withLock {
            observations?.append(observation)
            return observations != nil
        }
        if !active {
            observation.cancel()
        }
        return active
    }

    package func cancel() {
        switch cancellationOrder {
        case .replyFirst:
            _ = takeCompletion()
            _ = end()
        case .observationsFirst:
            _ = end()
            _ = takeCompletion()
        }
    }

    package func finish(_ value: Value) {
        guard end() else { return }
        onMain { [weak self] in
            self?.takeCompletion()?(value)
        }
    }

    private func takeCompletion() -> ((Value) -> Void)? {
        lock.withLock {
            defer { completion = nil }
            return completion
        }
    }

    private func end() -> Bool {
        let ended: [PlatformObservation]? = lock.withLock {
            defer { observations = nil }
            return observations
        }
        guard let ended else { return false }
        ended.forEach { $0.cancel() }
        return true
    }
}
