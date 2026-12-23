@testable import ClientApp
import Foundation
import Postbox
import TelegramCore
import XCTest

final class ClientCardTests: XCTestCase {
    private func card(_ media: Media, label: String = "Contact", peer: Peer? = nil, links: Bool = true) -> ClientParagraph {
        var peers = SimpleDictionary<PeerId, Peer>()
        if let peer { peers[peer.id] = peer }
        let message = Message(stableId: 1, stableVersion: 0, id: MessageId(peerId: SamplePeers.id(5), namespace: Namespaces.Message.Cloud, id: 1), globallyUniqueId: nil, groupingKey: nil, groupInfo: nil,
                              threadId: nil, timestamp: 1_700_000_000, flags: [.Incoming], tags: [], globalTags: [], localTags: [], customTags: [], forwardInfo: nil, author: nil, text: "",
                              attributes: [], media: [media], peers: peers, associatedMessages: SimpleDictionary(), associatedMessageIds: [], associatedMedia: [:], associatedThreadInfo: nil, associatedStories: [:])
        return ClientParagraph.media(label, message: message, side: "incoming", allowsLinks: links)
    }

    func testSharedContactOnlyOpensAnAvailableUserWhenLinksAreAllowed() {
        let user = SamplePeers.user(7)
        let contact = TelegramMediaContact(firstName: "  Noor\n", lastName: " Ali ", phoneNumber: "+1 202 555 0146", peerId: user.id, vCardData: "private details")
        let visible = card(contact, peer: user)
        XCTAssertEqual(visible.kind, .preview)
        XCTAssertEqual(visible.runs.map(\.text).joined(), "Contact\nNoor Ali\n" + formatPhoneNumber(contact.phoneNumber))
        XCTAssertEqual(visible.runs.map(\.link), Array(repeating: ClientLink.peer + String(user.id.toInt64()), count: 3))
        let restricted = SamplePeers.user(7, restriction: PeerAccessRestrictionInfo(rules: [RestrictionRule(platform: "all")]))
        for hidden in [card(contact), card(contact, peer: SamplePeers.user(7, nil)), card(contact, peer: restricted), card(contact, peer: user, links: false)] {
            XCTAssertEqual(hidden.runs.map(\.text), visible.runs.map(\.text))
            XCTAssertTrue(hidden.runs.allSatisfy { $0.link.isEmpty })
        }
    }

    func testNumberOnlyContactDoesNotRepeatTheNumberOrExposeVCardData() {
        let number = TelegramMediaContact(firstName: "", lastName: " ", phoneNumber: "12025550146", peerId: nil, vCardData: nil)
        XCTAssertEqual(card(number).runs.map(\.text).joined(), "Contact\n" + formatPhoneNumber(number.phoneNumber))
        let empty = TelegramMediaContact(firstName: " ", lastName: "", phoneNumber: "", peerId: nil, vCardData: "not a display name")
        XCTAssertEqual(card(empty, label: "Kontakt").runs.map(\.text), ["Kontakt"])
    }

    func testInvalidPhoneDoesNotBecomeANameOrAClippedNumber() {
        let user = SamplePeers.user(7)
        for number in ["unknown", "+", String(repeating: "1", count: 65)] {
            let contact = TelegramMediaContact(firstName: "", lastName: "", phoneNumber: number, peerId: user.id, vCardData: nil)
            let fallback = card(contact, peer: user)
            XCTAssertEqual(fallback.runs.map(\.text), ["Contact"])
            XCTAssertEqual(fallback.runs.first?.link, "")
        }
    }

    func testVenueAndPlainPinKeepLatitudeThenLongitudeWithoutOpeningAnExternalMap() {
        let venue = MapVenue(title: "Reading Room", address: "5\nMarket Street", provider: nil, id: nil, type: nil)
        let pin = TelegramMediaMap(latitude: 51.5, longitude: -0.125, heading: nil, accuracyRadius: nil, venue: venue)
        let place = card(pin, label: "Map")
        XCTAssertEqual(place.runs.map(\.text).joined(), "Map\nReading Room\n5 Market Street\n51.500000, -0.125000")
        XCTAssertTrue(place.runs.allSatisfy { $0.link.isEmpty })
        let address = MapGeoAddress(country: "JP", state: nil, city: "Kyoto", street: nil)
        let street = TelegramMediaMap(latitude: 35, longitude: 135, heading: nil, accuracyRadius: nil, venue: nil, address: address)
        XCTAssertEqual(card(street, label: "Map").runs.map(\.text).joined(), "Map\nKyoto, JP\n35.000000, 135.000000")
        let edge = TelegramMediaMap(latitude: -90, longitude: 180, heading: nil, accuracyRadius: nil, venue: nil)
        XCTAssertEqual(card(edge, label: "Map").runs.map(\.text).joined(), "Map\n-90.000000, 180.000000")
    }

    func testLiveLocationsAndInvalidCoordinatesKeepTheOriginalLabel() {
        let inputs: [(Double, Double, Int32?)] = [(1, 2, 60), (0, 0, nil), (.nan, 2, nil), (1, .infinity, nil), (-91, 2, nil), (1, 181, nil)]
        for (lat, lon, timeout) in inputs {
            let map = TelegramMediaMap(latitude: lat, longitude: lon, heading: nil, accuracyRadius: nil, venue: nil, liveBroadcastingTimeout: timeout)
            let place = card(map, label: "Karte")
            XCTAssertEqual(place.kind, .plain)
            XCTAssertEqual(place.runs.map(\.text), ["Karte"])
        }
    }
}
