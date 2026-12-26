import IsolatedServiceFixtures
import XCTest
@testable import PlatformServices

final class IsolatedChannelTests: XCTestCase {
    private static let limits = IsolatedMessageLimits.channels(maximumMessageBytes: 1024, surfaces: 1)
    private static let helper = IsolatedHelper(name: "channels", operations: [.echo], messages: limits)

    private final class Log<Value> {
        private let lock = NSLock()
        private var stored: [Value] = []
        func add(_ value: Value) { lock.withLock { stored.append(value) } }
        var values: [Value] { lock.withLock { stored } }
    }

    private final class Rig {
        let helpers = HeadlessIsolatedHelpers()
        let service: IsolatedTransport
        let channels: IsolatedChannels
        let opened = Log<(channel: IsolatedChannel, kind: UInt16, body: Data)>()
        let received = Log<[UInt8]>()
        let ends = Log<UInt64>()
        let hosts = Log<IsolatedChannelHost>()
        let posts = Log<(IsolatedMessage) -> Void>()

        init(maximumChannels: Int = 8, callbacks: DispatchQueue? = nil, onMessage: @escaping (IsolatedChannel, IsolatedChannel.Message) -> Void = { _, _ in }) {
            var limits = IsolatedLimits()
            limits.relaunchDelay = 0.01
            service = IsolatedTransport(helper: IsolatedChannelTests.helper, backend: helpers, limits: limits, callbackQueue: callbacks)
            channels = IsolatedChannels(limits: IsolatedChannelTests.limits) { [service] in service }
            helpers.handleChannels("channels") { [opened, received, ends, hosts] in
                let host = IsolatedChannelHost(limits: IsolatedChannelTests.limits, maximumChannels: maximumChannels) { channel, kind, body in
                    opened.add((channel, kind, body))
                    guard kind != 99 else { return nil }
                    return IsolatedChannel.Handlers(onMessage: { message in
                        received.add([UInt8(message.kind)] + message.body)
                        onMessage(channel, message)
                    }, onEnd: { ends.add(channel.id) })
                }
                hosts.add(host)
                return host
            }
            helpers.handle("channels") { request, answer in answer(request.payload == Data([9]) ? .crash : .reply(request.payload)) }
        }

        func crash() { service.submit(.echo, payload: Data([9]), timeout: 1) { _ in } }
    }

    private final class Client {
        let messages = Log<IsolatedChannel.Message>()
        let ends = Log<Void>()
        private(set) var channel: IsolatedChannel!

        init(_ channels: IsolatedChannels, _ kind: UInt16 = 1, _ body: Data = Data(), onMessage: @escaping (IsolatedChannel.Message) -> Void = { _ in }) {
            channel = channels.open(kind, body, onMessage: { [messages] in messages.add($0); onMessage($0) }, onEnd: { [ends] in ends.add(()) })
        }
    }

    private func expect(_ message: String, _ condition: () -> Bool, line: UInt = #line) {
        let deadline = Date(timeIntervalSinceNow: 5)
        while !condition(), Date() < deadline { Thread.sleep(forTimeInterval: 0.002) }
        XCTAssertTrue(condition(), message, line: line)
    }

    func testMessagesKeepTheirOrderInBothDirections() {
        let rig = Rig { channel, message in channel.send(message.kind, message.body) }
        let clients = (1 ... 3).map { Client(rig.channels, 5, Data([$0])) }
        for index in 0 ..< UInt8(100) { clients.forEach { $0.channel.send(UInt16(index), Data([index])) } }
        for client in clients {
            expect("all arrive") { client.messages.values.count == 100 }
            XCTAssertEqual(client.messages.values.map(\.body), (0 ..< 100).map { Data([$0]) })
        }
        XCTAssertEqual(rig.opened.values.map(\.kind), [5, 5, 5])
        XCTAssertEqual(rig.opened.values.sorted { $0.channel.id < $1.channel.id }.map(\.body), [Data([1]), Data([2]), Data([3])])
        XCTAssertEqual(rig.helpers.launchCount(of: "channels"), 1)
    }

