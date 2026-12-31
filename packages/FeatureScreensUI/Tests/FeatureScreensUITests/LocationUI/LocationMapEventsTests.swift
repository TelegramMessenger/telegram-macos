import Foundation
import InputDataUI
import LoomCompiler
import LoomApp; import LoomCore
import LoomUI
import PlatformServices
import SwiftSignalKit
import TelegramCore
import XCTest
@testable import FeatureScreensUI

final class LocationMapEventsTests: FeaturePageTestCase {
    private final class FakeMap: PlatformPreviewMap {
        let surface = LoomHostView()
        var host: PlatformHost { surface }
        var style = PlatformMapStyle.standard, showsUserLocation = false, movesUnderPointer = false
        var focuses: [(coordinate: PlatformCoordinate?, span: Double, animated: Bool)] = [], pins: [(pin: PlatformMapPin, coordinate: PlatformCoordinate)] = []
        var label = "", isDark: Bool?, corners: [CGFloat] = []
        var onEvent: ((PlatformMapEvent) -> Void)?
        func focus(_ coordinate: PlatformCoordinate?, span: Double, animated: Bool) {
            focuses.append((coordinate, span, animated))
            onEvent?(.regionWillChange)
        }
        func zoom(by _: Double) {}
        func coordinate(at _: CGPoint) -> PlatformCoordinate? { nil }
        func setAccessibilityLabel(_ label: String) { self.label = label }
        func setAppearance(isDark: Bool) { self.isDark = isDark }
        func roundCorners(_ radius: CGFloat) { corners.append(radius) }
        func setPin(_ pin: PlatformMapPin, at coordinate: PlatformCoordinate) { pins.append((pin, coordinate)) }
    }

    private let map = FakeMap()

    private func update(_ control: LocationMapView, _ source: String, theme: LoomTheme = .dark, animated: Bool = true) throws {
        let document = try LoomCompiler.compile("state source = \"\"\nMedia(source).cornerRadius(20).accessibility(\"Location\", role: \"image\")")
        let runtime = LoomRustSession(document: document, initialState: ["source": .string(source)], trust: .app)
        try XCTUnwrap(LoomScreenView(map.surface, changed: control.update)).update(runtime.root, theme: theme, animated: animated)
    }

    private func point(_ latitude: Double, _ longitude: Double) -> PlatformCoordinate? { PlatformCoordinate(latitude: latitude, longitude: longitude) }

    func testVenuePinsReportPressesAndTheUserPosition() throws {
        var reported: [Value] = []
        let control = try XCTUnwrap(LocationMapView(map: map) { reported.append($0) })
        XCTAssertNil(LocationMapView(map: nil) { _ in })
        try update(control, "location-preview:25.2,55.3,,0")
        XCTAssertEqual(map.pins.map(\.coordinate), [point(25.2, 55.3)])
        guard case .icon? = map.pins.first?.pin.artwork else { return XCTFail("The venue pin is an icon") }
        map.pins.first?.pin.press?()
        map.onEvent?(.regionWillChange)
        map.onEvent?(.locationDenied)
        map.onEvent?(.userLocation(try XCTUnwrap(PlatformLocationFix(latitude: 1, longitude: 2, accuracy: 5, date: Date()))))
        XCTAssertEqual(reported, ["pin", "denied", .record(["latitude": .double(1), "longitude": .double(2)])])
        XCTAssertTrue(control.view === map.surface)
    }

    func testAVenueRequestWaitsForTheLayoutAndRunsOnce() throws {
        let control = try XCTUnwrap(LocationMapView(map: map) { _ in })
        try update(control, "location-preview:1,2,,0")
        XCTAssertEqual(map.isDark, true)
        XCTAssertTrue(map.focuses.isEmpty)
        map.surface.frame.size = CGSize(width: 420, height: 560)
        map.surface.frame.size = CGSize(width: 420, height: 500)
        try update(control, "location-preview:1,2,,0", theme: .light)
        XCTAssertEqual(map.isDark, false)
        for invalid in ["location-preview:91,2,,1", "location-preview:1,2,,1:1,2,2", "location-preview:1,2,,1:1,2", "location-preview:1,2,,1:1,x,0.05", ""] { try update(control, invalid) }
        try update(control, "location-preview:1,2,,1:3,4,0.005")
        XCTAssertEqual(map.focuses.map(\.coordinate), [point(1, 2), point(3, 4)])
        XCTAssertEqual(map.focuses.map(\.span), [0.05, 0.005])
        XCTAssertEqual(map.focuses.map(\.animated), [false, true])
    }

    private func live(peer: EnginePeer? = nil, author: @escaping (EnginePeer.Id) -> Signal<EnginePeer?, NoError> = { _ in .never() },
                      avatar: @escaping (EnginePeer, CGFloat) -> Signal<LoomPixelImage?, NoError> = { _, _ in .never() }, changed: @escaping (Value) -> Void = { _ in }) throws -> LocationMapView {
        let control = try XCTUnwrap(LocationMapView(peer: peer, map: map, author: author, avatar: avatar, changed: changed))
        map.surface.frame.size = CGSize(width: 380, height: 330)
        return control
    }

