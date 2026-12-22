import BoundedMemory
import AppKit
import IOSurface
import LottieRenderCore

protocol LottieRenderAwaiting: AnyObject {
    var isAnswered: Bool { get }
}

final class LottieRenderPending<T>: LottieRenderAwaiting {
    enum Outcome {
        case value(T)
        case failed
        case timedOut
    }

    private let lock = NSLock()
    private let semaphore = DispatchSemaphore(value: 0)
    private var answered = false
    private var abandoned = false
    private var value: T?
    private var lateAnswer: ((T?) -> Void)?

    var isAnswered: Bool {
        lock.lock()
        defer { lock.unlock() }
        return answered
    }

    func whenAbandoned(_ handler: @escaping (T?) -> Void) {
        lock.lock()
        if !answered {
            lateAnswer = handler
        }
        lock.unlock()
    }

    func whenFinished(_ handler: @escaping (T?) -> Void) {
        lock.lock()
        if answered {
            let value = self.value
            lock.unlock()
            handler(value)
            return
        }
        abandoned = true
        lateAnswer = handler
        lock.unlock()
    }

    func finish(_ value: T?) {
        lock.lock()
        if answered {
            lock.unlock()
            return
        }
        answered = true
        let handler = lateAnswer
        lateAnswer = nil
        if abandoned {
            lock.unlock()
            handler?(value)
            return
        }
        self.value = value
        lock.unlock()
        semaphore.signal()
    }

    func wait(timeout: TimeInterval) -> Outcome {
        if semaphore.wait(timeout: .now() + timeout) == .timedOut {
            lock.lock()
            if !answered {
                abandoned = true
                lock.unlock()
                return .timedOut
            }
            lock.unlock()
            semaphore.wait()
        }
        lock.lock()
        defer { lock.unlock() }
        if let value = value {
            return .value(value)
        }
        return .failed
    }
}

enum LottieRenderSlotState {
    case idle
    case busy
    case culprit
}

final class LottieRenderBoard {
    let surface: IOSurface
    let serviceGeneration: Int
    private let lock = NSLock()
    private var freeSlots: [Int32]

    init?(serviceGeneration: Int) {
        guard let surface = LottieRenderXPCInterface.makeSurface(byteCount: LottieRenderXPCInterface.boardBytes, rowBytes: LottieRenderXPCInterface.boardBytes) else {
            return nil
        }
        self.serviceGeneration = serviceGeneration
        self.surface = surface
        self.freeSlots = Array((0 ..< Int32(LottieRenderXPCInterface.boardSlots)).reversed())
    }

    func reserve() -> LottieRenderSlot? {
        lock.lock()
        let index = freeSlots.popLast()
        lock.unlock()
        return index.map { LottieRenderSlot(board: self, index: $0) }
    }

    fileprivate func release(_ index: Int32) {
        LottieRenderXPCInterface.writeBoard(surface, slot: index, value: LottieRenderXPCInterface.boardSlotIdle)
        lock.lock()
        freeSlots.append(index)
        lock.unlock()
    }

    var freeSlotCount: Int {
        lock.lock()
        defer { lock.unlock() }
        return freeSlots.count
    }
}

final class LottieRenderSlot {
    let board: LottieRenderBoard
    let index: Int32
    private let lock = NSLock()
    private var settled = false

    init(board: LottieRenderBoard, index: Int32) {
        self.board = board
        self.index = index
    }

    deinit {
        _ = settle()
    }

    func settle() -> LottieRenderSlotState {
        lock.lock()
        if settled {
            lock.unlock()
            return .idle
        }
        settled = true
        lock.unlock()
        let value = LottieRenderXPCInterface.readBoard(board.surface, slot: index)
        board.release(index)
        switch value {
        case LottieRenderXPCInterface.boardSlotCulprit:
            return .culprit
        case LottieRenderXPCInterface.boardSlotBusy:
            return .busy
        default:
            return .idle
        }
    }
}

struct LottieServiceProcess: Hashable {
    let pid: Int32
    let started: UInt64

    init(pid: Int32, started: UInt64) {
        self.pid = pid
        self.started = started
    }

    init?(connection: NSXPCConnection) {
        let pid = connection.processIdentifier
        guard pid > 0 else { return nil }
        var info = proc_bsdinfo()
        let size = Int32(MemoryLayout<proc_bsdinfo>.size)
        let read = proc_pidinfo(pid, PROC_PIDTBSDINFO, 0, &info, size)
        self.init(pid: pid, started: read == size ? info.pbi_start_tvsec * 1_000_000 + info.pbi_start_tvusec : 0)
    }
}

final class LottieRenderChannel {
    static func uptime() -> TimeInterval {
        return ProcessInfo.processInfo.systemUptime
    }

    private let makeConnection: () -> NSXPCConnection
    private let lock = NSLock()
    private var connection: NSXPCConnection?
    private var generationValue: Int = 0
    private var board: LottieRenderBoard?
    private var boardGeneration: Int = -1
    private var inflight: [UInt64: TimeInterval] = [:]
    private var nextTicket: UInt64 = 0
    var lost: ((String) -> Void)?
    var serviceGeneration: () -> Int = { 0 }
    var serviceDied: (Int, LottieServiceProcess?) -> Void = { _, _ in }
    var connectionReset: (LottieServiceProcess?) -> Void = { _ in }
    var admitLaunch: () -> Bool = { true }
    var requestStarted: () -> Void = {}
    private var connectionServiceGeneration = 0
    private var connectionProcess: LottieServiceProcess?

    init(makeConnection: @escaping () -> NSXPCConnection) {
        self.makeConnection = makeConnection
    }

    deinit {
        connection?.invalidate()
    }

    var generation: Int {
        lock.lock()
        defer { lock.unlock() }
        return generationValue
    }

    var currentBoard: LottieRenderBoard? {
        lock.lock()
        defer { lock.unlock() }
        return board
    }

    var oldestRequestStart: TimeInterval? {
        lock.lock()
        defer { lock.unlock() }
        return inflight.values.min()
    }

