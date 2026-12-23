@testable import ClientApp
import Foundation
import LoomCore
import Postbox
import SwiftSignalKit
import TelegramCore
import XCTest

final class SampleProfile {
    let labels: ClientLabels
    let avatars: ClientAvatars
    let window: Screen
    private(set) var backend: ClientAccount?
    private(set) var pages: ClientPages?
    private let sample: SampleApp

    init(_ test: XCTestCase) throws {
        sample = try SampleApp(test)
        labels = ClientLabels(sample.app.strings, events: sample.app.events, account: sample.account.peerId)
        avatars = ClientAvatars(labels, pictures: ClientPictures(sample.account))
        window = try XCTUnwrap(sample.app.window)
        let handled = window.emitted
        window.emitted = { [weak self] name, values in self?.pages?.handle(name) == true || handled?(name, values) == true }
    }

    var account: Account { sample.account }
    var page: Screen? { sample.page }
    var modal: Screen? { sample.app.screens["modal"] }

    func open(_ id: PeerId) throws -> Screen {
        let made = ClientAccount(account, accounts: sample.app.session.accounts, labels: labels, avatars: avatars, sample: true, proxy: .single(.null), passcode: ClientPasscode(sample.app.lock, manager: sample.app.session.manager), manager: sample.app.session.manager)
        (backend, pages) = (made, ClientPages(sample.app, account: made, labels: labels, avatars: avatars))
        pages?.profile(id)
        return try XCTUnwrap(page)
    }

    func wait(_ seconds: Double = 15, until done: () -> Bool) -> Bool {
        let end = Date().addingTimeInterval(seconds)
        try? sample.settle("") { done() || Date() > end }
        return done()
    }

    func tap(_ name: String) throws { try sample.tap(name) }

    func act(_ title: String = "Navigation.Done") throws { try sample.act(labels.text(title)) }

    func shown(_ part: String) -> [String: Value]? { window.value(part).fields?.reduce(into: [:]) { $0[$1.key] = $1.value } }

    var button: [String: Value] {
        _ = wait(0.05) { false }
        return shown("page")?["action"]?.fields?.reduce(into: [:]) { $0[$1.key] = $1.value } ?? [:]
    }

    func dialog(_ answer: String = "ok") throws -> [String: String] {
        XCTAssertTrue(wait { shown("dialog") != nil })
        let values = try XCTUnwrap(self.shown("dialog"))
        _ = window.emitted?("answered", [.string(answer)])
        XCTAssertTrue(wait { window.value("dialog") == .null })
        return values.compactMapValues(\.asString)
    }

    func peer(_ id: PeerId) -> Peer? {
        var found: Peer?, isRead = false
        let _ = (account.postbox.transaction { $0.getPeer(id) } |> deliverOnMainQueue).start(next: { (found, isRead) = ($0, true) })
        _ = wait { isRead }
        return found
    }
}

extension SamplePeers {
    static func channel(_ number: Int64, _ rights: TelegramChatAdminRightsFlags?, owner: Bool = false, broadcast: Bool = false, _ status: TelegramChannelParticipationStatus = .member, banned: TelegramChatBannedRightsFlags = []) -> TelegramChannel {
        TelegramChannel(id: id(number, Namespaces.Peer.CloudChannel), accessHash: nil, title: "", username: nil, photo: [], creationDate: 0, version: 0, participationStatus: status,
                        info: broadcast ? .broadcast(TelegramChannelBroadcastInfo(flags: [])) : .group(TelegramChannelGroupInfo(flags: [])), flags: owner ? [.isCreator] : [], restrictionInfo: nil,
                        adminRights: rights.map { TelegramChatAdminRights(rights: $0) }, bannedRights: nil, defaultBannedRights: TelegramChatBannedRights(flags: banned, untilDate: 0), usernames: [], storiesHidden: nil, nameColor: nil,
                        backgroundEmojiId: nil, profileColor: nil, profileBackgroundEmojiId: nil, emojiStatus: nil, approximateBoostLevel: nil, subscriptionUntilDate: nil, verificationIconFileId: nil, sendPaidMessageStars: nil, linkedMonoforumId: nil)
    }
}

class SampleProfileTests: XCTestCase {
    private static var opened: SampleProfile?

    override class func tearDown() { opened = nil }

    func sample() throws -> SampleProfile {
        if Self.opened == nil { Self.opened = try SampleProfile(self) }
        return try XCTUnwrap(Self.opened)
    }
}
