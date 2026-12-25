import Foundation

public final class IsolatedChannel {
    public struct Message {
        public let kind: UInt16
        public let body: Data
        public let attachments: IsolatedAttachments
        public let reply: ((Data) -> Void)?
    }

    public struct Handlers {
        let onMessage: (Message) -> Void
        let onEnd: () -> Void

        public init(onMessage: @escaping (Message) -> Void, onEnd: @escaping () -> Void) {
            self.onMessage = onMessage
            self.onEnd = onEnd
        }
    }

    static let maximumBacklogBytes = 96 << 20
    static let maximumBacklogMessages = 1 << 16

    public let id: UInt64
    public let generation: UInt64
    private let queue: DispatchQueue
    private let table: IsolatedChannelTable
    private let lock = NSLock()
    private var handlers: Handlers?
    private var calls: [UInt32: (Data?) -> Void] = [:]
    private var lastCall: UInt32 = 0
    private var backlog = (messages: 0, bytes: 0)
    private var hasEnded = false
    private var hasReportedEnd = false
    private var isClosed = false

    init(id: UInt64, table: IsolatedChannelTable) {
        self.id = id
        self.table = table
        generation = table.epoch
        queue = DispatchQueue(label: "org.telegram.IsolatedChannel", qos: .userInitiated)
    }

    public var isOpen: Bool { lock.withLock { !hasEnded } }
    public var hasLostService: Bool { table.isLost }

    public func send(_ kind: UInt16, _ body: Data = Data(), attachments: IsolatedAttachments = IsolatedAttachments()) {
        guard isOpen else { return }
        table.post(.message, self, kind: kind, body: body, attachments: attachments)
    }

    public func call(_ kind: UInt16, _ body: Data = Data(), completion: @escaping (Data?) -> Void) {
        start(kind, body) { [queue] answer in queue.async { completion(answer) } }
    }

    public func callAndWait(_ kind: UInt16, _ body: Data = Data(), timeout: TimeInterval? = nil) -> Data? {
        let done = DispatchSemaphore(value: 0), answerLock = NSLock()
        var answer: Data?, hasTimedOut = false
        let call = start(kind, body) { data in
            answerLock.withLock {
                guard !hasTimedOut else { return }
                answer = data
                done.signal()
            }
        }
        let didTimeOut: Bool
        if let timeout {
            didTimeOut = done.wait(timeout: .now() + timeout) == .timedOut
        } else {
            done.wait()
            didTimeOut = false
        }
        if didTimeOut {
            answerLock.withLock { hasTimedOut = true }
            if let call { lock.withLock { calls.removeValue(forKey: call) } }
        }
        return answerLock.withLock { answer }
    }

    @discardableResult
    private func start(_ kind: UInt16, _ body: Data, completion: @escaping (Data?) -> Void) -> UInt32? {
        let call = lock.withLock { () -> UInt32? in
            guard !hasEnded, calls.count < Self.maximumBacklogMessages else { return nil }
            repeat { lastCall = lastCall == .max ? 1 : lastCall + 1 } while calls[lastCall] != nil
            calls[lastCall] = completion
            return lastCall
        }
        guard let call else { completion(nil); return nil }
        if !table.post(.call, self, kind: kind, call: call, body: body) { lock.withLock { calls.removeValue(forKey: call) }?(nil) }
        return call
    }

    public func close() {
        lock.withLock { isClosed = true }
        guard end() else { return }
        table.remove(self)
        table.post(.close, self)
    }

    func begin(_ make: @escaping () -> Handlers?) {
        queue.async { [self] in
            guard let made = make() else { return close() }
            let isLate = lock.withLock { () -> Bool in
                if !hasReportedEnd { handlers = made }
                return hasReportedEnd
            }
            if isLate { made.onEnd() }
        }
    }

    @discardableResult
    func end() -> Bool {
        let (isFirst, waiting) = lock.withLock { () -> (Bool, [(Data?) -> Void]) in
            defer {
                hasEnded = true
                calls = [:]
            }
            return (!hasEnded, Array(calls.values))
        }
        guard isFirst else { return false }
        waiting.forEach { $0(nil) }
        queue.async { [self] in
            let ended = lock.withLock { () -> Handlers? in
                defer {
                    handlers = nil
                    hasReportedEnd = true
                }
                return handlers
            }
            ended?.onEnd()
        }
        return true
    }

