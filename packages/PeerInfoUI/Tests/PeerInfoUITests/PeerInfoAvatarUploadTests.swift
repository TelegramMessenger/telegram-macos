import AccountTestSupport
import FeatureNavigation
import Foundation
@testable import InputDataUI
import LoomUI
import PlatformTestSupport
import SwiftSignalKit
import TelegramCore
import XCTest
@testable import PeerInfoUI

final class PeerInfoAvatarUploadTests: XCTestCase {
    private func accountContext() throws -> EntryTestContext {
        EntryTestContext(account: try OfflineAccount.open(at: temporaryFolder().path).account)
    }

    func testAPhotoUploadThatEndsOrMeetsALogoutLeavesNothingBehind() throws {
        let context = try accountContext()
        let arguments = testGroupArgs(context: context, peerId: EnginePeer.Id(namespace: Namespaces.Peer.CloudChannel, id: ._internalFromInt64Value(5)))
        arguments.followPhotoUpload()
        var end: (() -> Void)?, disposed = false
        arguments.trackAvatarUpload { show in
            show(nil, 0)
            return Signal { subscriber in
                end = subscriber.putCompletion
                return ActionDisposable { disposed = true }
            }
        }
        XCTAssertNotNil((arguments.state as? PeerInfoManagedState)?.updatingPhotoState)
        end?()
        XCTAssertNil((arguments.state as? PeerInfoManagedState)?.updatingPhotoState)

        let loggedOut = ValuePipe<Bool>(), upload = arguments.photoUpload
        upload.show(nil, progress: 0)
        disposed = false
        upload.run(Signal { _ in ActionDisposable { disposed = true } }, loggedOut: loggedOut.signal(), failed: {})
        loggedOut.putNext(true)
        XCTAssertTrue(disposed)
        XCTAssertNil((arguments.state as? PeerInfoManagedState)?.updatingPhotoState)

        upload.show(nil, progress: 0)
        upload.run(Signal { _ in
            XCTFail("An upload must not start after logout")
            return EmptyDisposable
        }, loggedOut: .single(true), failed: {})
        XCTAssertNil((arguments.state as? PeerInfoManagedState)?.updatingPhotoState)
    }

    func testGroupAndChannelVideoPreparationProgressAndCancellation() throws {
        let context = try accountContext()
        let peer = EnginePeer.Id(namespace: Namespaces.Peer.CloudChannel, id: ._internalFromInt64Value(4))
        for make: () -> PeerInfoManagedArguments<EntryTestContext> in [{ testGroupArgs(context: context, peerId: peer) }, { testChannelArgs(context: context, peerId: peer) }] { checkVideoProgress(make) }
    }

    func testAVideoSuggestionWaitsForTheServerAndTellsARefusal() throws {
        let context = try accountContext()
        let arguments = testUserArgs(context: context, peerId: EnginePeer.Id(namespace: Namespaces.Peer.CloudUser, id: ._internalFromInt64Value(55)))
        arguments.followPhotoUpload()
        var server: Subscriber<UpdatePeerPhotoStatus, UploadPeerPhotoError>?
        arguments.contactUpload = Signal { subscriber in
            server = subscriber
            return EmptyDisposable
        }
        var notices: [String] = []
        arguments.pageNotice = { kind, _ in notices.append(kind) }
        arguments.uploadContactAvatar(.video(.single(.complete(thumb: "thumb", video: "video", keyFrame: nil))), type: .suggest)
        server?.putNext(.progress(1))
        XCTAssertNotNil((arguments.state as? UserInfoState)?.suggestingPhotoState)
        XCTAssertEqual(notices, [])
        server?.putError(.generic)
        XCTAssertNil((arguments.state as? UserInfoState)?.suggestingPhotoState)
        XCTAssertEqual(notices, ["error"])
    }

