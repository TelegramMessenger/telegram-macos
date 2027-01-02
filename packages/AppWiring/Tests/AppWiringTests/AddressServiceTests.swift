import AppWiring
import Foundation
import InputDataUI
import LoomCore
import LoomUI
import PlatformServices
@testable import TelegramCore
import XCTest

final class AddressServiceTests: WiringTestCase {
    private final class Addresses: PlatformGeocoder {
        func place(at coordinate: PlatformCoordinate, completion: @escaping (PlatformPlace?) -> Void) -> PlatformObservation {
            completion(PlatformPlace(street: nil, city: "Riga", country: "Latvia", countryCode: "LV", state: nil))
            return PlatformBlockObservation {}
        }

        func coordinate(of address: String, completion: @escaping (PlatformCoordinate?) -> Void) -> PlatformObservation {
            completion(nil)
            return PlatformBlockObservation {}
        }
    }

    private func open(_ id: String, _ addresses: Addresses?, state: [String: Value] = [:]) throws -> LoomScreenModal {
        Platform.install(Platform.headless(geocoder: addresses))
        AppData.install(libraries) { call, _ in AppCall.account(call)?.loomAppData }
        let pages = LoomUIEnvironment { [libraries] in
            var page = LoomUIContext(theme: .light, localize: { $0 })
            page.libraries = libraries
            return page
        }
        let modal = try XCTUnwrap(LoomScreens.modal(id, environment: pages, account: account(), state: state))
        modal.screen.loadViewIfNeeded(CGRect(x: 0, y: 0, width: 440, height: 900))
        return modal
    }

    private func element(_ id: String, in modal: LoomScreenModal) -> Element? {
        modal.screen.platformView?.updateNow()
        return modal.screen.platformView?.element(withId: id)
    }

    func testAPickedPointShowsItsAddressOrThatItIsUnknown() throws {
        for (addresses, address) in [(nil, "Location.Send.ThisLocation.Unknown"), (Addresses(), "Riga, Latvia")] as [(Addresses?, String)] {
            let modal = try open("location.picker", addresses)
            modal.screen.handle("mapEvent", [["event": "drag"]])
            modal.screen.handle("mapEvent", [["event": "did", "latitude": .double(56.95), "longitude": .double(24.1)]])
            waitUntil(address) { element("current", in: modal)?.style.accessibilityValue == .string(address) }
        }
    }

    func testTheLocationOfASessionCanBeClickedOnlyWhereItCanBeLookedUp() throws {
        try account().activeSessionsContext.addSession(RecentAccountSession(hash: 7, deviceModel: "iPhone", platform: "iOS", systemVersion: "26", apiId: 1, appName: "Telegram", appVersion: "12",
                                                                            creationDate: 0, activityDate: 0, ip: "", country: "Latvia", region: "", flags: []))
        for addresses in [nil, Addresses()] {
            let modal = try open("sessions.session", addresses, state: ["sessionId": "7"])
            waitUntil("The page shows the location") { element("location", in: modal) != nil }
            XCTAssertEqual(element("location-preview", in: modal) != nil, addresses != nil)
        }
    }
}