    func testCallsAreAnsweredInBothDirectionsAndOnlyOnce() {
        let rig = Rig { channel, message in
            guard message.kind == 1 else { return }
            let answer = channel.callAndWait(7, message.body, timeout: 5) ?? Data()
            message.reply?(answer + [1])
            message.reply?(Data([99]))
        }
        let client = Client(rig.channels) { message in message.reply?(message.body + [message.kind == 7 ? 7 : 0]) }
        XCTAssertEqual(client.channel.callAndWait(1, Data([3]), timeout: 5), Data([3, 7, 1]))
        let answers = Log<Data?>()
        client.channel.call(1, Data([4])) { answers.add($0) }
        expect("answered") { answers.values.count == 1 }
        XCTAssertEqual(answers.values, [Data([4, 7, 1])])
        XCTAssertNil(client.channel.callAndWait(2, timeout: 0.05))
    }

    func testTimedOutCallsReleasePendingCapacityForASuccessfulRequest() {
        var channel: IsolatedChannel!
        var sent: [IsolatedChannelEnvelope] = []
        let table = IsolatedChannelTable(epoch: 1, maximumMessageBytes: 1024) { message in
            guard let envelope = IsolatedChannelEnvelope.decode(message.data) else { return }
            sent.append(envelope)
            if envelope.kind == 2 {
                channel.receive(IsolatedChannelEnvelope(epoch: envelope.epoch, channel: envelope.channel, event: .reply,
                                                        kind: envelope.kind, call: envelope.call, body: Data([2])), IsolatedAttachments())
            }
        }
        channel = table.add(1)

        for _ in 0 ..< IsolatedChannel.maximumBacklogMessages {
            XCTAssertNil(channel.callAndWait(1, timeout: 0))
        }

        XCTAssertEqual(channel.callAndWait(2, timeout: 0), Data([2]))
        XCTAssertEqual(sent.filter { $0.event == .call }.count, IsolatedChannel.maximumBacklogMessages + 1)
    }

    func testLateReplyAfterTimeoutDoesNotPreventTheNextRequest() {
        var channel: IsolatedChannel!
        var sent: [IsolatedChannelEnvelope] = []
        let table = IsolatedChannelTable(epoch: 1, maximumMessageBytes: 1024) { message in
            guard let envelope = IsolatedChannelEnvelope.decode(message.data) else { return }
            sent.append(envelope)
            if envelope.kind == 2 {
                channel.receive(IsolatedChannelEnvelope(epoch: envelope.epoch, channel: envelope.channel, event: .reply,
                                                        kind: envelope.kind, call: envelope.call, body: Data([2])), IsolatedAttachments())
            }
        }
        channel = table.add(1)

        XCTAssertNil(channel.callAndWait(1, timeout: 0))
        let late = sent[0]
        XCTAssertTrue(channel.receive(IsolatedChannelEnvelope(epoch: late.epoch, channel: late.channel, event: .reply,
                                                              kind: late.kind, call: late.call, body: Data([1])), IsolatedAttachments()))

        XCTAssertEqual(channel.callAndWait(2, timeout: 0), Data([2]))
    }

    func testChannelClosesAfterTimedOutCalls() {
        let sent = Log<IsolatedMessage>()
        let table = IsolatedChannelTable(epoch: 1, maximumMessageBytes: 1024) { sent.add($0) }
        let channel = table.add(1)

        XCTAssertNil(channel.callAndWait(1, timeout: 0))
        channel.close()

        XCTAssertFalse(channel.isOpen)
        XCTAssertTrue(table.isEmpty)
        XCTAssertEqual(sent.values.count, 2)
    }

    func testSurfacesTravelOnlyFromTheHelper() {
        let surface = NSObject()
        let rig = Rig { channel, message in channel.send(message.kind, message.body, attachments: IsolatedAttachments(surfaces: message.kind == 1 ? [surface] : [surface, surface])) }
        let client = Client(rig.channels)
        client.channel.send(1, Data([1]))
        expect("the surface arrives") { client.messages.values.count == 1 }
        XCTAssertTrue(client.messages.values.first?.attachments.surfaces.first === surface)
        client.channel.send(2, Data([2]))
        client.channel.send(3, Data([3]), attachments: IsolatedAttachments(surfaces: [surface]))
        client.channel.send(4, Data([4]), attachments: IsolatedAttachments(files: [FileHandle.nullDevice]))
        client.channel.send(1, Data([5]))
        expect("the rest is dropped") { client.messages.values.count == 2 }
        XCTAssertEqual(rig.received.values, [[1, 1], [2, 2], [1, 5]])
    }

