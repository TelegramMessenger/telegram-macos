import CoreLocation
import PlatformServices

final class MacLocation: PlatformLocation {
    private let isEnabled: () -> Bool
    private let makeManager: () -> CLLocationManager

    init(isEnabled: @escaping () -> Bool = CLLocationManager.locationServicesEnabled, makeManager: @escaping () -> CLLocationManager = { CLLocationManager() }) {
        self.isEnabled = isEnabled
        self.makeManager = makeManager
    }

    func requestFix(accuracy: PlatformLocationAccuracy, completion: @escaping (Result<PlatformLocationFix, PlatformLocationError>) -> Void) -> PlatformObservation {
        let request = MacLocationRequest(completion)
        DispatchQueue.main.async { [isEnabled, makeManager] in request.start(accuracy: accuracy, isEnabled: isEnabled, makeManager: makeManager) }
        return PlatformBlockObservation { request.cancel() }
    }
}

private final class MacLocationRequest: NSObject, CLLocationManagerDelegate {
    private let lock = NSLock()
    private var completion: ((Result<PlatformLocationFix, PlatformLocationError>) -> Void)?
    private var manager: CLLocationManager?
    private var requestedAuthorization = false
    private var requestedLocation = false

    init(_ completion: @escaping (Result<PlatformLocationFix, PlatformLocationError>) -> Void) {
        self.completion = completion
    }

    private var isActive: Bool { lock.withLock { completion != nil } }

    func start(accuracy: PlatformLocationAccuracy, isEnabled: () -> Bool, makeManager: () -> CLLocationManager) {
        guard isActive else { return }
        guard isEnabled() else { return finish(.failure(.disabled)) }
        let manager = makeManager()
        self.manager = manager
        switch accuracy {
        case .neighborhood: manager.desiredAccuracy = kCLLocationAccuracyThreeKilometers
        case .street: manager.desiredAccuracy = kCLLocationAccuracyHundredMeters
        }
        manager.delegate = self
        let status: CLAuthorizationStatus
        if #available(macOS 11.0, *) { status = manager.authorizationStatus } else { status = CLLocationManager.authorizationStatus() }
        locationManager(manager, didChangeAuthorization: status)
    }

    func cancel() {
        lock.withLock { completion = nil }
        DispatchQueue.main.async { self.stop() }
    }

    private func stop() {
        manager?.delegate = nil
        manager?.stopUpdatingLocation()
        manager = nil
    }

    private func finish(_ result: Result<PlatformLocationFix, PlatformLocationError>) {
        let completion: ((Result<PlatformLocationFix, PlatformLocationError>) -> Void)? = lock.withLock {
            defer { self.completion = nil }
            return self.completion
        }
        stop()
        completion?(result)
    }

    func locationManager(_ manager: CLLocationManager, didChangeAuthorization status: CLAuthorizationStatus) {
        guard self.manager === manager, isActive else { return }
        switch status {
        case .authorizedAlways, .authorizedWhenInUse: break
        case .denied: return finish(.failure(.denied))
        case .restricted: return finish(.failure(.restricted))
        case .notDetermined:
            guard !requestedAuthorization else { return }
            requestedAuthorization = true
            if #available(macOS 10.15, *) { return manager.requestWhenInUseAuthorization() }
        @unknown default: return finish(.failure(.denied))
        }
        guard !requestedLocation else { return }
        requestedLocation = true
        if #available(macOS 10.14, *), status != .notDetermined { manager.requestLocation() } else { manager.startUpdatingLocation() }
    }

    @available(macOS 11.0, *)
    func locationManagerDidChangeAuthorization(_ manager: CLLocationManager) {
        locationManager(manager, didChangeAuthorization: manager.authorizationStatus)
    }

    func locationManager(_ manager: CLLocationManager, didFailWithError error: Error) {
        guard self.manager === manager else { return }
        finish(.failure((error as? CLError)?.code == .denied ? .denied : .unavailable))
    }

    func locationManager(_ manager: CLLocationManager, didUpdateLocations locations: [CLLocation]) {
        guard self.manager === manager else { return }
        let fix = locations.reversed().lazy.compactMap(PlatformLocationFix.init).first
        finish(fix.map(Result.success) ?? .failure(.unavailable))
    }
}

extension PlatformLocationFix {
    init?(_ location: CLLocation) {
        var courseAccuracy: Double?, speedAccuracy: Double?
        if #available(macOS 10.15.4, *) { courseAccuracy = location.courseAccuracy }
        if #available(macOS 10.15, *) { speedAccuracy = location.speedAccuracy }
        let hasAltitude = location.verticalAccuracy.isFinite && location.verticalAccuracy >= 0
        self.init(latitude: location.coordinate.latitude, longitude: location.coordinate.longitude, accuracy: location.horizontalAccuracy,
                  altitude: hasAltitude ? location.altitude : nil, altitudeAccuracy: hasAltitude ? location.verticalAccuracy : nil,
                  course: location.course, courseAccuracy: courseAccuracy, speed: location.speed, speedAccuracy: speedAccuracy, date: location.timestamp)
    }
}
