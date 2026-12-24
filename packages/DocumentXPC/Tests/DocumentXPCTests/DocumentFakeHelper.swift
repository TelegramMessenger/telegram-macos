import PlatformRasterMac
import DocumentRecords
import Foundation
@testable import PlatformServices
import XCTest
@testable import DocumentServer
@testable import DocumentXPC

final class Locked<Value> {
    private let lock = NSLock()
    private var value: Value
    init(_ value: Value) { self.value = value }
    func withLock<T>(_ body: (inout Value) -> T) -> T { lock.withLock { body(&value) } }
    var current: Value { withLock { $0 } }
}

final class FakeDocumentHelper {
    typealias Answer = HeadlessIsolatedHelpers.Answer
    typealias Reply = (Answer) -> Void
    typealias Script = (_ call: Int, _ request: DocumentRequest, _ reply: @escaping Reply) -> Void

    private struct State {
        var requests: [DocumentRequest] = []
        var warmUps: [DocumentWarmupParts] = []
        var script: Script?
        var warmUp: (@escaping Reply) -> Void = { $0(.reply(Data())) }
    }

    private let state: Locked<State>
    private let helpers = HeadlessIsolatedHelpers()
    private let name: String
    let transport: IsolatedService

    init(_ helper: IsolatedHelper = .document, limits change: (inout IsolatedLimits) -> Void = { _ in }, script: Script? = nil) {
        var limits = helper.limits
        limits.relaunchDelay = 0.001
        limits.maximumRelaunchDelay = 0.001
        change(&limits)
        name = helper.name
        state = Locked(State(script: script))
        transport = IsolatedTransport(helper: helper, backend: helpers, limits: limits)
        helpers.handle(helper.name) { [weak self] in self?.receive($0, $1) }
    }

    static func always(_ answer: Answer) -> FakeDocumentHelper { FakeDocumentHelper { _, _, reply in reply(answer) } }
    static func first(_ answer: Answer) -> FakeDocumentHelper {
        FakeDocumentHelper { call, request, reply in reply(call == 1 ? answer : healthy(request)) }
    }

    var requests: [DocumentRequest] { state.current.requests }
    var calls: Int { requests.count }
    var warmUps: [DocumentWarmupParts] { state.current.warmUps }
    var launches: Int { helpers.launchCount(of: name) }
    func answer(_ script: Script?) { state.withLock { $0.script = script } }
    func answerWarmUp(_ body: @escaping (@escaping Reply) -> Void) { state.withLock { $0.warmUp = body } }

    func client(poisonFile: URL? = nil, lossBudget: DocumentLossBudget = DocumentLossBudget(), recognition: FakeDocumentHelper? = nil) -> DocumentClient {
        DocumentClient(name: "test", poisonFile: poisonFile, parts: [.pdf, .text], lossBudget: lossBudget,
                       recognition: recognition.map { helper in { helper.transport } }) { self.transport }
    }

    static func healthy(_ request: DocumentRequest) -> Answer {
        switch request.kind {
        case .warmUp, .liftSubject: return .reply(Data())
        case .receivedPDF: return picture()
        case .naturalPDF: return bulk(naturalPage())
        case let .text(format, _):
            return bulk(format.isInlineMarkdown ? DocumentWire.encode(DocumentInlineMarkdown(text: "ok", entities: [], wantsPage: false)) : DocumentWire.encode(DocumentAttributedText(text: "ok", runs: [])))
        case .native(.contact): return bulk(DocumentWire.encode(contact()))
        case .native(.phone): return bulk(DocumentWire.encode(DocumentPhone(formatted: "+1 202-555-0123")))
        case .native(.wallpaper): return bulk(DocumentWire.encode(DocumentWallpaperResult(image: nil, metadata: nil)))
        case .native(.boundedImage): return bulk(naturalPage())
        case .native(.favicon), .native(.sizedImage), .native(.preparedSVG):
            return bulk(DocumentWire.encode(DocumentImagePreview(data: Data([255, 0, 0, 255]), width: 1, height: 1, size: CGSize(width: 1, height: 1))))
        case .recognize: return bulk(DocumentWire.encode([DocumentRecognition]()))
        }
    }

