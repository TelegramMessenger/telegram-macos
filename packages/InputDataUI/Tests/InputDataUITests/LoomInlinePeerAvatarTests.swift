import ImageDecodeTransport
import ImageDecodeXPC
import InputDataUI
import NetworkPrimitives
import Postbox
import SwiftSignalKit
import TelegramCore
import XCTest
#if canImport(OpenSSLEncryption)
import OpenSSLEncryption
private typealias Encryption = OpenSSLEncryptionProvider
#else
import EncryptionProvider
private typealias Encryption = PortableEncryptionProvider
#endif

final class LoomInlinePeerAvatarTests: XCTestCase {
    private static let accounts: Void = {
        let logger = Logger(rootPath: "", basePath: "")
        (logger.logToFile, logger.logToConsole) = (false, false)
        Logger.setSharedLogger(logger)
        initializeAccountManagement()
    }()
    private let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    private var account: Account!
    private let network = Promise<(Int64, Data)>(), cancelled = Atomic<[Int64]>(value: [])

    override func setUpWithError() throws {
        UITestBootstrap.install()
        _ = Self.accounts
        let helpers = HeadlessIsolatedHelpers()
        helpers.handle("ImageDecodeService") { request, answer in
            guard let decode = ImageDecodeRequest(request.message) else { return answer(.reply(Data())) }
            let side = decode.options.maxPixelSize
            var reply = ImageDecodeReply(width: side, height: side)
            reply.pixels = Data((0 ..< side * side).flatMap { _ -> [UInt8] in decode.source.first == 1 ? [0, 0, 255, 255] : [0, 255, 0, 255] })
            (reply.pixelWidth, reply.pixelHeight, reply.rowBytes) = (side, side, side * 4)
            answer(.message(reply.message))
        }
        let previous = ImageDecodeClient.shared
        let service = IsolatedTransport(helper: .imageDecode(workers: 1), backend: helpers, limits: IsolatedHelper.imageDecodeLimits)
        ImageDecodeClient.install(ImageDecodeClient { service })
        addTeardownBlock { ImageDecodeClient.install(previous) }
        account = try openAccount()
        setupAccount(account)
    }

    override func tearDown() {
        account = nil
        try? FileManager.default.removeItem(at: root)
    }

    func testPeerWithoutPhotoGetsLettersOnItsColourInTheBoxOfTheText() throws {
        let media = try inline(user(11, resource: nil))
        let layer = try XCTUnwrap((media as? LoomHostedArtwork)?.layer)
        layer.frame = CGRect(x: 0, y: 0, width: 21, height: 30)
        layer.layoutSublayers()
        let avatar = try XCTUnwrap(layer.sublayers?.first)
        XCTAssertEqual(avatar.frame.size, CGSize(width: 18, height: 18))
        XCTAssertEqual(avatar.frame.minX, 0)
        wait("the letters are drawn") { avatar.contents != nil }
        let letters = try XCTUnwrap(pixel(avatar.contents, 0.15, 0.5))
        XCTAssertEqual(letters[3], 255)
        XCTAssertNotEqual(letters[0], letters[2])
    }

    func testPhotoThatArrivesLaterReplacesThePlaceholderAndAChangedPhotoIsShown() throws {
        let media = try inline(user(12, resource: LocalFileMediaResource(fileId: 101)))
        let avatar = try picture(media)
        wait("the placeholder is shown") { avatar.contents != nil }
        XCTAssertNotEqual(pixel(avatar.contents, 0.5, 0.5), [0, 0, 255, 255])
        network.set(.single((101, Data([1]))))
        wait("the photo arrives") { self.pixel(avatar.contents, 0.5, 0.5) == [0, 0, 255, 255] }
        network.set(.single((102, Data([2]))))
        let changed = try inline(user(12, resource: LocalFileMediaResource(fileId: 102))), next = try picture(changed)
        wait("the new photo is shown") { self.pixel(next.contents, 0.5, 0.5) == [0, 255, 0, 255] }
    }