    func stalledRequest(olderThan limit: TimeInterval, now: TimeInterval) -> (connection: ObjectIdentifier, ticket: UInt64)? {
        lock.lock()
        defer { lock.unlock() }
        guard let connection = connection, let oldest = inflight.min(by: { $0.value < $1.value }), now - oldest.value > limit else {
            return nil
        }
        return (ObjectIdentifier(connection), oldest.key)
    }

    func isCurrent(generation: Int) -> Bool {
        lock.lock()
        defer { lock.unlock() }
        return generationValue == generation
    }

    private func current(reserving: Bool, expectedGeneration: Int? = nil) -> (connection: NSXPCConnection, slot: LottieRenderSlot?, generation: Int)? {
        lock.lock()
        defer { lock.unlock() }
        if let expectedGeneration, generationValue != expectedGeneration {
            return nil
        }
        let connection: NSXPCConnection
        if let existing = self.connection {
            connection = existing
        } else {
            guard admitLaunch() else { return nil }
            connectionServiceGeneration = serviceGeneration()
            connection = makeConnection()
            connection.remoteObjectInterface = LottieRenderXPCInterface.service()
            connection.interruptionHandler = { [weak self, weak connection] in
                self?.lost(connection, invalidated: false)
            }
            connection.invalidationHandler = { [weak self, weak connection] in
                self?.lost(connection, invalidated: true)
            }
            connection.resume()
            self.connection = connection
            connectionProcess = nil
        }
        if boardGeneration != generationValue {
            boardGeneration = generationValue
            board = LottieRenderBoard(serviceGeneration: serviceGeneration())
            if let board = board {
                (connection.remoteObjectProxyWithErrorHandler({ _ in }) as? LottieRenderServiceXPC)?.attachBoard(board.surface)
            }
        }
        return (connection, reserving ? board?.reserve() : nil, generationValue)
    }

    var activeConnection: NSXPCConnection? {
        lock.lock()
        defer { lock.unlock() }
        return connection
    }

    func lost(_ connection: NSXPCConnection?, invalidated: Bool) {
        lock.lock()
        guard let connection = connection, connection === self.connection else {
            lock.unlock()
            return
        }
        generationValue += 1
        inflight.removeAll()
        self.connection = nil
        let died = connectionServiceGeneration
        let process = connectionProcess ?? LottieServiceProcess(connection: connection)
        connectionProcess = nil
        lock.unlock()
        serviceDied(died, process)
        if !invalidated { connection.invalidate() }
        lost?(invalidated ? "invalidated" : "interrupted")
    }

    @discardableResult
    func reset(_ reason: String, ifStalled stalled: (connection: ObjectIdentifier, ticket: UInt64)? = nil) -> Bool {
        lock.lock()
        guard let connection = self.connection else {
            lock.unlock()
            return false
        }
        if let stalled = stalled, ObjectIdentifier(connection) != stalled.connection || inflight[stalled.ticket] == nil {
            lock.unlock()
            return false
        }
        generationValue += 1
        inflight.removeAll()
        self.connection = nil
        let process = connectionProcess ?? LottieServiceProcess(connection: connection)
        connectionProcess = nil
        lock.unlock()
        connectionReset(process)
        connection.invalidate()
        lost?(reason)
        return true
    }

    private func track() -> UInt64 {
        lock.lock()
        nextTicket += 1
        let ticket = nextTicket
        inflight[ticket] = LottieRenderChannel.uptime()
        lock.unlock()
        requestStarted()
        return ticket
    }

    private func untrack(_ ticket: UInt64, answeredBy connection: NSXPCConnection?) {
        lock.lock()
        inflight.removeValue(forKey: ticket)
        let identify = connection != nil && connection === self.connection && connectionProcess == nil
        lock.unlock()
        guard identify, let connection = connection, let process = LottieServiceProcess(connection: connection) else { return }
        lock.lock()
        if connection === self.connection, connectionProcess == nil {
            connectionProcess = process
        }
        lock.unlock()
    }

    private func issue<T>(on connection: NSXPCConnection, _ body: (LottieRenderServiceXPC, @escaping (T) -> Void) -> Void) -> LottieRenderPending<T> {
        let pending = LottieRenderPending<T>()
        let ticket = track()
        let finish: (T?) -> Void = { [weak self, weak connection] value in
            self?.untrack(ticket, answeredBy: value == nil ? nil : connection)
            pending.finish(value)
        }
        guard let service = connection.remoteObjectProxyWithErrorHandler({ _ in
            finish(nil)
        }) as? LottieRenderServiceXPC else {
            finish(nil)
            return pending
        }
        body(service) { value in
            finish(value)
        }
        return pending
    }

    func reservingRequest<T>(_ body: (LottieRenderServiceXPC, Int32, @escaping (T) -> Void) -> Void) -> (pending: LottieRenderPending<T>, slot: LottieRenderSlot?, generation: Int) {
        guard let (connection, slot, generation) = current(reserving: true) else {
            let pending = LottieRenderPending<T>()
            pending.finish(nil)
            return (pending, nil, self.generation)
        }
        let pending: LottieRenderPending<T> = issue(on: connection) { service, reply in
            body(service, slot?.index ?? LottieRenderXPCInterface.untrackedSlot, reply)
        }
        return (pending, slot, generation)
    }

    func request<T>(generation expectedGeneration: Int? = nil, _ body: (LottieRenderServiceXPC, @escaping (T) -> Void) -> Void) -> LottieRenderPending<T> {
        guard let current = current(reserving: false, expectedGeneration: expectedGeneration) else {
            let pending = LottieRenderPending<T>()
            pending.finish(nil)
            return pending
        }
        return issue(on: current.connection, body)
    }

    func send(generation expectedGeneration: Int? = nil, _ body: (LottieRenderServiceXPC) -> Void) {
        guard let connection = current(reserving: false, expectedGeneration: expectedGeneration)?.connection else { return }
        if let service = connection.remoteObjectProxyWithErrorHandler({ _ in }) as? LottieRenderServiceXPC {
            body(service)
        }
    }

    func close(_ id: Int64, slot: LottieRenderSlot?, key: Int, pool: LottieRenderPool?, generation: Int? = nil) {
        let pending: LottieRenderPending<Bool> = request(generation: generation) { service, reply in
            service.close(id, reply: {
                reply(true)
            })
        }
        pending.whenFinished { _ in
            if let pool = pool {
                pool.charge(slot, key: key, while: "closing it")
            } else {
                _ = slot?.settle()
            }
        }
    }
}

