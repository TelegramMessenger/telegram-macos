import AppWiring
import FeatureNavigation
import InputDataUI
import Localization
import LoomCore
import PlatformServices
import SettingsUI
@testable import StarsUI
import SwiftSignalKit
import TelegramApi
import TelegramContext
@_spi(Testing) @testable import TelegramCore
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
        let context = try account(), id = EnginePeer.Id(namespace: Namespaces.Peer.CloudUser, id: ._internalFromInt64Value(77))
        let stored = expectation(description: "stored")
        _ = context.engine.messages.debugApplySampleUpdates { updatePeersCustom(transaction: $0, peers: [wiringUser(id, "Ada", "Lovelace")]) { $1 } }.start(completed: { stored.fulfill() })
        wait(for: [stored], timeout: 30)
        var shownWidth: Int?
        let avatars = LoomPeerAvatars.make(account: context.account, fallback: nil)
        let request = avatars.loadImage("peer:\(id.toInt64()):letters:30", size: CGSize(width: 120, height: 120), scale: 1) { image, _ in shownWidth = image?.width }
        withExtendedLifetime(avatars) { waitUntil("the letters of the person") { shownWidth == 120 } }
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

    private let server = PendingPageServer("getStarGiftWithdrawalUrl", "account.getPassword", "account.getTmpPassword")
    private let link = Api.payments.StarGiftWithdrawalUrl.starGiftWithdrawalUrl(.init(url: "https://fragment.com/gift"))

    func testAGiftWithAnExportDateGoesToTheBlockchainWithoutAWallet() throws {
        for (date, row, isLoaded) in [(1, "Send via Blockchain", false), (nil, .null, true), (.max, "Send via Blockchain", true), (1, "Send via Blockchain", true)] as [(Int32?, Value, Bool)] {
            var question: LoomQuestion?
            LoomAsk.presentProvider = { _, _, _, _, asked, _, _, _ in question = asked }
            let page = try giftPage(until: date, in: window, server, isLoaded: isLoaded)
            XCTAssertEqual(OpenedScreen.opened.last?.state["destinationTitle"], row)
            page.screen.onPublish?("blockchain")
            var isSelf: Value?
            if case let .record(fields)? = question?.header?.state["header"] { isSelf = fields["isSelf"] }
            XCTAssertEqual(isSelf, date == 1 ? true : nil)
        }
    }

    func testAGiftIsNoLongerAskedForAfterAnotherChoice() throws {
        let page = try giftPage(in: window, server), alice = wiringUser(EnginePeer.Id(72), "Alice")
        (page.screen.images as? any LoomPeerAvatarSource)?.update([alice])
        watch("stars.gift.transfer.confirm", "alerts.progress_modal")
        let choices: [(String, () -> Void)] = [
            ("a click on the spinner", { OpenedScreen.screen?.onResult?("cancel") }),
            ("the row again", { page.screen.onPublish?("blockchain") }),
            ("Alice", { page.screen.onPublish?(.string(alice.id.toInt64().description)) }),
            ("the page begins to close", { page.screen.onPublish?("leave") }),
            ("the page is closed", { page.close(animationType: .none) })
        ]
        for (index, (name, choose)) in choices.enumerated() {
            let shown = OpenedScreen.opened.count
            sendToTheBlockchain(page, server)
            waitUntil("The spinner is there") { OpenedScreen.opened.dropFirst(shown).last?.id == "alerts.progress_modal" }
            choose()
            waitUntil(name, timeout: 2) { server.cancellations.with { $0 } == index + 1 }
            server.refuse("PASSWORD_HASH_INVALID")
            settle()
        }
        XCTAssertEqual(OpenedScreen.opened.map(\.id).filter { $0 != "alerts.progress_modal" }, ["stars.gift.transfer", "stars.gift.transfer.confirm"])
    }

    func testEveryAnswerAboutAGiftIsTold() throws {
        let other = PortableWindow(size: CGSize(width: 900, height: 640)), page = try giftPage(in: other, server)
        let token = TemporaryTwoStepPasswordToken(token: Data([1]), validUntilDate: .max, requiresBiometrics: false)
        var told: [String] = [], answer: ((Value) -> Void)?
        LinkHooks.openExternalLink = { link, _ in told.append(link) }
        LoomAsk.presentProvider = { window, request, _, _, _, _, _, reply in
            guard window === other, case let .record(notice) = request else { return }
            told.append(["title", "text", "ok"].map { notice[$0]?.text ?? ($0 == "ok" && notice["single"]?.isTruthy == true ? translate(key: "Modal.OK", []) : "") }.joined(separator: "|"))
            answer = reply
        }
        _ = try account().engine.itemCache.put(collectionId: Namespaces.CachedItemCollection.cachedTwoStepToken, id: EngineDataBuffer("\u{1}"), item: token).start()
        let check = translate(key: "Gift.Withdraw.SecurityCheck", []), rules = translate(key: "Gift.Withdraw.SecurityRequirements", [])
        let fresh = "\(check)|\(rules)\(translate(key: "Gift.Withdraw.ComeBackLater", []))|OK"
        let answers: [([String], String)] = [
            (["FLOOD_WAIT_60"], "Telegram|\(translate(key: "Login.FloodWait", []))|OK"),
            (["Not today"], "Telegram|Not today|OK"),
            (["a link"], "https://fragment.com/gift"),
            (["an unsafe link"], "Telegram|\(translate(key: "UnknownError", []))|OK"),
            (["GIFT_REFUSED"], "Telegram|\(translate(key: "UnknownError", []))|OK"),
            ([], "input.password"),
            (["TMP_PASSWORD_INVALID", "PASSWORD_HASH_INVALID"], "input.password"),
            (["GIFT_REFUSED"], "input.password"),
            (["a link"], "input.password"),
            (["PASSWORD_TOO_FRESH_60"], fresh),
            (["SESSION_TOO_FRESH_60"], fresh),
            (["PASSWORD_MISSING"], "\(check)|\(rules)|\(translate(key: "Gift.Withdraw.SetupTwoStepAuth", []))"),
            ([], "input.password")
        ]
        for (step, (replies, expected)) in answers.enumerated() {
            let notices = told.count
            sendToTheBlockchain(page, server)
            for reply in replies {
                waitUntil("\(step): \(reply)") { server.requestCount == 1 }
                if reply.hasSuffix(" link") { try server.reply { (reply == "a link" ? link : .starGiftWithdrawalUrl(.init(url: "http://fragment.com/gift"))).serialize($0, true) } }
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

    func testThePasswordPageTellsWhatIsWrongAndOpensTheLink() throws {
        sendToTheBlockchain(try giftPage(in: window, server), server)
        server.refuse("PASSWORD_HASH_INVALID")
        waitUntil("The password page is there") { OpenedScreen.opened.last?.id == "input.password" }
        let check = try XCTUnwrap(OpenedScreen.opened.last?.native["check"] as? (String) -> Signal<Never, String>)
        var told: [String] = []
        _ = check("").start(error: { told.append($0) })
        waitUntil("An empty password is wrong") { told == ["wrong"] }
        let answers: [RequestStarGiftWithdrawalError] = [.limitExceeded, .serverProvided(text: "Not today"), .generic, .twoStepAuthMissing, .twoStepAuthTooFresh(60), .authSessionTooFresh(60)]
        let rules = translate(key: "Gift.Withdraw.SecurityRequirements", []).replacingOccurrences(of: "**", with: ""), later = rules + translate(key: "Gift.Withdraw.ComeBackLater", [])
        XCTAssertEqual(answers.map(\.passwordPageText), [translate(key: "Login.FloodWait", []), "Not today", "", rules, later, later])
        let prime = try XCTUnwrap(Data(base64Encoded: "xxyuucaxyQSObFIvcPE/c5gNQCOOPiHBSTTQN1Y9kw9IGYoKp8FAWCKUk9IlMPTb+jNvbgrJJROVQ67UTM58NyD9UfaUWHBaxozU/mtrE6vcl0ZRKWkyhFTxj6+MWV9kJHf+lrsqlB1bzR1KyMxJiAcI+ps3jjxPOpBgvuZ8+aSkppWBEFGQfhYnU7VrD2tBDbp02KhLKhSzFE4O8ShHVP0X7ZUNWWW0ud1GWC2xF40WnGvEZbDW/5yjko/vW5rk5Bj8Feg+vqD4f6n/Xu1wBQ3tKEn0e/lZ2VaFDOkphR8NgRX2NbEF7i5OFdBLJFS/b0+t8DSxBAMRnNjjuS/MWw=="))
        let rule = Api.PasswordKdfAlgo.passwordKdfAlgoSHA256SHA256PBKDF2HMACSHA512iter100000SHA256ModPow(.init(salt1: .init(data: Data([1])), salt2: .init(data: Data([2])), g: 3, p: .init(data: prime)))
        let password = Api.account.Password.password(.init(flags: 4, currentAlgo: rule, srpB: .init(data: Data(repeating: 1, count: 256)), srpId: 1, hint: nil, emailUnconfirmedPattern: nil, newAlgo: .passwordKdfAlgoUnknown,
                                                           newSecureAlgo: .securePasswordKdfAlgoUnknown, secureRandom: .init(), pendingResetDate: nil, loginEmailPattern: nil))
        let token = Api.account.TmpPassword.tmpPassword(.init(tmpPassword: .init(data: Data([1])), validUntil: .max))
        var isAccepted = false
        LinkHooks.openExternalLink = { link, _ in told.append(link) }
        _ = check("test").start(completed: { isAccepted = true })
        for write in [{ password.serialize($0, true) }, { token.serialize($0, true) }, { [link] in link.serialize($0, true) }] as [(TelegramApi.Buffer) -> Void] {
            waitUntil("The server is asked") { server.requestCount == 1 }
            try server.reply(write)
        }
        waitUntil("The password is accepted") { isAccepted }
        XCTAssertEqual(told, ["wrong", "https://fragment.com/gift"])
    }
}

extension WiringTestCase {
    func giftPage(until date: Int32? = 1, in window: PlatformWindow, _ server: PendingPageServer, isLoaded: Bool = true) throws -> LoomScreenModal {
        let context = try account(server: server), gifts = ProfileGiftsContext(account: context.account, peerId: context.peerId)
        _ = context.engine.messages.debugApplySampleUpdates { $0.updatePeersInternal(isLoaded ? [wiringUser(context.peerId, "Me")] : []) { $1 } }.start()
        waitUntil("The own person is there") { (context.myPeer != nil) == isLoaded }
        AppHooks.install { nil }
        AppHooks.installAvatars()
        watch("stars.gift.transfer", "input.password", asModal: true)
        OpenedScreen.answer = .null
        let gift = StarGift.UniqueGift(id: 1, giftId: 1, title: "Desk Calendar", number: 42, slug: "DeskCalendar-42", owner: nil, attributes: [], availability: .init(issued: 100, total: 1000), giftAddress: nil, resellAmounts: nil, resellForTonOnly: false, releasedBy: nil, valueAmount: nil, valueCurrency: nil, valueUsdAmount: nil, flags: [], themePeerId: nil, peerColor: nil, hostPeerId: nil, minOfferStars: nil, craftChancePermille: nil)
        presentGiftTransfer(context: context, window: window, analyticsPeerId: context.peerId, inherited: nil, gift: gift, reference: .slug(slug: gift.slug), giftsContext: gifts, canExportDate: date, transferStars: nil, transfer: { _, _ in nil }, transferred: {})
        addTeardownBlock { LoomModals.closeAll(in: window) }
        return try XCTUnwrap(LoomModals.controllers(in: window).last as? LoomScreenModal)
    }

    func sendToTheBlockchain(_ page: LoomScreenModal, _ server: PendingPageServer) {
        let told = LoomAsk.presentProvider
        defer { LoomAsk.presentProvider = told }
        LoomAsk.presentProvider = { _, _, _, _, _, _, _, reply in reply(LoomAsk.answer(button: "ok", checked: false)) }
        page.screen.onPublish?("blockchain")
        waitUntil("The server is asked") { server.requestCount == 1 }
    }
}