    func testARefusedContactDeletionIsSaid() throws {
        let context = EntryTestContext(window: UITestBootstrap.window(.zero), account: try accountContext().account), told = expectation(description: "error")
        let arguments = testUserArgs(context: context, peerId: testUser(id: 59).id), ask = LoomAsk.presentProvider; defer { LoomAsk.presentProvider = ask }
        LoomAsk.presentProvider = { _, _, _, _, _, _, _, reply in reply(LoomAsk.answer(button: "ok", checked: false)) }
        arguments.pageNotice = { kind, _ in if kind == "error" { told.fulfill() } }
        arguments.deleteContact()
        wait(for: [told], timeout: 5)
    }

    func testAVideoAvatarEndsOnTheServersAnswerAndNothingHoldsItsUpload() throws {
        let context = try accountContext()
        for (id, type, notice) in [(57, UserInfoArgumentsSetPhotoType.suggest, "photoSuggested"), (58, .set, "photoSet")] {
            var arguments: UserInfoArguments<EntryTestContext>! = testUserArgs(context: context, peerId: EnginePeer.Id(namespace: Namespaces.Peer.CloudUser, id: ._internalFromInt64Value(Int64(id))))
            arguments.followPhotoUpload()
            weak var upload = type == .suggest ? arguments.suggestedPhotoUpload : arguments.photoUpload
            arguments.contactUpload = .single(.complete([]))
            let told = expectation(description: notice)
            var notices: [String] = []
            arguments.pageNotice = { kind, _ in
                notices.append(kind)
                told.fulfill()
            }
            let video = Promise<VideoAvatarState>()
            arguments.uploadContactAvatar(.video(video.get()), type: type)
            video.set(.single(.complete(thumb: "thumb", video: "video", keyFrame: nil)))
            wait(for: [told], timeout: 5)
            XCTAssertEqual(notices, [notice])
            XCTAssertNil((arguments.state as? UserInfoState)?.suggestingPhotoState)
            XCTAssertNil((arguments.state as? UserInfoState)?.updatingPhotoState)
            arguments = nil
            XCTAssertNil(upload)
        }
    }

    func testAGroupVideoExportedBeforeTheUploadStartsIsStillShown() throws {
        let context = try accountContext()
        let arguments = testGroupArgs(context: context, peerId: EnginePeer.Id(namespace: Namespaces.Peer.CloudChannel, id: ._internalFromInt64Value(56)))
        arguments.followPhotoUpload()
        let shown = expectation(description: "shown")
        shown.assertForOverFulfill = false
        let watch = (arguments.statePromise |> deliverOnMainQueue).start(next: { state in
            if (state as? PeerInfoManagedState)?.updatingPhotoState != nil { shown.fulfill() }
        })
        defer { watch.dispose() }
        arguments.updateVideo(.single(.complete(thumb: "thumb", video: "video", keyFrame: nil)))
        wait(for: [shown], timeout: 5)
        arguments.photoUpload.cancel()
    }

    func testUserVideoPreparationSeparatesSuggestionAndUploadState() throws {
        let peer = EnginePeer.Id(namespace: Namespaces.Peer.CloudUser, id: ._internalFromInt64Value(54))
        let context = try accountContext()
        let arguments = testUserArgs(context: context, peerId: peer)
        arguments.followPhotoUpload()
        let path = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString).path
        let suggestions = ValuePipe<VideoAvatarState>()
        arguments.uploadContactAvatar(.video(suggestions.signal()), type: .suggest)
        suggestions.putNext(.start(thumb: path))
        XCTAssertNotNil((arguments.state as? UserInfoState)?.suggestingPhotoState)
        var notices: [String] = []
        arguments.pageNotice = { kind, _ in notices.append(kind) }
        suggestions.putNext(.error)
        XCTAssertNil((arguments.state as? UserInfoState)?.suggestingPhotoState)
        XCTAssertEqual(notices, ["error"])
        var stopped = false
        arguments.uploadContactAvatar(.video(suggestions.signal() |> afterDisposed { stopped = true }), type: .suggest)
        suggestions.putNext(.start(thumb: path))