public final class LottieRenderPool {
    struct Record {
        var strikes = 0
        var blockedUntil: CFAbsoluteTime = 0
        var lastIncident: CFAbsoluteTime = -.infinity
        var suspicions = 0
        var lastCrash = -1
        var touched: CFAbsoluteTime = 0
    }

    private static let sharedLock = NSLock()
    private static var storedShared: LottieRenderPool?
    private static var installedServiceName: String?
    public static var shared: LottieRenderPool? {
        sharedLock.lock()
        defer { sharedLock.unlock() }
        return storedShared
    }

    static let failuresBeforePoisoned = 3
    static let openAttempts = 2
    static let slowFrame: TimeInterval = 0.5
    static let poisonBase: TimeInterval = 15
    static let poisonLimit: TimeInterval = 600
    static let suspicionsPerStrike = 2
    static let longestCredibleRender: Double = 3600
    static let rememberedCrashes = 64
    static let maximumLossesPerMinute = 8
    static let maximumTerminalPayloads = 4096

    public var log: ((String) -> Void)?
    var clock: () -> CFAbsoluteTime = { ProcessInfo.processInfo.systemUptime }
    var isMainThread: () -> Bool = { Thread.isMainThread }
    var timeoutOverride: TimeInterval?
    var stallLimit: TimeInterval = 10
    var recordLifetime: TimeInterval = 3600
    var maximumRecords = 2048

    let channels: [LottieRenderChannel]
    private let lock = NSLock()
    private var nextChannel = 0
    private var records: [Int: Record] = [:]
    private var strikingCrashes: [Int] = []
    private var serviceGenerationValue = 0
    private var terminalPayloads = Set<Int>()
    private var terminalPayloadLimitReached = false
    private var losses: [(time: CFAbsoluteTime, process: LottieServiceProcess?)] = []
    private var nextLaunchTime: CFAbsoluteTime = -.infinity
    private var monitor: DispatchSourceTimer?
    private var monitorDemand: UInt64 = 0

    public init(connections: Int, makeConnection: @escaping () -> NSXPCConnection) {
        self.channels = (0 ..< max(1, connections)).map { _ in LottieRenderChannel(makeConnection: makeConnection) }
        for (index, channel) in channels.enumerated() {
            channel.lost = { [weak self] reason in
                self?.log?("connection \(index) to the lottie service was \(reason)")
            }
            channel.serviceGeneration = { [weak self] in
                self?.serviceGeneration ?? 0
            }
            channel.serviceDied = { [weak self] generation, process in
                self?.serviceDied(generation, process: process)
            }
            channel.admitLaunch = { [weak self] in self?.admitLaunch() ?? false }
            channel.connectionReset = { [weak self] process in self?.recordConnectionReset(process: process) }
            channel.requestStarted = { [weak self] in self?.armMonitor() }
        }
    }

    deinit {
        monitor?.cancel()
    }

    var isMonitorArmed: Bool {
        lock.lock()
        defer { lock.unlock() }
        return monitor != nil
    }

    private func armMonitor() {
        lock.lock()
        defer { lock.unlock() }
        monitorDemand &+= 1
        guard monitor == nil else { return }
        let monitor = DispatchSource.makeTimerSource(queue: DispatchQueue.global(qos: .utility))
        monitor.schedule(deadline: .now() + 1.0, repeating: 1.0, leeway: .milliseconds(250))
        monitor.setEventHandler { [weak self] in
            self?.monitorTick()
        }
        monitor.resume()
        self.monitor = monitor
    }

    private func monitorTick() {
        lock.lock()
        let demand = monitorDemand
        lock.unlock()
        resetStalledConnections()
        let idle = channels.allSatisfy { $0.oldestRequestStart == nil }
        lock.lock()
        if idle, demand == monitorDemand {
            monitor?.cancel()
            monitor = nil
        }
        lock.unlock()
    }

    func openTimeout() -> TimeInterval {
        return timeoutOverride ?? (isMainThread() ? 1.0 : 5.0)
    }

    func openAttempts() -> Int {
        return isMainThread() ? 1 : LottieRenderPool.openAttempts
    }

    func renderTimeout() -> TimeInterval {
        return timeoutOverride ?? 5.0
    }

    public static func embeddedServiceName(bundle: Bundle = .main) -> String? {
        let url = bundle.bundleURL.appendingPathComponent("Contents/XPCServices", isDirectory: true).appendingPathComponent(LottieRenderXPCInterface.bundleName, isDirectory: true)
        return Bundle(url: url)?.bundleIdentifier
    }

    @discardableResult
    public static func install(serviceName: String? = embeddedServiceName(), log: ((String) -> Void)? = nil) -> LottieRenderPool? {
        guard let serviceName = serviceName else {
            log?("\(LottieRenderXPCInterface.bundleName) is missing from the app bundle, animations will not render")
            return nil
        }
        sharedLock.lock()
        defer { sharedLock.unlock() }
        if installedServiceName == serviceName, let pool = storedShared {
            pool.log = log
            return pool
        }
        let connections = min(4, max(2, ProcessInfo.processInfo.activeProcessorCount / 2))
        let pool = LottieRenderPool(connections: connections, makeConnection: {
            return NSXPCConnection(serviceName: serviceName)
        })
        pool.log = log
        storedShared = pool
        installedServiceName = serviceName
        return pool
    }

    public func prewarm() {
        for (index, channel) in channels.enumerated() {
            DispatchQueue.global(qos: .utility).async { [weak self] in
                let pending: LottieRenderPending<Bool> = channel.request { service, reply in
                    service.ping(reply: reply)
                }
                let timeout = DispatchWorkItem { [weak self] in
                    if !pending.isAnswered {
                        self?.log?("the lottie service ping timed out on connection \(index)")
                    }
                }
                DispatchQueue.global(qos: .utility).asyncAfter(deadline: .now() + 10.0, execute: timeout)
                pending.whenFinished { [weak self] sandboxed in
                    timeout.cancel()
                    guard let sandboxed else {
                        self?.log?("the lottie service did not answer the ping on connection \(index)")
                        return
                    }
                    if !sandboxed {
                        self?.log?("the lottie service is not sandboxed and refuses to render")
                    }
                    #if DEBUG
                    let status: LottieRenderPending<Data> = channel.request { service, reply in
                        if let bootstrapStatus = service.bootstrapStatus {
                            bootstrapStatus(reply)
                        } else {
                            reply(Data())
                        }
                    }
                    status.whenFinished { [weak self] data in
                        if let data {
                            self?.log?("the lottie service on connection \(index) reports bootstrap status \(String(decoding: data, as: UTF8.self))")
                        }
                    }
                    #endif
                }
            }
        }
    }