    func testALostHelperEndsEveryChannelOnceAndTheNextOneIsFresh() {
        let rig = Rig(), clients = [Client(rig.channels), Client(rig.channels)], answers = Log<Data?>()
        clients[0].channel.call(1) { answers.add($0) }
        expect("the call arrived") { rig.received.values.count == 1 }
        rig.crash()
        for client in clients { expect("ended") { client.ends.values.count == 1 } }
        expect("the call failed") { answers.values.count == 1 }
        XCTAssertEqual(answers.values, [nil])
        clients[0].channel.send(1, Data([1]))
        XCTAssertNil(clients[0].channel.callAndWait(1, timeout: 1))
        let next = Client(rig.channels)
        next.channel.send(6, Data([6]))
        expect("the new helper serves") { rig.received.values.last == [6, 6] }
        XCTAssertEqual(rig.received.values.count, 2)
        XCTAssertEqual(rig.helpers.launchCount(of: "channels"), 2)
        XCTAssertGreaterThan(next.channel.generation, clients[0].channel.generation)
        XCTAssertEqual(clients.map(\.ends.values.count), [1, 1])
    }

    func testAMessageForALostHelperStartsNoNewOne() {
        let callbacks = DispatchQueue(label: "callbacks"), rig = Rig(callbacks: callbacks), client = Client(rig.channels)
        client.channel.send(1)
        expect("the helper serves") { rig.received.values.count == 1 }
        callbacks.suspend()
        rig.crash()
        expect("the helper is lost") { !rig.helpers.isRunning("channels") }
        client.channel.send(2)
        client.channel.close()
        Thread.sleep(forTimeInterval: 0.1)
        XCTAssertEqual(rig.helpers.launchCount(of: "channels"), 1)
        callbacks.resume()
        expect("ended") { client.ends.values.count == 1 && rig.channels.openCount == 0 }
        let next = Client(rig.channels)
        next.channel.send(3)
        expect("a new helper serves") { rig.received.values == [[1], [3]] }
        XCTAssertEqual(rig.helpers.launchCount(of: "channels"), 2)
    }

    func testASilentHelperIsGivenUpOnlyByItsOwnChannels() {
        let rig = Rig(), old = Client(rig.channels)
        old.channel.send(1)
        expect("the helper serves") { rig.received.values.count == 1 }
        rig.channels.giveUpHelper(of: old.channel)
        expect("its channels end") { old.ends.values.count == 1 && !rig.helpers.isRunning("channels") }
        let next = Client(rig.channels)
        next.channel.send(2)
        expect("a new helper serves") { rig.received.values == [[1], [2]] }
        rig.channels.giveUpHelper(of: old.channel)
        next.channel.send(3)
        expect("and stays") { rig.received.values == [[1], [2], [3]] }
        XCTAssertEqual(rig.helpers.launchCount(of: "channels"), 2)
        XCTAssertEqual(next.ends.values.count, 0)
    }

    func testClosingEndsBothSidesAndReleasesTheHelper() {
        let rig = Rig(), first = Client(rig.channels), second = Client(rig.channels)
        first.channel.send(1)
        first.channel.close()
        first.channel.close()
        expect("the helper's side ended") { rig.ends.values == [1] }
        XCTAssertEqual(rig.received.values, [[1]])
        XCTAssertEqual(first.ends.values.count, 1)
        rig.opened.values.first { $0.channel.id == 2 }?.channel.close()
        expect("the helper closed the second") { second.ends.values.count == 1 && rig.channels.openCount == 0 }
        rig.service.endIfIdle()
        let third = Client(rig.channels)
        third.channel.send(3)
        expect("a new helper serves") { rig.received.values.last == [3] }
        XCTAssertEqual(rig.helpers.launchCount(of: "channels"), 2)
    }

    func testMessagesSentBeforeTheEndStillArrive() {
        for _ in 0 ..< 50 {
            let rig = Rig { channel, _ in
                channel.send(2)
                channel.close()
            }
            let first = Client(rig.channels)
            first.channel.send(1)
            expect("the last message, then the end") { first.ends.values.count == 1 }
            XCTAssertEqual(first.messages.values.map(\.kind), [2])
            let second = Client(rig.channels)
            second.channel.send(3)
            second.channel.close()
            expect("the helper hears it") { rig.ends.values.count == 2 }
            XCTAssertEqual(rig.received.values, [[1], [3]])
        }
    }

