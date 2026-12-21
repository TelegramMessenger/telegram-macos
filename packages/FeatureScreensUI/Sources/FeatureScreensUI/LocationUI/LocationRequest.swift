import Foundation
import CoreLocation
import SwiftSignalKit

public enum UserLocationResult: Equatable { case success(CLLocation) }

public enum UserLocationError: Equatable { case restricted, notDetermined, denied, wifiRequired, disabled }

private final class UserLocationRequest: NSObject, CLLocationManagerDelegate {
    private let isCancelled = Atomic(value: false)
    private var subscriber: Subscriber<UserLocationResult, UserLocationError>?, manager: CLLocationManager?
    private var requestedAuthorization = false, requestedLocation = false
    private let accuracy: CLLocationAccuracy
    init(subscriber: Subscriber<UserLocationResult, UserLocationError>, accuracy: CLLocationAccuracy) {
        (self.subscriber, self.accuracy) = (subscriber, accuracy)
        super.init()
    }
    private var active: Subscriber<UserLocationResult, UserLocationError>? { isCancelled.with { $0 } ? nil : subscriber }
    func start() {
        guard active != nil else { return stop() }
        guard CLLocationManager.locationServicesEnabled() else { return fail(.disabled) }
        let manager = CLLocationManager()
        self.manager = manager
        manager.desiredAccuracy = accuracy
        manager.delegate = self
        let status: CLAuthorizationStatus = if #available(macOS 11.0, *) { manager.authorizationStatus } else { CLLocationManager.authorizationStatus() }
        locationManager(manager, didChangeAuthorization: status)
    }

    func cancel() {
        _ = isCancelled.swap(true)
        Queue.mainQueue().async { self.stop() }
    }

    private func stop() {
        manager?.delegate = nil
        manager?.stopUpdatingLocation()
        (manager, subscriber) = (nil, nil)
    }

    private func fail(_ error: UserLocationError) {
        guard let active else { return }
        stop()
        active.putError(error)
    }

    func locationManager(_ manager: CLLocationManager, didChangeAuthorization status: CLAuthorizationStatus) {
        guard self.manager === manager, active != nil else { return }
        switch status {
        case .authorizedAlways, .authorizedWhenInUse: break
        case .denied: return fail(.denied)
        case .restricted: return fail(.restricted)
        case .notDetermined:
            guard !requestedAuthorization else { return }
            requestedAuthorization = true
            if #available(macOS 10.15, *) { return manager.requestWhenInUseAuthorization() }
        @unknown default: return fail(.denied)
        }
        guard !requestedLocation else { return }
        requestedLocation = true
        if #available(macOS 10.14, *), status != .notDetermined { manager.requestLocation() } else { manager.startUpdatingLocation() }
    }

    @available(macOS 11.0, *)
    func locationManagerDidChangeAuthorization(_ manager: CLLocationManager) { locationManager(manager, didChangeAuthorization: manager.authorizationStatus) }
    func locationManager(_ manager: CLLocationManager, didFailWithError error: Error) {
        if self.manager === manager { fail((error as? CLError)?.code == .denied ? .denied : .wifiRequired) }
    }
    func locationManager(_ manager: CLLocationManager, didUpdateLocations locations: [CLLocation]) {
        guard self.manager === manager, let active else { return }
        guard let location = locations.last(where: { $0.horizontalAccuracy >= 0 && $0.horizontalAccuracy.isFinite && CLLocationCoordinate2DIsValid($0.coordinate) }) else { return fail(.wifiRequired) }
        stop()
        active.putNext(.success(location))
        active.putCompletion()
    }
}

public func requestUserLocation(accuracy: CLLocationAccuracy = kCLLocationAccuracyThreeKilometers) -> Signal<UserLocationResult, UserLocationError> {
    return Signal { subscriber in
        let request = UserLocationRequest(subscriber: subscriber, accuracy: accuracy)
        Queue.mainQueue().async { request.start() }
        return ActionDisposable { request.cancel() }
    }
}
