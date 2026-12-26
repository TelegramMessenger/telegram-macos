import AppWiring
import AvatarEditorUI
import FeatureNavigation
import InputDataUI
import LoomCore
import LoomUI
import PlatformServices
import Postbox
import SettingsUI
@testable import StarsUI
import SwiftSignalKit
import TelegramApi
import TelegramContext
import TelegramCore
import TelegramEngineBackend
import TelegramUtils
import XCTest

final class SettingsWiringTests: WiringTestCase {
    func testEveryAppInstallsThePagesOfTheSettings() throws {
        AppActions.unregister(.settingsDownloadAndApplyCloudTheme)
        AppHooks.install { nil }
        let context = try account()
        XCTAssertNotNil(AppActions.perform(.chatPreview, context, .settings))
        XCTAssertNotNil(AppActions.perform(.chatPreview, context, .editor))
        XCTAssertTrue(AppActions.isRegistered(.settingsDownloadAndApplyCloudTheme))
    }

    func testAnAvatarFindsItsPersonWithoutThePageHandingItOver() throws {
        AppHooks.installAvatars()
        let context = try account(), id = PeerId(namespace: Namespaces.Peer.CloudUser, id: ._internalFromInt64Value(77))
        let person = TelegramUser(id: id, accessHash: nil, firstName: "Ada", lastName: "Lovelace", username: nil, phone: nil, photo: [], botInfo: nil, restrictionInfo: nil, flags: [], emojiStatus: nil, usernames: [], storiesHidden: nil, nameColor: nil, backgroundEmojiId: nil, profileColor: nil, profileBackgroundEmojiId: nil, subscriberCount: nil, verificationIconFileId: nil)
        let stored = expectation(description: "stored")
        _ = context.account.postbox.transaction { updatePeersCustom(transaction: $0, peers: [person]) { $1 } }.start(completed: { stored.fulfill() })
        wait(for: [stored], timeout: 30)
        var shown: LoomPixelImage?
        let avatars = LoomPeerAvatars.make(account: context.account, fallback: nil)
        let request = avatars.loadImage("peer:\(id.toInt64()):letters:30", size: CGSize(width: 120, height: 120), scale: 1) { image, _ in shown = image }
        withExtendedLifetime(avatars) { waitUntil("the letters of the person") { shown?.width == 120 } }
        request?.cancel()
    }

    func testTheStatesOfAVideoAvatarReachTheSettingsPageInOrder() {
        let states: [VideoAvatarState] = [.start(thumb: "/missing/thumb.jpg"), .progress(0.5), .complete(thumb: "/missing/thumb.jpg", video: "/missing/film.mp4", keyFrame: 1.5), .error]
        var received: [VideoAvatarState] = []
        let done = expectation(description: "all states")
        let subscription = (prepareAvatarVideoImages(Signal<VideoAvatarState, NoError> { subscriber in
            states.forEach(subscriber.putNext)
            subscriber.putCompletion()
            return EmptyDisposable
        }, includeCompleted: true)).start(next: { received.append($0.0) }, completed: { done.fulfill() })
        wait(for: [done], timeout: 30)
        subscription.dispose()
        XCTAssertEqual(received, [.start(thumb: "/missing/thumb.jpg"), .progress(0.5), .complete(thumb: "/missing/thumb.jpg", video: "/missing/film.mp4", keyFrame: 1.5), .error])
    }

    func testStarsAndPremiumAreAnsweredForEveryApp() {
        AppHooks.install { nil }
        XCTAssertTrue(AppActions.isRegistered(.featureShowPremiumLimit) && AppActions.isRegistered(.featureShowFileLimit) && AppActions.isRegistered(.featureShowMultigift))
        XCTAssertTrue(AppActions.isRegistered(.starsOpenMarketplaceWallet) && AppActions.isRegistered(.starsSendOnchainGiftOffer) && AppActions.isRegistered(.starsGiftMoveToGiftsAction))
        let pages: [Any.Type] = [GiftOrder.self, PaymentSheet.self, StarReceipt.self, GiftPresentation.self, GiftResaleAssets.self, GiftAlbumAssets.self, StarsScreenContext.self]
        XCTAssertTrue(pages.allSatisfy { $0 is any LoomPageBackend.Type })
    }