    public func makeRenderer(data: Data, options: LottieRenderOptions = LottieRenderOptions()) -> LottieRemoteRenderer? {
        return LottieRemoteRenderer(data: data, options: options, pool: self)
    }

    func makeRenderer(json: String) -> LottieRemoteRenderer? {
        return makeRenderer(data: Data(json.utf8))
    }

    func channel() -> LottieRenderChannel {
        lock.lock()
        defer { lock.unlock() }
        let channel = channels[nextChannel % channels.count]
        nextChannel = (nextChannel + 1) % channels.count
        return channel
    }

    func channel(after channel: LottieRenderChannel) -> LottieRenderChannel {
        let index = channels.firstIndex(where: { $0 === channel }) ?? 0
        return channels[(index + 1) % channels.count]
    }

    func resetStalledConnections() {
        let now = LottieRenderChannel.uptime()
        let stalled = channels.compactMap { channel in
            channel.stalledRequest(olderThan: stallLimit, now: now).map { (channel: channel, request: $0) }
        }
        resetStalled(stalled)
    }

    func resetStalled(_ stalled: [(channel: LottieRenderChannel, request: (connection: ObjectIdentifier, ticket: UInt64))]) {
        let dropped = stalled.filter { entry in
            entry.channel.reset("dropped after \(Int(stallLimit)) s without an answer", ifStalled: entry.request)
        }
        if dropped.count > 1 {
            log?("\(dropped.count) connections to the lottie service stopped answering, dropping every connection")
            for channel in channels where !dropped.contains(where: { $0.channel === channel }) {
                channel.reset("dropped with the other stalled connections")
            }
        }
    }

    var serviceGeneration: Int {
        lock.lock()
        defer { lock.unlock() }
        return serviceGenerationValue
    }

    func serviceDied(_ generation: Int, process: LottieServiceProcess? = nil) {
        lock.lock()
        if generation == serviceGenerationValue {
            serviceGenerationValue += 1
            recordServiceFailureLocked(process: process)
        }
        lock.unlock()
    }

    func recordConnectionReset(process: LottieServiceProcess? = nil) {
        lock.lock()
        recordServiceFailureLocked(process: process)
        lock.unlock()
    }

    private func recordServiceFailureLocked(process: LottieServiceProcess?) {
        let now = clock()
        losses.removeAll { now - $0.time >= 60 }
        if let process = process, losses.contains(where: { $0.process == process }) { return }
        losses.append((now, process))
        if losses.count > Self.maximumLossesPerMinute {
            losses.removeFirst(losses.count - Self.maximumLossesPerMinute)
        }
        let delay = losses.count == 1 ? 0 : min(8, 0.25 * pow(2, Double(min(6, losses.count - 2))))
        nextLaunchTime = max(nextLaunchTime, now + delay)
    }

    func admitLaunch() -> Bool {
        lock.lock()
        defer { lock.unlock() }
        let now = clock()
        losses.removeAll { now - $0.time >= 60 }
        return now >= nextLaunchTime && losses.count < Self.maximumLossesPerMinute
    }

    func hasTerminalFailure(_ key: Int) -> Bool {
        lock.lock()
        defer { lock.unlock() }
        return terminalPayloadLimitReached || terminalPayloads.contains(key)
    }

    private func isExpired(_ record: Record, now: CFAbsoluteTime) -> Bool {
        return now >= record.blockedUntil && now - record.touched > recordLifetime
    }

    private func recordLocked(_ key: Int, now: CFAbsoluteTime) -> Record? {
        guard let record = records[key], !isExpired(record, now: now) else {
            return nil
        }
        return record
    }

    private func updateLocked<T>(_ key: Int, _ body: (inout Record, CFAbsoluteTime) -> T) -> T {
        let now = clock()
        var record = recordLocked(key, now: now) ?? Record()
        let result = body(&record, now)
        record.touched = now
        records[key] = record
        if records.count > maximumRecords {
            pruneLocked(now: now)
        }
        return result
    }

    private func pruneLocked(now: CFAbsoluteTime) {
        records = records.filter { !isExpired($0.value, now: now) }
        let excess = records.count - maximumRecords
        if excess > 0 {
            for (key, _) in records.sorted(by: { $0.value.touched < $1.value.touched }).prefix(excess) {
                records.removeValue(forKey: key)
            }
        }
    }

    var recordCount: Int {
        lock.lock()
        defer { lock.unlock() }
        return records.count
    }

    func isPoisoned(_ key: Int) -> Bool {
        lock.lock()
        defer { lock.unlock() }
        if terminalPayloadLimitReached || terminalPayloads.contains(key) { return true }
        let now = clock()
        guard let record = recordLocked(key, now: now), record.strikes >= LottieRenderPool.failuresBeforePoisoned else {
            return false
        }
        return now < record.blockedUntil
    }

    func failureCount(_ key: Int) -> Int {
        lock.lock()
        defer { lock.unlock() }
        return recordLocked(key, now: clock())?.strikes ?? 0
    }

    func suspicionCount(_ key: Int) -> Int {
        lock.lock()
        defer { lock.unlock() }
        return recordLocked(key, now: clock())?.suspicions ?? 0
    }

    func recordFailure(_ key: Int, _ reason: String = "failure", crash: Int? = nil) {
        lock.lock()
        let (count, blocked, spared) = recordFailureLocked(key, crash: crash)
        lock.unlock()
        if let blocked = blocked {
            log?("animation \(key) blocked for \(Int(blocked)) s after \(count) failures, last: \(reason)")
        } else if spared {
            log?("animation \(key) \(reason) (\(count)), only suspected: this crash already struck another animation")
        } else {
            log?("animation \(key) \(reason) (\(count))")
        }
    }

