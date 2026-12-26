import AccountTestSupport
import Foundation
import NetworkPrimitives
import Postbox
import SwiftSignalKit
import TelegramCore
import XCTest

struct OfflineAccount {
    static let ownId = AccountFixture.ownId
    static let chatId = PeerId(namespace: Namespaces.Peer.CloudGroup, id: ._internalFromInt64Value(13))

    let account: Account
    let manager: AccountManager<TelegramAccountManagerTypes>

    static func open(at root: String, server: TranslationServer, in test: XCTestCase, _ fill: @escaping (Transaction) -> Void) throws -> OfflineAccount {
        _ = AccountFixture.environment
        let fixture = AccountFixture(at: root)
        let ready = test.expectation(description: "Open the account")
        var opened: Account?
        let signal = fixture.open(version: "ChatTranslationTests", server: server, fill: fill)
        let disposable = (signal |> take(1) |> deliverOnMainQueue).start(next: { account in
            opened = account
            ready.fulfill()
        })
        test.wait(for: [ready], timeout: 30)
        disposable.dispose()
        return OfflineAccount(account: try XCTUnwrap(opened), manager: fixture.manager)
    }
}

final class TranslationServer: SilentServer {
    enum Subject: Equatable { case messages([Int32]), texts([String]), summary(Int32) }
    struct Request: Equatable {
        let subject: Subject, language: String
        var tone: String?
    }
    enum Answer { case texts([String]), failure(String) }

    var answer: ((Request) -> Answer?)?
    private let log = Atomic<[Request]>(value: [])
    var requests: [Request] { log.with { $0 } }

    override func add(_ request: NetworkEngineRequest) -> Disposable {
        var reader = WireReader(request.payload)
        guard let subject = reader.request() else { return EmptyDisposable }
        _ = log.modify { $0 + [subject] }
        guard let answer = answer?(subject) else { return EmptyDisposable }
        Queue.concurrentDefaultQueue().async {
            let info = NetworkEngineResponseInfo(timestamp: 0, networkType: 0, duration: 0)
            switch answer {
            case let .failure(text): request.completed(.failure(NetworkEngineRequestFailure(error: MTRpcError(errorCode: 420, errorDescription: text), info: info)))
            case let .texts(texts):
                if case .summary = subject.subject { return request.completed(.success(NetworkEngineResponse(result: request.parse(WireWriter.text(texts[0]))!, info: info))) }
                request.completed(.success(NetworkEngineResponse(result: request.parse(WireWriter.translation(texts))!, info: info)))
            }
        }
        return EmptyDisposable
    }
}

private enum Wire {
    static let vector: Int32 = 481674261, translateText: Int32 = -164244753, summarizeText: Int32 = -1413754042, textWithEntities: Int32 = 1964978502, translateResult: Int32 = 870003448
    static let peerLength = 12
}

private struct WireReader {
    private let bytes: [UInt8]
    private var offset = 0
    init(_ data: Data) { bytes = Array(data) }

    private mutating func int() -> Int32 {
        defer { offset += 4 }
        return (0 ..< 4).reduce(0) { $0 | Int32(bitPattern: UInt32(bytes[offset + $1]) << (8 * UInt32($1))) }
    }

    private mutating func string() -> String {
        let isLong = bytes[offset] == 254, start = offset + (isLong ? 4 : 1)
        let count = isLong ? Int(bytes[offset + 1]) | Int(bytes[offset + 2]) << 8 | Int(bytes[offset + 3]) << 16 : Int(bytes[offset])
        offset = (start + count + 3) / 4 * 4
        return String(decoding: bytes[start ..< start + count], as: UTF8.self)
    }

    private mutating func text() -> String {
        offset += 4
        defer { offset += 8 }
        return string()
    }

    mutating func request() -> TranslationServer.Request? {
        guard bytes.count > 8 else { return nil }
        let function = int(), flags = int()
        if function == Wire.summarizeText {
            offset += Wire.peerLength
            let id = int()
            return .init(subject: .summary(id), language: flags & 1 == 0 ? "" : string())
        }
        guard function == Wire.translateText else { return nil }
        let subject: TranslationServer.Subject
        if flags & 1 != 0 {
            offset += Wire.peerLength + 4
            subject = .messages((0 ..< int()).map { _ in int() })
        } else {
            offset += 4
            subject = .texts((0 ..< int()).map { _ in text() })
        }
        return .init(subject: subject, language: string(), tone: flags & 4 == 0 ? nil : string())
    }
}

private enum WireWriter {
    private static func int(_ value: Int32) -> Data { Data((0 ..< 4).map { UInt8(truncatingIfNeeded: value >> (8 * $0)) }) }

    static func text(_ text: String) -> Data {
        let bytes = Array(text.utf8)
        var data = Data([UInt8(bytes.count)]) + bytes
        while data.count % 4 != 0 { data.append(0) }
        return int(Wire.textWithEntities) + data + int(Wire.vector) + int(0)
    }

    static func translation(_ texts: [String]) -> Data { texts.map(text).reduce(int(Wire.translateResult) + int(Wire.vector) + int(Int32(texts.count)), +) }
}