    func testRowThatIsGoneBeforeThePhotoArrivesStopsItsDownload() throws {
        var media: LoomInlineMedia? = try inline(user(13, resource: LocalFileMediaResource(fileId: 103)))
        let avatar = try picture(try XCTUnwrap(media))
        wait("the placeholder is shown") { avatar.contents != nil }
        settle()
        XCTAssertEqual(cancelled.with { $0 }, [])
        weak var gone = media
        media = nil
        XCTAssertNil(gone)
        wait("the download stops") { self.cancelled.with { $0 } == [103] }
        network.set(.single((103, Data([1]))))
        settle()
        XCTAssertNotEqual(pixel(avatar.contents, 0.5, 0.5), [0, 0, 255, 255])
    }

    private func inline(_ peer: Peer) throws -> LoomInlineMedia {
        try XCTUnwrap(LoomPeerAvatars.inline(account: account, peer: peer, side: 18))
    }

    private func picture(_ media: LoomInlineMedia) throws -> SimpleLayer {
        try XCTUnwrap((media as? LoomHostedArtwork)?.layer.sublayers?.first.flatMap { $0 as AnyObject as? SimpleLayer })
    }

    private func pixel(_ contents: Any?, _ x: CGFloat, _ y: CGFloat) -> [UInt8]? {
        guard let contents else { return nil }
        let image = contents as! LoomPixelImage
        let dot = image.cropping(to: CGRect(x: (x * CGFloat(image.width - 1)).rounded(), y: (y * CGFloat(image.height - 1)).rounded(), width: 1, height: 1))!
        #if canImport(CoreGraphics)
        var bytes = [UInt8](repeating: 0, count: 4)
        CGContext(data: &bytes, width: 1, height: 1, bitsPerComponent: 8, bytesPerRow: 4, space: CGColorSpaceCreateDeviceRGB(),
                  bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue)!.draw(dot, in: CGRect(x: 0, y: 0, width: 1, height: 1))
        return bytes
        #else
        return dot.pixels
        #endif
    }

    private func user(_ id: Int64, resource: LocalFileMediaResource?) -> TelegramUser {
        let photo = resource.map { [TelegramMediaImageRepresentation(dimensions: PixelDimensions(width: 80, height: 80), resource: $0, progressiveSizes: [], immediateThumbnailData: nil)] }
        return TelegramUser(id: PeerId(namespace: Namespaces.Peer.CloudUser, id: ._internalFromInt64Value(id)), accessHash: nil, firstName: "Ann", lastName: "Lee", username: nil, phone: nil, photo: photo ?? [], botInfo: nil, restrictionInfo: nil, flags: [], emojiStatus: nil, usernames: [], storiesHidden: nil, nameColor: nil, backgroundEmojiId: nil, profileColor: nil, profileBackgroundEmojiId: nil, subscriberCount: nil, verificationIconFileId: nil)
    }

    private func wait(_ what: String, _ done: () -> Bool) {
        let limit = Date().addingTimeInterval(20)
        while !done(), Date() < limit { settle(0.02) }
        XCTAssertTrue(done(), what)
    }

    private func settle(_ seconds: Double = 0.3) { RunLoop.main.run(until: Date().addingTimeInterval(seconds)) }