    private func recordFailureLocked(_ key: Int, crash: Int?) -> (count: Int, blocked: TimeInterval?, spared: Bool) {
        let crashAlreadyStruck = crash.map { strikingCrashes.contains($0) } ?? false
        let outcome: (count: Int, blocked: TimeInterval?, spared: Bool) = updateLocked(key) { record, now in
            record.lastIncident = now
            if crashAlreadyStruck {
                record.suspicions = LottieRenderPool.suspicionsPerStrike - 1
                return (record.strikes, nil, true)
            }
            record.strikes += 1
            guard record.strikes >= LottieRenderPool.failuresBeforePoisoned else {
                return (record.strikes, nil, false)
            }
            let duration = min(LottieRenderPool.poisonLimit, LottieRenderPool.poisonBase * pow(2, Double(record.strikes - LottieRenderPool.failuresBeforePoisoned)))
            record.blockedUntil = now + duration
            return (record.strikes, duration, false)
        }
        if !crashAlreadyStruck, let crash = crash {
            strikingCrashes.append(crash)
            if strikingCrashes.count > LottieRenderPool.rememberedCrashes {
                strikingCrashes.removeFirst(strikingCrashes.count - LottieRenderPool.rememberedCrashes)
            }
        }
        return outcome
    }

    func recordCleanLoop(_ key: Int, since: CFAbsoluteTime) {
        lock.lock()
        let now = clock()
        if var record = recordLocked(key, now: now), record.strikes > 0, record.lastIncident < since {
            record.strikes = 0
            record.blockedUntil = 0
            record.touched = now
            records[key] = record
        }
        lock.unlock()
    }

    func recordSlowRender(_ key: Int, duration: Double, frames: Int32) -> Bool {
        guard frames >= 1, duration.isFinite else {
            return false
        }
        let duration = min(max(duration, 0), LottieRenderPool.longestCredibleRender)
        guard duration > LottieRenderPool.slowFrame * Double(frames) else {
            return false
        }
        recordFailure(key, "slow render \(Int(duration * 1000)) ms for \(frames) frames")
        return true
    }

    func recordSuspicion(_ key: Int, _ reason: String, crash: Int? = nil) {
        lock.lock()
        let strike: Bool = updateLocked(key) { record, now in
            record.lastIncident = now
            record.suspicions += 1
            guard record.suspicions >= LottieRenderPool.suspicionsPerStrike else {
                return false
            }
            record.suspicions = 0
            return true
        }
        lock.unlock()
        if strike {
            recordFailure(key, "busy in \(LottieRenderPool.suspicionsPerStrike) service crashes, last \(reason)", crash: crash)
        } else {
            log?("animation \(key) was busy when the service died, \(reason)")
        }
    }

    func recordCulprit(_ key: Int, _ reason: String) {
        lock.lock()
        if terminalPayloads.count < Self.maximumTerminalPayloads {
            terminalPayloads.insert(key)
        } else if !terminalPayloads.contains(key) {
            terminalPayloadLimitReached = true
        }
        lock.unlock()
        log?("animation \(key) disabled for this session after attributed service failure \(reason)")
    }

    private func claimCrash(_ crash: Int, for key: Int) -> Bool {
        lock.lock()
        defer { lock.unlock() }
        return updateLocked(key) { record, _ in
            guard record.lastCrash != crash else {
                return false
            }
            record.lastCrash = crash
            return true
        }
    }

    func charge(_ slot: LottieRenderSlot?, key: Int, while activity: String) {
        guard let slot = slot else {
            return
        }
        let state = slot.settle()
        guard state != .idle else {
            return
        }
        let crash = slot.board.serviceGeneration
        if state == .culprit {
            recordCulprit(key, "while \(activity)")
            return
        }
        guard claimCrash(crash, for: key) else {
            return
        }
        switch state {
        case .culprit:
            break
        case .busy:
            recordSuspicion(key, "while \(activity)", crash: crash)
        case .idle:
            break
        }
    }
}

final class LottieRenderTicket: LottieRenderAwaiting {
    var isAnswered = false
}

public final class LottieRemoteRenderer: NSObject {
    private typealias Batch = (first: Int32, count: Int32, step: Int32, width: Int32, height: Int32, bytesPerRow: Int32, colorsVersion: Int, generation: Int)
    private typealias OpenReply = (id: Int64, start: Int32, end: Int32, fps: Int32)
    private typealias RenderReply = (rendered: Int32, duration: Double)

    private struct RenderRequest {
        let id: Int64
        let index: Int32
        let count: Int32
        let step: Int32
        let width: Int32
        let height: Int32
        let bytesPerRow: Int32
        let colorsVersion: Int
        let generation: Int
        let surface: IOSurface
        let freshlyOpened: Bool
    }

    enum OpenOutcome {
        case opened(id: Int64, start: Int32, end: Int32, fps: Int32, generation: Int, slot: LottieRenderSlot?)
        case refused
        case full
        case lost
        case timedOut(LottieRenderAwaiting)
    }

    private let pool: LottieRenderPool
    let channel: LottieRenderChannel
    private let json: Data
    private let options: Data
    let key: Int
    private let stateLock = NSLock()
    private let renderLock = NSLock()
    private(set) var id: Int64 = 0
    private var generation: Int = -1
    private var instanceSlot: LottieRenderSlot?
    private var colors: [(keyPath: String, red: Double, green: Double, blue: Double)] = []
    private(set) var colorsVersion: Int = 0
    var hasCachedBatch: Bool {
        stateLock.lock()
        defer { stateLock.unlock() }
        return batch != nil
    }
    private var surface: IOSurface?
    private var attachedGeneration: Int = -1
    var surfaceAttachCount: Int = 0
    private var lastIndex: Int32?
    private var batch: Batch?
    private var outstanding: LottieRenderAwaiting?
    private var cleanSince: CFAbsoluteTime
    private var cleanCovered: Int?
    private var cleanPassFinished = false
    private let start: Int32
    private let end: Int32
    private let rate: Int32

    static func key(for json: Data) -> Int {
        var hasher = Hasher()
        hasher.combine(json)
        return hasher.finalize()
    }

    public var hasTerminalFailure: Bool {
        return pool.hasTerminalFailure(key)
    }