    static func bulk(_ data: Data?) -> Answer { .uncheckedMessage(data.flatMap { IsolatedMessage(bulk: $0) } ?? IsolatedMessage(Data())) }
    static func contact(_ name: String = "Alice") -> DocumentContact { DocumentContact(fields: [], organizationName: "", jobTitle: "", birthday: nil, givenName: name) }

    static func naturalPage(count: Int = 1) -> Data? {
        MacRaster.image(width: 1, height: 1, space: CGColorSpaceCreateDeviceRGB(), draw: { _ in }).flatMap {
            DocumentNaturalWire.encode(metadata: DocumentPDFMetadata(text: "", pageCount: count, pageSize: CGSize(width: 1, height: 1)), image: $0)
        }
    }

    static func picture(width: Int = 4, height: Int = 4) -> Answer {
        guard let context = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width * 4, space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue),
              let image = context.makeImage(),
              let parts = DocumentReceivedPDFWire.encodeSurface(metadata: DocumentPDFMetadata(text: "", pageCount: 1, pageSize: CGSize(width: width, height: height)), image: image) else { return .failure(.internalError) }
        return .uncheckedMessage(DocumentReply.picture(parts.metadata, surface: parts.surface))
    }

    private func receive(_ request: IsolatedHelperRequest, _ reply: @escaping Reply) {
        guard let document = DocumentRequest(request.message, as: request.operation) else { return reply(.failure(.malformedInput)) }
        if case let .warmUp(parts) = document.kind {
            return state.withLock { state -> (@escaping Reply) -> Void in
                state.warmUps.append(parts)
                return state.warmUp
            }(reply)
        }
        let (call, script) = state.withLock { state -> (Int, Script?) in
            state.requests.append(document)
            return (state.requests.count, state.script)
        }
        if let script { script(call, document, reply) } else { reply(Self.healthy(document)) }
    }
}

final class FailingDocumentService: IsolatedService {
    let calls = Locked(0)
    private let error: IsolatedServiceError
    init(_ error: IsolatedServiceError) { self.error = error }

    func submit(_: IsolatedOperationID, message _: IsolatedMessage, timeout _: TimeInterval, priority _: IsolatedRequestPriority, progress _: ((Double) -> Void)?,
                completion: @escaping (Result<IsolatedMessage, IsolatedServiceError>) -> Void) -> IsolatedRequestHandle {
        calls.withLock { $0 += 1 }
        DispatchQueue.global().async { completion(.failure(self.error)) }
        return IsolatedRequestHandle(id: 0, onCancel: { _ in })
    }

    func lease(onLoss _: @escaping () -> Void) -> IsolatedLease { IsolatedLease {} }
    func endIfIdle() {}
}

extension XCTestCase {
    func awaitTrue(_ description: String, timeout: TimeInterval = 3, _ condition: () -> Bool) {
        let deadline = Date(timeIntervalSinceNow: timeout)
        while !condition(), Date() < deadline { RunLoop.current.run(until: Date(timeIntervalSinceNow: 0.002)) }
        XCTAssertTrue(condition(), description)
    }

    func richText(_ client: DocumentClient, _ input: String, _ format: DocumentTextFormat = .rtf) -> DocumentAttributedText? {
        awaitCallback { client.importSanitizedText(data: Data(input.utf8), format: format, completion: $0) }
    }

    func naturalPDF(_ client: DocumentClient, _ input: String, page: Int = 0, includeText: Bool = true) -> DocumentPDFPage? {
        awaitCallback { client.renderPDFNatural(data: Data(input.utf8), page: page, includeText: includeText, completion: $0) }
    }
}