    func receive(_ envelope: IsolatedChannelEnvelope, _ attachments: IsolatedAttachments) -> Bool {
        if envelope.event == .reply {
            lock.withLock { calls.removeValue(forKey: envelope.call) }?(envelope.body)
            return true
        }
        let cost = envelope.body.count
        let isAdmitted = lock.withLock { () -> Bool in
            guard backlog.messages < Self.maximumBacklogMessages, cost <= Self.maximumBacklogBytes - backlog.bytes else { return false }
            backlog = (backlog.messages + 1, backlog.bytes + cost)
            return true
        }
        guard isAdmitted else { return false }
        let reply = envelope.event == .call ? { [weak self] (body: Data) in
            guard let self, self.isOpen else { return }
            self.table.post(.reply, self, kind: envelope.kind, call: envelope.call, body: body)
        } : nil
        let message = Message(kind: envelope.kind, body: envelope.body, attachments: attachments, reply: reply)
        queue.async { [self] in
            let handlers = lock.withLock { () -> Handlers? in
                backlog = (backlog.messages - 1, backlog.bytes - cost)
                return isClosed ? nil : self.handlers
            }
            autoreleasing { handlers?.onMessage(message) }
        }
        return true
    }
}

func autoreleasing(_ body: () -> Void) {
    #if canImport(ObjectiveC)
    autoreleasepool(invoking: body)
    #else
    body()
    #endif
}

struct IsolatedChannelEnvelope: Equatable {
    enum Event: UInt8 {
        case open = 1, message, call, reply, close
    }

    static let headerBytes = 27
    let epoch: UInt64
    let channel: UInt64
    let event: Event
    var kind: UInt16 = 0
    var call: UInt32 = 0
    var body = Data()

    var encoded: Data {
        var writer = IsolatedWriter(capacity: Self.headerBytes + body.count)
        writer.put(epoch)
        writer.put(channel)
        writer.put(event.rawValue)
        writer.put(kind)
        writer.put(call)
        writer.put(body)
        return writer.data
    }

    static func decode(_ data: Data) -> IsolatedChannelEnvelope? {
        IsolatedReader.read(data) { reader in
            let epoch = try reader.integer(UInt64.self), channel = try reader.integer(UInt64.self)
            guard let event = Event(rawValue: try reader.integer()) else { throw IsolatedFailureCode.malformedInput }
            let envelope = IsolatedChannelEnvelope(epoch: epoch, channel: channel, event: event, kind: try reader.integer(), call: try reader.integer(),
                                                   body: try reader.bytes(maximum: IsolatedFrame.maximumPayloadBytes))
            try reader.check(epoch != 0 && channel != 0 && (envelope.call != 0) == (event == .call || event == .reply))
            try reader.check(event != .close || (envelope.kind == 0 && envelope.body.isEmpty))
            return envelope
        }
    }
}

final class IsolatedChannelTable {
    let epoch: UInt64
    private let maximumMessageBytes: Int
    private let send: (IsolatedMessage) -> Void
    private let lock = NSLock()
    private var channels: [UInt64: IsolatedChannel] = [:]
    private var hasEnded = false
    var onRemove: () -> Void = {}
    /// Set by the helper's host: the table lives in a locked-down program.
    var servesFromHelper = false

    init(epoch: UInt64, maximumMessageBytes: Int, send: @escaping (IsolatedMessage) -> Void) {
        self.epoch = epoch
        self.maximumMessageBytes = maximumMessageBytes
        self.send = send
    }

    var isEmpty: Bool { lock.withLock { channels.isEmpty } }
    var isLost: Bool { lock.withLock { hasEnded } }
    subscript(id: UInt64) -> IsolatedChannel? { lock.withLock { channels[id] } }
    var count: Int { lock.withLock { channels.count } }