    public var terminalFailureCheck: () -> Bool {
        let pool = self.pool
        let key = self.key
        return { pool.hasTerminalFailure(key) }
    }

    init?(data: Data, options: LottieRenderOptions, pool: LottieRenderPool) {
        let isDefaultOptions = options == LottieRenderOptions()
        guard options.isValid, let encodedOptions = isDefaultOptions ? Data() : (try? JSONEncoder().encode(options)) else { return nil }
        guard !data.isEmpty, data.count <= LottieRenderXPCInterface.maximumJSONSize else {
            return nil
        }
        let key = LottieRemoteRenderer.key(for: data)
        guard !pool.isPoisoned(key) else {
            return nil
        }
        guard !pool.isMainThread() else {
            pool.log?("refused to open animation \(key) on the main thread")
            return nil
        }
        var channel = pool.channel()
        var opened: (id: Int64, start: Int32, end: Int32, fps: Int32, generation: Int, slot: LottieRenderSlot?)?
        var attempts = 0
        var fullChannels = 0
        let allowedAttempts = pool.openAttempts()
        attempting: while attempts < allowedAttempts {
            switch LottieRemoteRenderer.open(data, options: encodedOptions, key: key, channel: channel, pool: pool) {
            case let .opened(id, start, end, fps, generation, slot):
                opened = (id, start, end, fps, generation, slot)
                break attempting
            case .refused:
                return nil
            case .full:
                fullChannels += 1
                guard fullChannels < pool.channels.count else {
                    pool.log?("every connection to the lottie service is at its instance limit")
                    return nil
                }
                channel = pool.channel(after: channel)
            case .lost, .timedOut:
                attempts += 1
            }
        }
        guard let opened = opened else {
            return nil
        }
        self.pool = pool
        self.channel = channel
        self.json = data
        self.options = encodedOptions
        self.key = key
        self.id = opened.id
        self.generation = opened.generation
        self.instanceSlot = opened.slot
        self.start = opened.start
        self.end = opened.end
        self.rate = opened.fps
        self.cleanSince = pool.clock()
        super.init()
    }

    deinit {
        closeInstance()
    }

    static func open(_ json: Data, options: Data, key: Int, channel: LottieRenderChannel, pool: LottieRenderPool, timeout: TimeInterval? = nil) -> OpenOutcome {
        guard !pool.isPoisoned(key) else { return .refused }
        let (pending, slot, generation): (LottieRenderPending<OpenReply>, LottieRenderSlot?, Int) = channel.reservingRequest { service, slotIndex, reply in
            service.open(json, options: options, slot: slotIndex, reply: { id, start, end, fps in
                reply((id, start, end, fps))
            })
        }
        pending.whenAbandoned { [weak pool, weak channel] late in
            if let late = late, late.id > 0, let channel = channel {
                channel.close(late.id, slot: slot, key: key, pool: pool, generation: generation)
            } else if let pool = pool {
                pool.charge(slot, key: key, while: "opening it")
            } else {
                _ = slot?.settle()
            }
        }
        switch pending.wait(timeout: min(pool.openTimeout(), timeout ?? .infinity)) {
        case let .value(reply):
            if reply.id == LottieRenderXPCInterface.instanceLimitReached {
                pool.charge(slot, key: key, while: "opening it")
                return .full
            }
            guard reply.id > 0 else {
                pool.charge(slot, key: key, while: "opening it")
                return .refused
            }
            guard LottieRenderXPCInterface.isValidTiming(start: reply.start, end: reply.end, fps: reply.fps) else {
                pool.log?("the lottie service opened animation \(key) with frames \(reply.start)...\(reply.end) at \(reply.fps) fps, refusing it")
                channel.close(reply.id, slot: slot, key: key, pool: pool, generation: generation)
                return .refused
            }
            guard channel.isCurrent(generation: generation) else {
                pool.charge(slot, key: key, while: "opening it")
                return .lost
            }
            guard !pool.hasTerminalFailure(key) else {
                channel.close(reply.id, slot: slot, key: key, pool: pool, generation: generation)
                return .refused
            }
            return .opened(id: reply.id, start: reply.start, end: reply.end, fps: reply.fps, generation: generation, slot: slot)
        case .failed:
            pool.charge(slot, key: key, while: "opening it")
            return .lost
        case .timedOut:
            return .timedOut(pending)
        }
    }

    public func startFrame() -> Int32 {
        return start
    }

    public func endFrame() -> Int32 {
        return end
    }

    public func fps() -> Int32 {
        return rate
    }

    public func setColor(_ color: NSColor, forKeyPath keyPath: String) {
        guard !keyPath.isEmpty, keyPath.utf8.count <= LottieRenderXPCInterface.maximumKeyPathLength, let rgb = color.usingColorSpace(.deviceRGB) else {
            return
        }
        let entry = (keyPath: keyPath, red: Double(rgb.redComponent), green: Double(rgb.greenComponent), blue: Double(rgb.blueComponent))
        stateLock.lock()
        defer { stateLock.unlock() }
        if let last = colors.last,
           last.keyPath == entry.keyPath,
           last.red == entry.red,
           last.green == entry.green,
           last.blue == entry.blue {
            return
        }
        colors.removeAll(where: { $0.keyPath == keyPath })
        colors.append(entry)
        colorsVersion += 1
        batch = nil
        let id = self.id
        let generation = self.generation
        if id != 0, generation == channel.generation {
            channel.send(generation: generation) { $0.setColor(id, keyPath: entry.keyPath, red: entry.red, green: entry.green, blue: entry.blue) }
        }
    }

    public func renderFrame(with index: Int32, into buffer: UnsafeMutablePointer<UInt8>, width: Int32, height: Int32, bytesPerRow: Int32) {
        _ = renderFrameIfPossible(with: index, into: buffer, width: width, height: height, bytesPerRow: bytesPerRow)
    }

