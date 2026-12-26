import AppAnalytics
import AppWiring
import ColorPalette
import Foundation
import InputDataUI
import InviteLinksUI
import LoomCore
import LoomUI
import PeerInfoUI
import PlatformServices
import Postbox
import StarsUI
@testable import SettingsUI
import SwiftSignalKit
import TelegramContext
import TelegramCore
import TelegramEngineBackend
import TelegramTheme
import ThemeSettings
import WebAppUI
import XCTest

final class PortableActionWiringTests: WiringTestCase {
    func testNotificationAuthorizationStatusReadsPlatformAndAccountHooks() throws {
        let notifications = StubNotifications()
        Platform.install(Platform.headless(pasteboard: pasteboard, notifications: notifications, filePanels: panels))
        AppHooks.install { nil }
        XCTAssertTrue(AppActions.isRegistered(.notificationAuthorizationStatus))

        let cases: [(PlatformNotificationAuthorization, [NotificationAuthorizationStatus])] = [
            (.notDetermined, [.notDetermined]),
            (.denied, [.denied]),
            (.authorized, [.authorized]),
            (.provisional, [.provisional]),
            (.unsupported, []),
        ]
        for (input, expected) in cases {
            notifications.status = input
            var emitted: [NotificationAuthorizationStatus] = []
            let done = expectation(description: "Read status \(input)")
            let disposable = (AppHooks.notificationAuthorizationStatus |> deliverOnMainQueue).start(next: {
                emitted.append($0)
            }, completed: {
                done.fulfill()
            })
            wait(for: [done], timeout: 5)
            disposable.dispose()
            XCTAssertEqual(emitted, expected)
        }

        let context = try account()
        notifications.status = .denied
        var denied: NotificationAuthorizationStatus?
        let deniedDone = expectation(description: "Recurrent denied")
        let deniedDisposable = (try XCTUnwrap(AppActions.perform(.notificationAuthorizationStatus, context)) |> take(1) |> deliverOnMainQueue).start(next: {
            denied = $0
            deniedDone.fulfill()
        })
        wait(for: [deniedDone], timeout: 5)
        deniedDisposable.dispose()
        XCTAssertEqual(denied, .denied)

        var shown: NotificationAuthorizationStatus?
        let page = try XCTUnwrap(NotificationPage(LoomScreenArguments(account: context)))
        let showing = (page.authorization |> deliverOnMainQueue).start(next: { shown = $0 })
        waitUntil("The page of notifications learns the status") { shown == .denied }
        showing.dispose()

        notifications.status = .unsupported
        var fallback: NotificationAuthorizationStatus?
        let fallbackDone = expectation(description: "Unsupported falls back to authorized")
        let fallbackDisposable = (try XCTUnwrap(AppActions.perform(.notificationAuthorizationStatus, context)) |> take(1) |> deliverOnMainQueue).start(next: {
            fallback = $0
            fallbackDone.fulfill()
        })
        wait(for: [fallbackDone], timeout: 5)
        fallbackDisposable.dispose()
        XCTAssertEqual(fallback, .authorized)
    }

    func testRecurrentNotificationStatusStopsPollingWhenWindowIsNotKey() {
        let keyWindow = ValuePromise<Bool>(false)
        let reads = Atomic<Int>(value: 0)
        var emitted: [NotificationAuthorizationStatus] = []
        let signal = AppHooks.recurrentNotificationAuthorizationStatus(keyWindow: keyWindow.get(), status: { done in
            let count = reads.modify { $0 + 1 }
            done(count == 1 ? .denied : .authorized)
        }, interval: 0.03)
        let token = (signal |> deliverOnMainQueue).start(next: { emitted.append($0) })
        defer { token.dispose() }
        RunLoop.main.run(until: Date().addingTimeInterval(0.09))
        XCTAssertEqual(reads.with { $0 }, 1)
        XCTAssertEqual(emitted, [.denied])
        keyWindow.set(true)
        RunLoop.main.run(until: Date().addingTimeInterval(0.11))
        XCTAssertGreaterThanOrEqual(reads.with { $0 }, 3)
        XCTAssertEqual(emitted, [.denied, .authorized])
        keyWindow.set(false)
        RunLoop.main.run(until: Date().addingTimeInterval(0.02))
        let paused = reads.with { $0 }
        RunLoop.main.run(until: Date().addingTimeInterval(0.09))
        XCTAssertEqual(reads.with { $0 }, paused)
    }