    func add(_ id: UInt64) -> IsolatedChannel {
        let channel = IsolatedChannel(id: id, table: self)
        let isLate = lock.withLock { () -> Bool in
            if !hasEnded { channels[id] = channel }
            return hasEnded
        }
        if isLate { channel.end() }
        return channel
    }

    func remove(_ channel: IsolatedChannel) {
        guard lock.withLock({ channels.removeValue(forKey: channel.id) }) != nil else { return }
        onRemove()
    }

    func end() {
        let ended = lock.withLock { () -> [IsolatedChannel] in
            defer { channels = [:] }
            hasEnded = true
            return channels.values.sorted { $0.id < $1.id }
        }
        ended.forEach { $0.end() }
    }

    @discardableResult
    func post(_ event: IsolatedChannelEnvelope.Event, _ channel: IsolatedChannel, kind: UInt16 = 0, call: UInt32 = 0, body: Data = Data(),
              attachments: IsolatedAttachments = IsolatedAttachments()) -> Bool {
        guard body.count <= maximumMessageBytes else {
            channel.close()
            return false
        }
        let envelope = IsolatedChannelEnvelope(epoch: epoch, channel: channel.id, event: event, kind: kind, call: call, body: body)
        send(IsolatedMessage(envelope.encoded, attachments: attachments))
        return true
    }

    func deliver(_ envelope: IsolatedChannelEnvelope, _ attachments: IsolatedAttachments) {
        guard let channel = self[envelope.channel] else { return }
        let isClosing = envelope.event == .close
        if isClosing { channel.end() }
        guard isClosing || !channel.receive(envelope, attachments) else { return }
        let tidy = { [self] in isClosing ? remove(channel) : channel.close() }
        if servesFromHelper {
            // Not a global queue in a helper: libdispatch watches the threads of those by opening `/proc/<thread>/stat` once a second,
            // the lock-down refuses it, and libdispatch then ends the whole helper. A queue with a label is not watched; each tidy-up gets
            // one of its own, because a shared serial one would hold every later one up behind one that waits.
            DispatchQueue(label: "org.telegram.IsolatedChannelTable.upkeep", qos: .userInitiated).async(execute: tidy)
        } else {
            DispatchQueue.global(qos: .userInitiated).async(execute: tidy)
        }
    }
}

public extension IsolatedMessageLimits {
    static func channels(maximumMessageBytes: Int, surfaces: Int = 0) -> IsolatedMessageLimits {
        IsolatedMessageLimits(maximumBytes: maximumMessageBytes + IsolatedChannelEnvelope.headerBytes, surfaces: surfaces)
    }

    var maximumChannelMessageBytes: Int { max(0, maximumBytes - IsolatedChannelEnvelope.headerBytes) }
}

public final class IsolatedChannels {
    private let service: () -> IsolatedService
    private let limits: IsolatedMessageLimits
    private let lock = NSRecursiveLock()
    private let routeLock = NSLock()
    private var route: (table: IsolatedChannelTable?, lastEpoch: UInt64) = (nil, 0)
    private var active: (table: IsolatedChannelTable, service: IsolatedService, lease: IsolatedLease?)? {
        didSet { routeLock.withLock { route.table = active?.table } }
    }
    private var lastID: UInt64 = 0
    private var holders: Set<UInt64> = []

    public init(limits: IsolatedMessageLimits, service: @escaping () -> IsolatedService) {
        self.limits = limits
        self.service = service
    }

    deinit { active?.table.end() }

    public var openCount: Int { routeLock.withLock { route.table }?.count ?? 0 }

    public func open(_ kind: UInt16, _ body: Data = Data(), onMessage: @escaping (IsolatedChannel.Message) -> Void, onEnd: @escaping () -> Void) -> IsolatedChannel {
        lock.lock()
        defer { lock.unlock() }
        let table = active?.table ?? begin()
        lastID += 1
        let channel = table.add(lastID)
        channel.begin { IsolatedChannel.Handlers(onMessage: onMessage, onEnd: onEnd) }
        table.post(.open, channel, kind: kind, body: body)
        return channel
    }