        let prepared = expectation(description: "prepared")
        let progressed = expectation(description: "progressed")
        let cleared = expectation(description: "cleared")
        var observedPreview = false
        let watch = (arguments.statePromise |> deliverOnMainQueue).start(next: { state in
            if let preview = (state as? UserInfoState)?.updatingPhotoState {
                if !observedPreview { observedPreview = true; prepared.fulfill() }
                if abs(preview.progress - 0.12) < 0.0001 { progressed.fulfill() }
            } else if observedPreview {
                cleared.fulfill()
            }
        })
        defer { watch.dispose() }
        let uploads = ValuePipe<VideoAvatarState>()
        arguments.uploadContactAvatar(.video(uploads.signal()), type: .set)
        uploads.putNext(.start(thumb: path)); wait(for: [prepared], timeout: 5)
        uploads.putNext(.progress(0.6)); wait(for: [progressed], timeout: 5)
        let reopened = testUserArgs(context: context, peerId: peer)
        reopened.followPhotoUpload()
        XCTAssertNotNil((reopened.state as? UserInfoState)?.updatingPhotoState)
        uploads.putNext(.error); wait(for: [cleared], timeout: 5)
        XCTAssertEqual(notices, ["error", "error"])
        XCTAssertNotNil((arguments.state as? UserInfoState)?.suggestingPhotoState)
        let again = testUserArgs(context: context, peerId: peer)
        again.followPhotoUpload()
        let suggestion = (again.state as? UserInfoState)?.suggestingPhotoState
        XCTAssertNotNil(suggestion)
        again.perform("suggestPhoto", [:])
        XCTAssertTrue(stopped)
        XCTAssertNil((again.state as? UserInfoState)?.suggestingPhotoState)
        XCTAssertNil((arguments.state as? UserInfoState)?.suggestingPhotoState)
    }

    func testRefusedGroupAndChannelPhotoIsReported() throws {
        let context = try accountContext()
        let peer = EnginePeer.Id(namespace: Namespaces.Peer.CloudChannel, id: ._internalFromInt64Value(4))
        for arguments: PeerInfoManagedArguments<EntryTestContext> in [testGroupArgs(context: context, peerId: peer), testChannelArgs(context: context, peerId: peer)] {
            let reported = expectation(description: "reported")
            var notices: [String] = []
            arguments.pageNotice = { kind, _ in notices.append(kind); reported.fulfill() }
            let source = ValuePipe<VideoAvatarState>()
            arguments.updateVideo(source.signal())
            source.putNext(.error)
            wait(for: [reported], timeout: 5)
            XCTAssertEqual(notices, ["error"])
        }
    }

    private func checkVideoProgress(_ make: () -> PeerInfoManagedArguments<EntryTestContext>) {
        var arguments: PeerInfoManagedArguments<EntryTestContext>! = make()
        arguments.followPhotoUpload()
        let path = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString).path
        let source = ValuePipe<VideoAvatarState>()
        let started = expectation(description: "started"); started.assertForOverFulfill = false
        let progressed = expectation(description: "progressed")
        var analyticsEvents = 0
        arguments.manageStep = { if case .changePhoto = $0 { analyticsEvents += 1 } }
        let watch = (arguments.statePromise |> deliverOnMainQueue).start(next: { value in
            guard let value = (value as? PeerInfoManagedState)?.updatingPhotoState else { return }
            if value.progress == 0 { started.fulfill() }
            if value.progress == 0.1 { progressed.fulfill() }
        })
        defer { watch.dispose() }
        let disposed = expectation(description: "cancelled")
        arguments.updateVideo(source.signal() |> afterDisposed { disposed.fulfill() })
        source.putNext(.start(thumb: path)); wait(for: [started], timeout: 5)
        source.putNext(.progress(0.5)); wait(for: [progressed], timeout: 5)
        XCTAssertEqual(analyticsEvents, 1)
        arguments = make()
        arguments.followPhotoUpload()
        let preview = (arguments.state as? PeerInfoManagedState)?.updatingPhotoState
        XCTAssertEqual(preview?.progress, 0.1)
        preview?.cancel()
        wait(for: [disposed], timeout: 5)
        XCTAssertNil((arguments.state as? PeerInfoManagedState)?.updatingPhotoState)
    }
}