    private func openAccount() throws -> Account {
        let root = root.path
        let manager = AccountManager<TelegramAccountManagerTypes>(basePath: root + "/accounts", isTemporary: false, isReadOnly: false, useCaches: true, removeDatabaseOnError: true,
                                                                  accessChallenge: AccountManagerAccessChallenge(prepare: { _ in }, resolve: { data, _ in data }, finishInitialization: {}))
        let encryption = ValueBoxEncryptionParameters(forceEncryptionIfNoSet: false, key: .init(data: Data(repeating: 7, count: 32))!, salt: .init(data: Data(repeating: 9, count: 16))!)
        let network = NetworkInitializationArguments(apiId: 1, apiHash: "", languagesCategory: "macos", appVersion: "InputDataUITests", voipMaxLayer: 92, voipVersions: [], appData: .single(nil),
                                                     externalRequestVerificationStream: .single([:]), externalRecaptchaRequestVerification: { _, _ in .complete() }, autolockDeadine: .single(nil),
                                                     encryptionProvider: Encryption(), deviceModelName: nil, useBetaFeatures: false, isICloudEnabled: false, networkEngineFactory: SilentServer())
        let arrivals = self.network, cancelled = self.cancelled
        let methods = AccountAuxiliaryMethods(fetchResource: { _, resource, _, _ in
            guard let file = (resource as? LocalFileMediaResource)?.fileId else { return nil }
            return arrivals.get() |> filter { $0.0 == file } |> castError(MediaResourceDataFetchError.self)
                |> map { .dataPart(resourceOffset: 0, data: $0.1, range: 0 ..< Int64($0.1.count), complete: true) }
                |> afterDisposed { _ = cancelled.modify { $0 + [file] } }
        }, fetchResourceMediaReferenceHash: { _ in .single(nil) }, prepareSecretThumbnailData: { _ in nil }, backgroundUpload: { _, _, _ in .single(nil) })
        var opened: Account?
        let disposable = (manager.transaction { transaction -> AccountRecordId in
            transaction.createRecord([.environment(AccountEnvironmentAttribute(environment: .test))])
        } |> mapToSignal { id in
            openPostbox(basePath: root + "/" + accountRecordIdPathName(id) + "/postbox", seedConfiguration: telegramPostboxSeedConfiguration, encryptionParameters: encryption, timestampForAbsoluteTimeBasedOperations: 0,
                        isMainProcess: true, isTemporary: false, isReadOnly: false, useCopy: false, useCaches: true, removeDatabaseOnError: true)
            |> mapToSignal { result -> Signal<AccountRecordId, NoError> in
                guard case let .postbox(postbox) = result else { return .complete() }
                return postbox.transaction { transaction in
                    let ownId = PeerId(namespace: Namespaces.Peer.CloudUser, id: ._internalFromInt64Value(1))
                    transaction.setState(AuthorizedAccountState(isTestingEnvironment: true, masterDatacenterId: 2, peerId: ownId, state: nil, invalidatedChannels: []))
                    return id
                }
            } |> take(1)
        } |> mapToSignal { id in
            accountWithId(accountManager: manager, networkArguments: network, id: id, encryptionParameters: encryption, supplementary: false, isSupportUser: false, rootPath: root, beginWithTestingEnvironment: true,
                          backupData: nil, auxiliaryMethods: methods, shouldKeepAutoConnection: false)
        } |> mapToSignal { result -> Signal<Account, NoError> in
            guard case let .authorized(account) = result else { return .complete() }
            let media = account.postbox.mediaBox
            return combineLatest(media.storageBox.totalSize(), media.cacheStorageBox.totalSize()) |> map { _ in account }
        } |> take(1) |> deliverOnMainQueue).start(next: { opened = $0 })
        defer { disposable.dispose() }
        wait("the account opens") { opened != nil }
        return try XCTUnwrap(opened)
    }
}

private final class SilentServer: NetworkEngineFactory, NetworkEngine, NetworkEngineSession, NetworkEngineRequestService {
    let kind: NetworkEngineKind = .rust
    let datacenterId = 2
    var requestService: NetworkEngineRequestService { self }
    func makeEngine(context: MTContext) -> NetworkEngine { self }
    func makeSession(datacenterId: Int, role: NetworkEngineSessionRole, usageCalculationInfo: MTNetworkUsageCalculationInfo?, delegate: NetworkEngineSessionDelegate?) -> NetworkEngineSession { self }
    func setPaused(_ paused: Bool) {}
    func setOnline(_ online: Bool) {}
    func awaitLaunchLead() {}
    func addUpdateSink(_ sink: NetworkEngineUpdateSink) {}
    func stop() {}
    func add(_ request: NetworkEngineRequest) -> Disposable { EmptyDisposable }
}