    public func renderFrameWaiting(with index: Int32, into buffer: UnsafeMutablePointer<UInt8>, width: Int32, height: Int32, bytesPerRow: Int32, timeout: TimeInterval) -> Bool {
        guard index >= start, index <= end, LottieRenderXPCInterface.isValidFrame(width: width, height: height, bytesPerRow: bytesPerRow) else {
            return false
        }
        guard !pool.isMainThread() else {
            return renderFrameIfPossible(with: index, into: buffer, width: width, height: height, bytesPerRow: bytesPerRow)
        }
        let deadline = ProcessInfo.processInfo.systemUptime + max(0, timeout)
        while true {
            let remaining = deadline - ProcessInfo.processInfo.systemUptime
            if remaining <= 0 || pool.isPoisoned(key) {
                return false
            }
            if render(index, width: width, height: height, bytesPerRow: bytesPerRow, budget: remaining, deliver: { $0.getBytes(buffer, length: $0.length) }) {
                return true
            }
            Thread.sleep(forTimeInterval: min(0.01, max(0, deadline - ProcessInfo.processInfo.systemUptime)))
        }
    }

    public func renderFrameIfPossible(with index: Int32, into buffer: UnsafeMutablePointer<UInt8>, width: Int32, height: Int32, bytesPerRow: Int32) -> Bool {
        return render(index, width: width, height: height, bytesPerRow: bytesPerRow, budget: nil) { $0.getBytes(buffer, length: $0.length) }
    }

    private func render(_ index: Int32, width: Int32, height: Int32, bytesPerRow: Int32, budget: TimeInterval?, deliver: (NSData) -> Void) -> Bool {
        let deadline = budget.map { ProcessInfo.processInfo.systemUptime + $0 }
        guard index >= start, index <= end, LottieRenderXPCInterface.isValidFrame(width: width, height: height, bytesPerRow: bytesPerRow) else {
            return false
        }
        let frameBytes = LottieRenderXPCInterface.byteCount(height: height, bytesPerRow: bytesPerRow)
        let onMain = pool.isMainThread()
        if onMain {
            guard renderLock.try() else {
                return false
            }
        } else {
            renderLock.lock()
        }
        defer { renderLock.unlock() }

        stateLock.lock()
        if pool.hasTerminalFailure(key) {
            closeInstanceLocked()
            surface = nil
            stateLock.unlock()
            return false
        }
        let stride = lastIndex.map { Int(index) - Int($0) } ?? 0
        let sequential = stride >= 1 && stride <= Int(LottieRenderXPCInterface.maximumBatchStep)
        lastIndex = index
        if let batch = batch, let surface = surface, batch.generation == generation, generation == channel.generation, batch.colorsVersion == colorsVersion, batch.width == width, batch.height == height, batch.bytesPerRow == bytesPerRow {
            let offset = Int(index) - Int(batch.first)
            if offset >= 0, offset % Int(batch.step) == 0, offset / Int(batch.step) < Int(batch.count) {
                let copied = Self.copy(from: surface, offset: offset / Int(batch.step) * frameBytes, count: frameBytes, deliver: deliver)
                stateLock.unlock()
                return copied
            }
        }
        batch = nil
        if pool.isPoisoned(key) {
            closeInstanceLocked()
            surface = nil
            stateLock.unlock()
            return false
        }
        if let outstanding = outstanding {
            guard outstanding.isAnswered else {
                stateLock.unlock()
                return false
            }
            self.outstanding = nil
        }
        let needsOpen = !(generation == channel.generation && id != 0)
        if needsOpen && onMain {
            let ticket = LottieRenderTicket()
            outstanding = ticket
            stateLock.unlock()
            DispatchQueue.global(qos: .userInitiated).async { [weak self] in
                guard let self = self else {
                    return
                }
                self.renderLock.lock()
                _ = self.reopen()
                self.renderLock.unlock()
                self.stateLock.lock()
                ticket.isAnswered = true
                if self.outstanding === ticket {
                    self.outstanding = nil
                }
                self.stateLock.unlock()
            }
            return false
        }
        stateLock.unlock()

        var freshlyOpened = false
        if needsOpen {
            guard reopen(timeout: deadline.map { $0 - ProcessInfo.processInfo.systemUptime }) else {
                return false
            }
            freshlyOpened = true
        }

        stateLock.lock()
        var count = 1
        let step = sequential ? stride : 1
        let maxBatch = LottieRenderXPCInterface.batchCapacity(frameBytes: frameBytes)
        if sequential {
            count = Int(index) < Int(end) ? min(maxBatch, (Int(end) - 1 - Int(index)) / step + 1) : 1
            count = max(1, count)
        }
        let surfaceFrames: Int
        if surface == nil && Int(end) > Int(start) + 1 {
            surfaceFrames = max(count, min(maxBatch, Int(end) - Int(start)))
        } else {
            surfaceFrames = count
        }
        guard let surface = ensureSurface(byteCount: frameBytes * surfaceFrames, rowBytes: Int(bytesPerRow)) else {
            stateLock.unlock()
            return false
        }
        let request = RenderRequest(id: id, index: index, count: Int32(count), step: Int32(step), width: width, height: height, bytesPerRow: bytesPerRow, colorsVersion: colorsVersion, generation: generation, surface: surface, freshlyOpened: freshlyOpened)
        let pending: LottieRenderPending<RenderReply> = channel.request(generation: generation) { service, reply in
            service.render(request.id, frame: request.index, count: request.count, step: request.step, width: request.width, height: request.height, bytesPerRow: request.bytesPerRow, reply: { rendered, duration in
                reply((rendered, duration))
            })
        }
        let ticket = LottieRenderTicket()
        if onMain {
            outstanding = ticket
        }
        stateLock.unlock()

        let late: (RenderReply?) -> Void = { [weak self] reply in
            self?.settleLate(reply, request: request, ticket: ticket)
        }
        if onMain {
            pending.whenFinished(late)
            return false
        }
        pending.whenAbandoned(late)

        let outcome = pending.wait(timeout: max(0, min(pool.renderTimeout(), deadline.map { $0 - ProcessInfo.processInfo.systemUptime } ?? .infinity)))

        stateLock.lock()
        defer { stateLock.unlock() }
        switch outcome {
        case .timedOut:
            if !ticket.isAnswered {
                outstanding = ticket
            }
            restartCleanLoopLocked()
            return false
        case .failed:
            lostLocked(request)
            return false
        case let .value(reply):
            guard adoptLocked(reply, request: request) else {
                return false
            }
            return Self.copy(from: request.surface, offset: 0, count: frameBytes, deliver: deliver)
        }
    }