    private var question: ModalAlertRequest?
    private let server = PendingPageServer("getStarGiftWithdrawalUrl")

    private func giftPage(until date: Int32? = 1, in window: PlatformWindow) throws -> LoomScreenModal {
        let context = try account(server: server), gifts = ProfileGiftsContext(account: context.account, peerId: context.peerId)
        AppHooks.install { nil }
        watch("stars.gift.transfer", "input.password", asModal: true)
        OpenedScreen.answer = .null
        AlertsLoomScreens.makeAlert = { [weak self] in self?.question = $0; return nil }
        let gift = StarGift.UniqueGift(id: 1, giftId: 1, title: "Desk Calendar", number: 42, slug: "DeskCalendar-42", owner: nil, attributes: [], availability: .init(issued: 100, total: 1000), giftAddress: nil, resellAmounts: nil, resellForTonOnly: false, releasedBy: nil, valueAmount: nil, valueCurrency: nil, valueUsdAmount: nil, flags: [], themePeerId: nil, peerColor: nil, hostPeerId: nil, minOfferStars: nil, craftChancePermille: nil)
        presentGiftTransfer(context: context, window: window, analyticsPeerId: context.peerId, inherited: nil, gift: gift, reference: .slug(slug: gift.slug), giftsContext: gifts, canExportDate: date, transferStars: nil, transfer: { _, _ in nil }, transferred: {})
        addTeardownBlock { LoomModals.closeAll(in: window) }
        return try XCTUnwrap(LoomModals.controllers(in: window).last as? LoomScreenModal)
    }

    private func sendToTheBlockchain(_ page: LoomScreenModal) {
        page.screen.onPublish?("blockchain")
        question?.completion(ModalAlertResult())
        waitUntil("The server is asked") { server.requestCount == 1 }
    }

    func testAGiftWithAnExportDateGoesToTheBlockchainWithoutAWallet() throws {
        for (date, row) in [(nil, .null), (.max, "Send via Blockchain"), (1, "Send via Blockchain")] as [(Int32?, Value)] {
            let page = try giftPage(until: date, in: window)
            XCTAssertEqual(OpenedScreen.opened.last?.state["destinationTitle"], row)
            page.screen.onPublish?("blockchain")
            XCTAssertEqual(question != nil, date == 1)
        }
    }

    func testAGiftIsNoLongerAskedForAfterAnotherChoice() throws {
        let page = try giftPage(in: window), alice = wiringUser(PeerId(72), "Alice")
        (page.screen.images as? any LoomPeerAvatarSource)?.update([alice])
        watch("stars.gift.transfer.confirm", "alerts.progress_modal")
        let choices: [(String, () -> Void)] = [
            ("a click on the spinner", { OpenedScreen.screen?.onResult?("cancel") }),
            ("the row again", { page.screen.onPublish?("blockchain") }),
            ("Alice", { page.screen.onPublish?(.string(alice.id.toInt64().description)) }),
            ("the page begins to close", { page.screen.onPublish?("leave") }),
            ("the page is closed", { page.close(animationType: .noneDelayed(duration: 0)) })
        ]
        for (index, (name, choose)) in choices.enumerated() {
            sendToTheBlockchain(page)
            waitUntil("The spinner is there") { OpenedScreen.opened.last?.id == "alerts.progress_modal" }
            choose()
            waitUntil(name, timeout: 2) { server.cancellations.with { $0 } == index + 1 }
            server.refuse("PASSWORD_HASH_INVALID")
            settle()
        }
        XCTAssertEqual(OpenedScreen.opened.map(\.id).filter { $0 != "alerts.progress_modal" }, ["stars.gift.transfer", "stars.gift.transfer.confirm"])
    }