    func testALivePinIsFollowedUntilTheUserMovesTheMap() throws {
        var events: [Value] = []
        let control = try live(changed: { events.append($0) })
        try update(control, "location-preview:10,20,,0")
        try update(control, "location-preview:11,20,,0")
        map.onEvent?(.regionWillChange)
        try update(control, "location-preview:12,20,,0")
        XCTAssertEqual(map.focuses.map(\.coordinate), [point(10, 20), point(11, 20), point(12, 20)])
        XCTAssertEqual(map.focuses.map(\.animated), [false, true, true])
        map.movesUnderPointer = true
        try update(control, "location-preview:13,20,,0")
        XCTAssertEqual(map.focuses.count, 4)
        map.onEvent?(.regionWillChange)
        XCTAssertEqual(events, ["pan"])
        try update(control, "location-preview:14,20,,0:13,20,0.05")
        XCTAssertEqual(map.focuses.count, 4)
        XCTAssertEqual(map.pins.last?.coordinate, point(14, 20))
        try update(control, "location-preview:14,20,,1", animated: false)
        try update(control, "location-preview:15,20,,1", animated: false)
        XCTAssertEqual(map.focuses.suffix(2).map(\.coordinate), [point(14, 20), point(15, 20)])
        XCTAssertEqual(map.focuses.suffix(2).map(\.animated), [true, false])
        XCTAssertEqual(map.focuses.map(\.span), Array(repeating: 0.05, count: 6))
    }

    func testLiveMapsKeepTheirLabelCornersAndIgnoreInvalidPoints() throws {
        var events: [Value] = []
        let control = try live(changed: { events.append($0) })
        for invalid in ["location-preview:91,2,,0", "location-preview:1,2,", "location-preview:1,2,,x", "location-preview:x,2,,0", "location-preview:"] { try update(control, invalid) }
        XCTAssertTrue(map.pins.isEmpty)
        XCTAssertNil(map.isDark)
        try update(control, "location-preview:1,2,,0")
        XCTAssertEqual(map.label, "Location")
        XCTAssertEqual(map.corners, [0, 20])
        try update(control, "location-preview:1,2,,0", theme: .light)
        map.surface.frame.size = CGSize(width: 380, height: 300)
        XCTAssertEqual(map.corners, [0, 20, 0, 0])
        XCTAssertEqual(map.pins.count, 1)
        map.pins.last?.pin.press?()
        XCTAssertEqual(events, ["pin"])
    }

    private func avatarRequest() -> PlatformMapPin.AvatarLoader? {
        guard case let .avatar(load)? = map.pins.last?.pin.artwork else { return nil }
        return load
    }

    func testTheMessageAuthorReplacesTheChatPeerOnThePin() throws {
        let chat = EnginePeer.user(testUser(1)), author = EnginePeer.user(testUser(2)), answers = ValuePipe<EnginePeer?>()
        var requested: [EnginePeer.Id] = [], drawn: [(EnginePeer.Id, CGFloat)] = []
        let control = try live(peer: chat, author: { requested.append($0); return answers.signal() }, avatar: { drawn.append(($0.id, $1)); return .single(nil) })
        let source = "location-preview:1,2,\(author.id.toInt64()),0"
        try update(control, source)
        try update(control, source)
        XCTAssertEqual(requested, [author.id])
        XCTAssertEqual(map.pins.count, 1)
        _ = avatarRequest()?(2) { _ in }
        answers.putNext(author)
        XCTAssertEqual(map.pins.map(\.coordinate), [point(1, 2), point(1, 2)])
        _ = avatarRequest()?(3) { _ in }
        XCTAssertEqual(drawn.map(\.0), [chat.id, author.id])
        XCTAssertEqual(drawn.map(\.1), [2, 3])
        try update(control, "location-preview:1,2,,0")
        answers.putNext(nil)
        XCTAssertEqual(map.pins.count, 3)
        _ = avatarRequest()?(2) { _ in }
        XCTAssertEqual(drawn.last?.0, chat.id)
    }

    func testACancelledAvatarIsNotShown() throws {
        let images = ValuePipe<LoomPixelImage?>()
        try update(try live(), "location-preview:1,2,,0")
        XCTAssertNil(avatarRequest())
        try update(try live(peer: .user(testUser(1)), avatar: { _, _ in images.signal() }), "location-preview:1,2,,0")
        var shown = 0
        let request = try XCTUnwrap(avatarRequest())(2) { _ in shown += 1 }
        images.putNext(nil)
        request.cancel()
        images.putNext(nil)
        XCTAssertEqual(shown, 1)
    }

    func testAnotherWindowKeepsItsOwnPinAndLocationEvents() throws {
        let other = FakeMap()
        var events: [Value] = []
        let first = try live(), second = try XCTUnwrap(LocationMapView(map: other) { events.append($0) })
        try update(second, "location-preview:3,4,,0")
        try update(first, "location-preview:5,6,,1")
        map.onEvent?(.locationDenied)
        other.pins.first?.pin.press?()
        XCTAssertEqual(events, ["pin"])
        XCTAssertEqual(other.pins.map(\.coordinate), [point(3, 4)])
        XCTAssertEqual(map.pins.last?.coordinate, point(5, 6))
        withExtendedLifetime(second) {}
    }

    func testMapEventsStopWithTheirOwner() throws {
        weak var released: LocationMapView?
        try autoreleasepool {
            let control = try live()
            released = control
            try update(control, "location-preview:1,2,,0")
        }
        XCTAssertNil(released)
        let focuses = map.focuses.count
        map.onEvent?(.regionWillChange)
        map.surface.frame.size = CGSize(width: 100, height: 100)
        XCTAssertEqual(map.focuses.count, focuses)
    }
}