    func testBrowserOpenInvoicePresentsStarsAndPaymentsModals() throws {
        AppHooks.install { nil }
        XCTAssertTrue(AppActions.isRegistered(.browserOpenInvoice))
        watch("stars.purchase", "payments.checkout", asModal: true)

        let context = try account(), origin = Analytics.shared.unresolvedContext()
        var results: [String] = []

        let xtrInvoice = TelegramMediaInvoice(title: "Stars", description: "Pack", photo: nil, receiptMessageId: nil, currency: "XTR", totalAmount: 100, startParam: "stars", extendedMedia: nil, subscriptionPeriod: nil, flags: [], version: TelegramMediaInvoice.lastVersion)
        OpenedScreen.answer = nil
        AppActions.perform(.browserOpenInvoice, context, (xtrInvoice, "missing-slug", window, origin, { results.append($0) }))
        waitUntil("Missing modal reports failure") { results == ["failed"] }

        OpenedScreen.answer = .null
        AppActions.perform(.browserOpenInvoice, context, (xtrInvoice, "stars-slug", window, origin, { results.append($0) }))
        waitUntil("Stars modal opens") { OpenedScreen.opened.count == 2 }
        XCTAssertEqual(OpenedScreen.opened[1].id, "stars.purchase")
        let starsCompletion: ((StarPurchaseCompletionStatus) -> Void)? = OpenedScreen.opened[1].native("completion")
        starsCompletion?(.paid(messageId: nil, peerId: nil))
        XCTAssertEqual(results, ["failed", "paid"])

        OpenedScreen.answer = .string("paid")
        let usdInvoice = TelegramMediaInvoice(title: "Coffee", description: "Cup", photo: nil, receiptMessageId: nil, currency: "USD", totalAmount: 500, startParam: "coffee", extendedMedia: nil, subscriptionPeriod: nil, flags: [], version: TelegramMediaInvoice.lastVersion)
        AppActions.perform(.browserOpenInvoice, context, (usdInvoice, "coffee-slug", window, origin, { results.append($0) }))
        waitUntil("Payments modal opens") { OpenedScreen.opened.count == 3 }
        XCTAssertEqual(OpenedScreen.opened[2].id, "payments.checkout")
        XCTAssertEqual(OpenedScreen.opened[2].state["slug"], .string("coffee-slug"))
        XCTAssertEqual(results, ["failed", "paid", "paid"])
    }

    func testPeerInfoInviteLinksAndFragmentActionsAreWired() throws {
        AppHooks.install { nil }
        AppHooks.installProfile()
        XCTAssertTrue(AppActions.isRegistered(.peerInfoMakeInviteLinksManager) && AppActions.isRegistered(.peerInfoOpenFragment))

        let context = try account()
        let channelId = PeerId(namespace: Namespaces.Peer.CloudChannel, id: ._internalFromInt64Value(77))
        let created = try XCTUnwrap(AppActions.perform(.peerInfoMakeInviteLinksManager, context, channelId) ?? nil)
        XCTAssertTrue(created.raw is InviteLinkStore)

        var count: Int32?
        let done = expectation(description: "Initial invite link count")
        let disposable = (created.effectiveCount |> take(1) |> deliverOnMainQueue).start(next: {
            count = $0
            done.fulfill()
        })
        wait(for: [done], timeout: 5)
        disposable.dispose()
        XCTAssertEqual(count, 0)
    }

    func testSettingsDownloadAndApplyCloudThemeAppliesStoredPalette() throws {
        AppHooks.install { nil }
        XCTAssertTrue(AppActions.isRegistered(.settingsDownloadAndApplyCloudTheme))

        let context = try account()
        let emptyTheme = TelegramTheme(id: 1, accessHash: 0, slug: "empty", emoticon: nil, title: "Empty", file: nil, settings: nil, isCreator: false, isDefault: false, installCount: nil)
        let emptyDone = expectation(description: "Empty cloud theme completes")
        let emptyDisposable = try XCTUnwrap(AppActions.perform(.settingsDownloadAndApplyCloudTheme, context, (emptyTheme, nil, false))).start(completed: {
            emptyDone.fulfill()
        })
        wait(for: [emptyDone], timeout: 5)
        emptyDisposable.dispose()

        let resource = LocalFileMediaResource(fileId: 881)
        let bytes = Data(dayClassicPalette.withUpdatedWallpaper(.none).toString.utf8)
        context.account.postbox.mediaBox.storeResourceData(resource.id, data: bytes, synchronous: true)
        let file = TelegramMediaFile(fileId: MediaId(namespace: Namespaces.Media.CloudFile, id: 881), partialReference: nil, resource: resource, previewRepresentations: [], videoThumbnails: [], immediateThumbnailData: nil, mimeType: "application/x-tgtheme-macos", size: Int64(bytes.count), attributes: [], alternativeRepresentations: [])
        let storedTheme = TelegramTheme(id: 881, accessHash: 1, slug: "stored", emoticon: nil, title: "Stored", file: file, settings: nil, isCreator: false, isDefault: false, installCount: nil)

        let appliedDone = expectation(description: "Stored cloud theme applies")
        let appliedDisposable = try XCTUnwrap(AppActions.perform(.settingsDownloadAndApplyCloudTheme, context, (storedTheme, nil, true))).start(completed: {
            appliedDone.fulfill()
        })
        wait(for: [appliedDone], timeout: 5)
        appliedDisposable.dispose()

        var savedId: Int64?
        let observe = (themeSettingsView(accountManager: context.sharedContext.accountManager) |> deliverOnMainQueue).start(next: {
            savedId = $0.cloudTheme?.id
        })
        defer { observe.dispose() }
        waitUntil("Cloud theme is persisted in account manager") { savedId == 881 }
    }
}

private final class StubNotifications: PlatformNotifications {
    var isSupported: Bool { status != .unsupported }
    weak var delegate: PlatformNotificationsDelegate?
    var status: PlatformNotificationAuthorization = .authorized

    func setCategories(_ categories: [PlatformNotificationCategory]) {}
    func requestAuthorization(_ completion: @escaping (Bool) -> Void) { completion(status == .authorized) }
    func authorizationStatus(_ completion: @escaping (PlatformNotificationAuthorization) -> Void) { completion(status) }
    func soundsEnabled(_ completion: @escaping (Bool) -> Void) { completion(true) }
    func post(_ request: PlatformNotificationRequest, completion: ((Error?) -> Void)?) { completion?(nil) }
    func delivered(_ completion: @escaping ([PlatformDeliveredNotification]) -> Void) { completion([]) }
    func pending(_ completion: @escaping ([PlatformDeliveredNotification]) -> Void) { completion([]) }
    func removeDelivered(identifiers: [String]) {}
    func removePending(identifiers: [String]) {}
}