    func testEveryAnswerAboutAGiftIsTold() throws {
        let other = PortableWindow(size: CGSize(width: 900, height: 640)), page = try giftPage(in: other)
        let open = LinkHooks.openExternalLink
        let link = Api.payments.StarGiftWithdrawalUrl.starGiftWithdrawalUrl(.init(url: "https://fragment.com/gift"))
        let token = TemporaryTwoStepPasswordToken(token: Data([1]), validUntilDate: .max, requiresBiometrics: false)
        var told: [String] = [], answer: ((Value) -> Void)?
        defer { LinkHooks.openExternalLink = open }
        LinkHooks.openExternalLink = { link, _ in told.append(link) }
        LoomAsk.presentProvider = { window, request, _, _, _, _, _, reply in
            guard window === other, case let .record(notice) = request else { return }
            told.append(["title", "text", "ok"].map { notice[$0]?.text ?? "" }.joined(separator: "|"))
            answer = reply
        }
        _ = try account().account.postbox.transaction { $0.putItemCacheEntry(id: ItemCacheEntryId(collectionId: Namespaces.CachedItemCollection.cachedTwoStepToken, key: ValueBoxKey("\u{1}")), entry: CodableEntry(token)!) }.start()
        let fresh = "\(L.gift.withdrawSecurityCheck)|\(L.gift.withdrawSecurityRequirements)\(L.gift.withdrawComeBackLater)|OK"
        let answers: [([String], String)] = [
            (["FLOOD_WAIT_60"], "Telegram|\(L.login.floodWait)|OK"),
            (["Not today"], "Telegram|Not today|OK"),
            (["a link"], "https://fragment.com/gift"),
            (["GIFT_REFUSED"], "input.password"),
            ([], "input.password"),
            (["TMP_PASSWORD_INVALID", "PASSWORD_HASH_INVALID"], "input.password"),
            (["GIFT_REFUSED"], "input.password"),
            (["a link"], "input.password"),
            (["PASSWORD_TOO_FRESH_60"], fresh),
            (["SESSION_TOO_FRESH_60"], fresh),
            (["PASSWORD_MISSING"], "\(L.gift.withdrawSecurityCheck)|\(L.gift.withdrawSecurityRequirements)|\(L.gift.withdrawSetupTwoStepAuth)"),
            ([], "input.password")
        ]
        for (step, (replies, expected)) in answers.enumerated() {
            let notices = told.count
            sendToTheBlockchain(page)
            for reply in replies {
                waitUntil("\(step): \(reply)") { server.requestCount == 1 }
                if reply == "a link" { try server.reply { link.serialize($0, true) } }
                else { server.refuse(reply, code: ["FLOOD_WAIT_60": 420, "Not today": 406][reply] ?? 400) }
            }
            waitUntil("\(step): \(expected)") { told.count + OpenedScreen.opened.count == step + 2 }
            XCTAssertEqual(told.count > notices ? told.last : OpenedScreen.opened.last?.id, expected, "\(step)")
            server.refuse("SESSION_TOO_FRESH_60")
        }
        settle()
        XCTAssertEqual(told.count + OpenedScreen.opened.count, answers.count + 1, "An answer that comes too late opens nothing")
        XCTAssertTrue(LoomModals.controllers(in: window).isEmpty)
        watch("settings.twostep")
        answer?(LoomAsk.answer(button: "ok", checked: false))
        XCTAssertEqual(OpenedScreen.opened.last?.id, "settings.twostep")
    }

    func testAnAnswerAfterThePasswordIsToldOnThePasswordPage() throws {
        sendToTheBlockchain(try giftPage(in: window))
        server.refuse("PASSWORD_HASH_INVALID")
        waitUntil("The password page is there") { OpenedScreen.opened.last?.id == "input.password" }
        let check = try XCTUnwrap(OpenedScreen.opened.last?.native["check"] as? (String) -> Signal<Never, String>)
        var told: [String] = []
        _ = check("").start(error: { told.append($0) })
        waitUntil("An empty password is wrong") { told == ["wrong"] }
        let answers: [RequestStarGiftWithdrawalError] = [.limitExceeded, .serverProvided(text: "Not today"), .generic, .twoStepAuthMissing, .twoStepAuthTooFresh(60), .authSessionTooFresh(60)]
        let rules = L.gift.withdrawSecurityRequirements.replacingOccurrences(of: "**", with: ""), later = rules + L.gift.withdrawComeBackLater
        XCTAssertEqual(answers.map(\.passwordPageText), [L.login.floodWait, "Not today", "", rules, later, later])
    }
}