    private func settleLate(_ reply: RenderReply?, request: RenderRequest, ticket: LottieRenderTicket) {
        stateLock.lock()
        defer { stateLock.unlock() }
        ticket.isAnswered = true
        if outstanding === ticket {
            outstanding = nil
        }
        if let reply = reply {
            _ = adoptLocked(reply, request: request)
        } else {
            lostLocked(request)
        }
    }

    private func lostLocked(_ request: RenderRequest) {
        restartCleanLoopLocked()
        if request.generation == generation, request.id == id {
            abandonInstanceLocked()
        }
    }

    private func adoptLocked(_ reply: RenderReply, request: RenderRequest) -> Bool {
        guard !pool.hasTerminalFailure(key) else {
            closeInstanceLocked()
            surface = nil
            return false
        }
        guard channel.isCurrent(generation: request.generation) else {
            lostLocked(request)
            return false
        }
        guard request.colorsVersion == colorsVersion, request.generation == generation,
              request.id == id, surface === request.surface else { return false }
        guard reply.rendered == request.count, reply.duration.isFinite, reply.duration >= 0 else {
            restartCleanLoopLocked()
            if request.freshlyOpened {
                pool.recordFailure(key, "render refused after open")
            }
            if request.generation == generation, request.id == id {
                closeInstanceLocked()
            }
            return false
        }
        if pool.recordSlowRender(key, duration: reply.duration, frames: reply.rendered) {
            restartCleanLoopLocked()
        } else {
            noteCleanFramesLocked(first: request.index, count: reply.rendered, step: request.step)
        }
        if request.colorsVersion == colorsVersion, request.generation == generation, request.id == id, surface === request.surface {
            batch = (request.index, reply.rendered, request.step, request.width, request.height, request.bytesPerRow, request.colorsVersion, request.generation)
        }
        return true
    }

    private func restartCleanLoopLocked() {
        cleanCovered = nil
        cleanPassFinished = false
    }

    private func noteCleanFramesLocked(first: Int32, count: Int32, step: Int32) {
        let firstFrame = Int(first)
        let lastFrame = Int(first) + Int(count - 1) * Int(step)
        let contiguous = count == 1 || step == 1
        if cleanPassFinished, firstFrame <= Int(start) {
            pool.recordCleanLoop(key, since: cleanSince)
            restartCleanLoopLocked()
        }
        if contiguous, firstFrame == Int(start) {
            cleanSince = pool.clock()
            cleanCovered = lastFrame
            cleanPassFinished = false
        } else if let covered = cleanCovered, contiguous, firstFrame >= Int(start), firstFrame <= covered + 1 {
            cleanCovered = max(covered, lastFrame)
        } else {
            restartCleanLoopLocked()
        }
        if let covered = cleanCovered, covered >= Int(end) - 1 {
            cleanPassFinished = true
        }
    }

    static func copy(from surface: IOSurface, offset: Int, count: Int, deliver: (NSData) -> Void) -> Bool {
        guard surface.planeCount == 0, offset >= 0, count > 0, count <= LottieRenderXPCInterface.maximumFrameBytes,
              SurfaceBytes.contains(surface, offset: offset, count: count),
              surface.lock(options: .readOnly, seed: nil) == kIOReturnSuccess else { return false }
        defer { surface.unlock(options: .readOnly, seed: nil) }
        guard let bytes = BMSurfaceCreateBytesNoCopy(surface as IOSurfaceRef, offset, count, false) as NSData?, bytes.length == count else { return false }
        deliver(bytes)
        return true
    }

    private func closeInstance() {
        stateLock.lock()
        closeInstanceLocked()
        stateLock.unlock()
    }

    private func closeInstanceLocked() {
        let id = self.id
        if id != 0, generation == channel.generation {
            channel.close(id, slot: instanceSlot, key: key, pool: pool, generation: generation)
        } else {
            pool.charge(instanceSlot, key: key, while: "drawing it")
        }
        forgetInstanceLocked()
    }

    private func abandonInstanceLocked() {
        pool.charge(instanceSlot, key: key, while: "drawing it")
        forgetInstanceLocked()
    }

    private func forgetInstanceLocked() {
        id = 0
        instanceSlot = nil
        generation = -1
        attachedGeneration = -1
        batch = nil
    }

    private func reopen(timeout: TimeInterval? = nil) -> Bool {
        guard !pool.isPoisoned(key) else {
            return false
        }
        if let timeout = timeout, timeout <= 0 {
            return false
        }
        closeInstance()
        switch LottieRemoteRenderer.open(json, options: options, key: key, channel: channel, pool: pool, timeout: timeout) {
        case let .opened(id, _, _, _, generation, slot):
            stateLock.lock()
            defer { stateLock.unlock() }
            self.id = id
            self.generation = generation
            self.instanceSlot = slot
            attachedGeneration = -1
            batch = nil
            restartCleanLoopLocked()
            for entry in colors {
                channel.send(generation: generation) { $0.setColor(id, keyPath: entry.keyPath, red: entry.red, green: entry.green, blue: entry.blue) }
            }
            return true
        case .refused:
            pool.recordFailure(key, "reopen refused")
            return false
        case .full:
            pool.log?("the lottie service connection is at its instance limit")
            return false
        case .lost:
            return false
        case let .timedOut(pending):
            stateLock.lock()
            outstanding = pending
            stateLock.unlock()
            return false
        }
    }

    private func ensureSurface(byteCount: Int, rowBytes: Int) -> IOSurface? {
        if let surface = surface, surface.allocationSize >= byteCount {
            if attachedGeneration != generation {
                let id = self.id
                let generation = self.generation
                channel.send(generation: generation) { $0.attach(id, surface: surface) }
                attachedGeneration = generation
                surfaceAttachCount += 1
            }
            return surface
        }
        guard let surface = LottieRenderXPCInterface.makeSurface(byteCount: byteCount, rowBytes: rowBytes) else {
            return nil
        }
        self.surface = surface
        let id = self.id
        let generation = self.generation
        channel.send(generation: generation) { $0.attach(id, surface: surface) }
        attachedGeneration = generation
        surfaceAttachCount += 1
        return surface
    }
}
