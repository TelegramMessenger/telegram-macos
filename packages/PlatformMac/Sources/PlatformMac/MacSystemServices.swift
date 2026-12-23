import AppKit
import AuthenticationServices
import CoreLocation
import PlatformServices

final class MacGeocoder: PlatformGeocoder {
    private func run(_ start: (CLGeocoder, @escaping CLGeocodeCompletionHandler) -> Void, _ completion: @escaping (CLPlacemark?) -> Void) -> PlatformObservation {
        let geocoder = CLGeocoder()
        start(geocoder) { placemarks, _ in completion(placemarks?.first) }
        return PlatformBlockObservation { geocoder.cancelGeocode() }
    }

    func place(at coordinate: PlatformCoordinate, completion: @escaping (PlatformPlace?) -> Void) -> PlatformObservation {
        run({ $0.reverseGeocodeLocation(CLLocation(latitude: coordinate.latitude, longitude: coordinate.longitude), completionHandler: $1) }) {
            completion($0.map { PlatformPlace(street: $0.thoroughfare, city: $0.locality, country: $0.country, countryCode: $0.isoCountryCode, state: $0.administrativeArea) })
        }
    }

    func coordinate(of address: String, completion: @escaping (PlatformCoordinate?) -> Void) -> PlatformObservation {
        run({ $0.geocodeAddressString(address, completionHandler: $1) }) {
            completion($0?.location.flatMap { PlatformCoordinate(latitude: $0.coordinate.latitude, longitude: $0.coordinate.longitude) })
        }
    }
}

final class MacPasskeys: NSObject, PlatformPasskeys, ASAuthorizationControllerDelegate, ASAuthorizationControllerPresentationContextProviding {
    private var pending: (controller: AnyObject, anchor: NSWindow, completion: (PlatformPasskeyAssertion?) -> Void)?

    func assert(relyingParty: String, challenge: Data, anchor: PlatformWindow?, completion: @escaping (PlatformPasskeyAssertion?) -> Void) {
        guard #available(macOS 12.0, *), let window = anchor as? NSWindow else { return completion(nil) }
        let request = ASAuthorizationPlatformPublicKeyCredentialProvider(relyingPartyIdentifier: relyingParty).createCredentialAssertionRequest(challenge: challenge)
        let controller = ASAuthorizationController(authorizationRequests: [request])
        controller.delegate = self
        controller.presentationContextProvider = self
        pending = (controller, window, completion)
        controller.performRequests()
    }

    private func finish(_ assertion: PlatformPasskeyAssertion?) {
        let completion = pending?.completion
        pending = nil
        completion?(assertion)
    }

    @available(macOS 12.0, *)
    func authorizationController(controller: ASAuthorizationController, didCompleteWithAuthorization authorization: ASAuthorization) {
        guard #available(macOS 13.0, *), let credential = authorization.credential as? ASAuthorizationPlatformPublicKeyCredentialAssertion else { return }
        finish(PlatformPasskeyAssertion(credentialID: credential.credentialID, clientDataJSON: credential.rawClientDataJSON, authenticatorData: credential.rawAuthenticatorData, signature: credential.signature, userID: credential.userID))
    }

    @available(macOS 12.0, *)
    func authorizationController(controller: ASAuthorizationController, didCompleteWithError error: Error) {
        finish(nil)
    }

    @available(macOS 12.0, *)
    func presentationAnchor(for controller: ASAuthorizationController) -> ASPresentationAnchor {
        pending!.anchor
    }
}