    public func holdPriority(_ held: Bool, for channel: IsolatedChannel) {
        lock.lock()
        defer { lock.unlock() }
        guard let active, active.table[channel.id] === channel else { return }
        setHolder(channel.id, held)
    }

    private func setHolder(_ id: UInt64, _ held: Bool) {
        let wasHeld = !holders.isEmpty
        if held { holders.insert(id) } else { holders.remove(id) }
        if wasHeld == holders.isEmpty { active?.service.holdPriority(!holders.isEmpty) }
    }

    private func begin() -> IsolatedChannelTable {
        let service = self.service()
        let epoch = routeLock.withLock { () -> UInt64 in
            route.lastEpoch += 1
            return route.lastEpoch
        }
        let table = IsolatedChannelTable(epoch: epoch, maximumMessageBytes: limits.maximumChannelMessageBytes, send: service.post)
        table.onRemove = { [weak self, weak table] in table.map { self?.prune($0) } }
        service.receive { [weak self] message in self?.receive(message) ?? true }
        active = (table, service, nil)
        active?.lease = service.lease { [weak self, weak table] in table.map { self?.lose($0) } }
        return table
    }

    private func prune(_ table: IsolatedChannelTable) {
        lock.lock()
        defer { lock.unlock() }
        guard active?.table === table else { return }
        for id in holders where table[id] == nil { setHolder(id, false) }
        if table.isEmpty { active = nil }
    }

    private func lose(_ table: IsolatedChannelTable) {
        lock.lock()
        if active?.table === table {
            holders = []
            active = nil
        }
        lock.unlock()
        table.end()
    }

    private func receive(_ message: IsolatedMessage) -> Bool {
        guard let envelope = IsolatedChannelEnvelope.decode(message.data), envelope.event != .open else { return false }
        let route = routeLock.withLock { self.route }
        guard envelope.epoch <= route.lastEpoch else { return false }
        if let table = route.table, table.epoch == envelope.epoch { table.deliver(envelope, message.attachments) }
        return true
    }
}

public final class IsolatedChannelHost {
    public typealias Accept = (_ channel: IsolatedChannel, _ kind: UInt16, _ body: Data) -> IsolatedChannel.Handlers?

    private let limits: IsolatedMessageLimits
    private let maximumChannels: Int
    private let accept: Accept
    private let lock = NSLock()
    private var post: (IsolatedMessage) -> Void = { _ in }
    private var table: IsolatedChannelTable?
    private var lastID: UInt64 = 0

    public init(limits: IsolatedMessageLimits, maximumChannels: Int, accept: @escaping Accept) {
        self.limits = limits
        self.maximumChannels = maximumChannels
        self.accept = accept
    }

    public func attach(_ post: @escaping (IsolatedMessage) -> Void) { lock.withLock { self.post = post } }
    public func end() { lock.withLock { table }?.end() }

    func receive(_ message: IsolatedMessage) -> Bool {
        guard let envelope = IsolatedChannelEnvelope.decode(message.data) else { return false }
        let table = self.table(for: envelope.epoch)
        guard let current = table else { return true }
        guard envelope.event == .open else {
            guard envelope.channel <= lastID else { return false }
            current.deliver(envelope, message.attachments)
            return true
        }
        guard envelope.channel > lastID else { return false }
        lastID = envelope.channel
        let channel = current.add(envelope.channel)
        if current.count > maximumChannels {
            channel.close()
        } else {
            channel.begin { [accept] in accept(channel, envelope.kind, envelope.body) }
        }
        return true
    }

    private func table(for epoch: UInt64) -> IsolatedChannelTable? {
        let (ended, table) = lock.withLock { () -> (IsolatedChannelTable?, IsolatedChannelTable?) in
            let previous = self.table
            if let previous, epoch <= previous.epoch { return (nil, epoch == previous.epoch ? previous : nil) }
            let next = IsolatedChannelTable(epoch: epoch, maximumMessageBytes: limits.maximumChannelMessageBytes, send: post)
            next.servesFromHelper = true
            self.table = next
            return (previous, next)
        }
        ended?.end()
        return table
    }
}
