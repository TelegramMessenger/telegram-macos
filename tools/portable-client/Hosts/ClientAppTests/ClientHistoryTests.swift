@testable import ClientApp
import Foundation
import LoomCore
import Postbox
import SwiftSignalKit
import TelegramCore
import XCTest

final class ClientHistoryTests: XCTestCase {
    private let mira = PeerId(namespace: Namespaces.Peer.CloudUser, id: PeerId.Id._internalFromInt64Value(2))
    private let tomas = PeerId(namespace: Namespaces.Peer.CloudUser, id: PeerId.Id._internalFromInt64Value(3))

    private func open(_ sample: SampleApp, _ peer: PeerId) throws {
        try XCTUnwrap(sample.app.screens["chats"]).send("open", [.string("chat-\(peer.toInt64())")])
        try sample.settle("history") { sample.app.screens["history"]?.value("rows").asList?.isEmpty == false }
    }

    func testPinIsOfferedOnlyWhereTheChatAllowsIt() throws {
        let sample = try SampleApp(self, opensSettings: false), pin = sample.app.strings.localized("Message.Context.Pin")
        func menu() -> [String] {
            let history = sample.app.screens["history"]
            if let key = history?.value("rows").asList?.last?.fields?["k"] { _ = history?.emitted?("drawnRow", [key, "menu"]) }
            sample.draw()
            return sample.app.window?.value("menu").asList?.compactMap { $0.fields?["title"]?.asString } ?? []
        }
        func offered() -> Bool {
            defer { _ = sample.app.window?.emitted?("menuClosed", []) }
            return menu().contains(pin)
        }
        func allow(_ allowed: Bool, in peer: PeerId) {
            _ = first(sample.account.postbox.transaction { transaction in
                transaction.updatePeerCachedData(peerIds: [peer]) { ($1 as? CachedUserData ?? CachedUserData()).withUpdatedCanPinMessages(allowed) }
            })
        }
        try open(sample, tomas)
        XCTAssertFalse(offered())
        allow(true, in: tomas)
        try sample.settle("menu with Pin") { offered() }
        try open(sample, mira)
        try sample.settle("menu with Pin") { menu().contains(pin) }
        allow(false, in: mira)
        sample.draw(20)
        try sample.pick(pin)
        sample.draw(20)
        XCTAssertEqual(sample.dialog, "")
        XCTAssertFalse(offered())
    }
}