    func testNothingArrivesAfterALocalClose() {
        for _ in 0 ..< 50 {
            let rig = Rig { channel, _ in (2 ... 9).forEach { channel.send($0) } }, own = Log<IsolatedChannel>()
            let client = Client(rig.channels) { _ in own.values.first?.close() }
            own.add(client.channel)
            client.channel.send(1)
            expect("the end") { client.ends.values.count == 1 }
            expect("the helper hears it") { rig.ends.values.count == 1 }
            client.channel.send(1)
            XCTAssertEqual(client.messages.values.map(\.kind), [2])
            XCTAssertEqual(rig.received.values, [[1]])
        }
    }

    func testRefusedAndExcessChannelsEndAndTheOthersStay() {
        let rig = Rig(maximumChannels: 2), refused = Client(rig.channels, 99)
        expect("refused") { refused.ends.values.count == 1 }
        let clients = (0 ..< 3).map { _ in Client(rig.channels) }
        expect("one too many") { clients[2].ends.values.count == 1 }
        clients[1].channel.send(1)
        expect("the others work") { rig.received.values == [[1]] }
        clients[0].channel.send(1, Data(count: 1025))
        expect("too large a message ends its channel") { clients[0].ends.values.count == 1 }
        XCTAssertEqual(clients[1].ends.values.count, 0)
        XCTAssertEqual(rig.helpers.launchCount(of: "channels"), 1)
    }

    func testAFloodEndsOnlyItsOwnChannel() {
        let gate = DispatchSemaphore(value: 0), rig = Rig { channel, _ in
            for _ in 0 ... IsolatedChannel.maximumBacklogMessages + 1 { channel.send(1) }
        }
        let flooded = Client(rig.channels) { _ in gate.wait() }, other = Client(rig.channels)
        flooded.channel.send(1)
        expect("the flooded channel closed") { !flooded.channel.isOpen }
        for _ in 0 ..< 3 { gate.signal() }
        expect("ended") { flooded.ends.values.count == 1 }
        XCTAssertLessThan(flooded.messages.values.count, 5)
        XCTAssertTrue(other.channel.isOpen)
    }

    func testHostileMessagesStopTheHelper() {
        func envelope(_ event: IsolatedChannelEnvelope.Event, epoch: UInt64 = 1, call: UInt32 = 0) -> Data {
            IsolatedChannelEnvelope(epoch: epoch, channel: 1, event: event, kind: 1, call: call, body: Data([1])).encoded
        }
        let valid = envelope(.message)
        let hostile = [Data([1, 2, 3]), valid.dropLast(), valid + [0], envelope(.open), envelope(.message, epoch: 2), envelope(.message, epoch: 0),
                       envelope(.message, call: 1), envelope(.reply), envelope(.close), Data(valid.prefix(16)) + [9] + valid.dropFirst(17)]
        for bytes in hostile {
            let frame = IsolatedFrame(IsolatedFrame.Header(kind: .message, generation: 1), payload: Data(bytes)).encoded
            let helpers = HeadlessIsolatedHelpers(), service = IsolatedTransport(helper: Self.helper, backend: helpers)
            helpers.handleChannels("channels") { IsolatedChannelHost(limits: Self.limits, maximumChannels: 4) { _, _, _ in .init(onMessage: { _ in }, onEnd: {}) } }
            helpers.handle("channels") { _, answer in answer(.bytes(frame)) }
            let channels = IsolatedChannels(limits: Self.limits) { service }, client = Client(channels), results = Log<Result<Data, IsolatedServiceError>>()
            service.submit(.echo, payload: Data([1]), timeout: 5) { results.add($0) }
            expect("the helper is stopped") { client.ends.values.count == 1 && results.values.count == 1 }
            XCTAssertEqual(results.values, [.failure(.connectionLost)])
            XCTAssertEqual(client.messages.values.count, 0)
        }
        for bytes in [valid, envelope(.reply, call: 4)] {
            let helpers = HeadlessIsolatedHelpers(), service = IsolatedTransport(helper: Self.helper, backend: helpers), results = Log<Result<Data, IsolatedServiceError>>()
            helpers.handleChannels("channels") { IsolatedChannelHost(limits: Self.limits, maximumChannels: 4) { _, _, _ in .init(onMessage: { _ in }, onEnd: {}) } }
            helpers.handle("channels") { request, answer in
                answer(.bytes(IsolatedFrame(IsolatedFrame.Header(kind: .message, generation: 1), payload: bytes).encoded))
                answer(.reply(request.payload))
            }
            let channels = IsolatedChannels(limits: Self.limits) { service }, client = Client(channels)
            service.submit(.echo, payload: Data([1]), timeout: 5) { results.add($0) }
            expect("a well-formed message is fine") { results.values.count == 1 }
            XCTAssertEqual(results.values, [.success(Data([1]))])
            XCTAssertEqual(client.ends.values.count, 0)
            XCTAssertEqual(channels.openCount, 1)
        }
    }

    func testAHelperRefusesMessagesOutOfOrder() {
        func message(_ event: IsolatedChannelEnvelope.Event, _ channel: UInt64, epoch: UInt64 = 1) -> IsolatedMessage {
            IsolatedMessage(IsolatedChannelEnvelope(epoch: epoch, channel: channel, event: event).encoded)
        }
        let ends = Log<UInt64>(), host = IsolatedChannelHost(limits: Self.limits, maximumChannels: 4) { channel, _, _ in
            .init(onMessage: { _ in }, onEnd: { ends.add(channel.id) })
        }
        XCTAssertFalse(host.receive(IsolatedMessage(Data([1]))))
        XCTAssertFalse(host.receive(message(.message, 1)))
        XCTAssertTrue(host.receive(message(.open, 1)))
        XCTAssertFalse(host.receive(message(.open, 1)))
        XCTAssertTrue(host.receive(message(.close, 1)))
        XCTAssertTrue(host.receive(message(.message, 1)))
        XCTAssertFalse(host.receive(message(.message, 2)))
        XCTAssertTrue(host.receive(message(.open, 2)))
        XCTAssertTrue(host.receive(message(.open, 3, epoch: 2)))
        expect("an older app side ends") { Set(ends.values) == [1, 2] }
        XCTAssertTrue(host.receive(message(.message, 2)))
        host.end()
        expect("all end") { Set(ends.values) == [1, 2, 3] }
    }

    func testAMissingHelperEndsTheChannel() {
        let service = IsolatedTransport(helper: Self.helper, backend: HeadlessIsolatedHelpers())
        let channels = IsolatedChannels(limits: Self.limits) { service }, client = Client(channels)
        XCTAssertNil(client.channel.callAndWait(1, timeout: 5))
        expect("ended") { client.ends.values.count == 1 }
        let undeclared = IsolatedTransport(helper: .fixture, backend: HeadlessIsolatedHelpers())
        withExtendedLifetime(undeclared.lease {}) { $0.post(IsolatedMessage(Data([1]))) }
        XCTAssertTrue(undeclared.usage == (0, 0))
    }

    func testPriorityIsHeldWhileAnyChannelNeedsIt() {
        final class Service: IsolatedService {
            let held = Log<Bool>()
            func submit(_ operation: IsolatedOperationID, message: IsolatedMessage, timeout: TimeInterval, priority: IsolatedRequestPriority,
                        progress: ((Double) -> Void)?, completion: @escaping (Result<IsolatedMessage, IsolatedServiceError>) -> Void) -> IsolatedRequestHandle {
                IsolatedRequestHandle(id: 0, onCancel: { _ in })
            }
            func lease(onLoss: @escaping () -> Void) -> IsolatedLease { IsolatedLease(onEnd: {}) }
            func endIfIdle() {}
            func holdPriority(_ value: Bool) { held.add(value) }
        }
        let service = Service(), channels = IsolatedChannels(limits: Self.limits) { service }
        let first = Client(channels), second = Client(channels)
        channels.holdPriority(true, for: first.channel)
        channels.holdPriority(true, for: first.channel)
        channels.holdPriority(true, for: second.channel)
        channels.holdPriority(false, for: first.channel)
        XCTAssertEqual(service.held.values, [true])
        second.channel.close()
        XCTAssertEqual(service.held.values, [true, false])
        channels.holdPriority(true, for: second.channel)
        XCTAssertEqual(service.held.values, [true, false])
    }
}
