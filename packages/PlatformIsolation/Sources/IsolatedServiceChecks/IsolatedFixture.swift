import Foundation
import IsolatedServiceFixtures
import IsolatedServiceProbes
import PlatformServices

public enum IsolatedFixture {
    public static let name = "IsolatedFixtureHelper"
    public static let crash = IsolatedOperationID(rawValue: 2)
    public static let stall = IsolatedOperationID(rawValue: 3)
    public static let spin = IsolatedOperationID(rawValue: 4)
    public static let memory = IsolatedOperationID(rawValue: 5)
    public static let file = IsolatedOperationID(rawValue: 6)
    public static let network = IsolatedOperationID(rawValue: 7)
    public static let process = IsolatedOperationID(rawValue: 8)
    public static let descriptors = IsolatedOperationID(rawValue: 9)
    public static let identity = IsolatedOperationID(rawValue: 10)
    public static let large = IsolatedOperationID(rawValue: 11)
    public static let processID = IsolatedOperationID(rawValue: 12)
    public static let signal = IsolatedOperationID(rawValue: 13)
    public static let windows = IsolatedOperationID(rawValue: 14)
    public static let pause = IsolatedOperationID(rawValue: 15)
    public static let largeReplyBytes = 4 << 20

    public static let helper = IsolatedHelper(name: name, operations: operations)
    public static let concurrentHelper = IsolatedHelper(name: name, operations: operations, maximumConcurrentRequests: 4, blamesCrashes: true)
    private static let operations = [.echo, operation(crash), operation(stall, timeLimit: 0.6), operation(spin, timeLimit: 20), operation(pause, timeLimit: 10)]
        + [memory, file, network, process, descriptors, identity, processID, signal, windows].map { operation($0, timeLimit: 10) }
        + [IsolatedOperation(id: large, maximumRequestBytes: largeReplyBytes, maximumReplyBytes: largeReplyBytes, timeLimit: 10,
                             validateRequest: { _ in true }, validateReply: { $0 == $1 })]

    private static func operation(_ id: IsolatedOperationID, timeLimit: TimeInterval = 2) -> IsolatedOperation {
        IsolatedOperation(id: id, maximumRequestBytes: 4096, maximumReplyBytes: 4, timeLimit: timeLimit,
                          validateRequest: { !$0.isEmpty }, validateReply: { reply, _ in reply.count == 4 })
    }

    public static func run(_ request: IsolatedHelperRequest, isCancelled: @escaping () -> Bool) -> Result<Data, IsolatedFailureCode> {
        let text = String(decoding: request.payload, as: UTF8.self)
        switch request.operation {
        case .echo where request.payload == IsolatedGoldenFrames.payload && request.id == 2: return .failure(.malformedInput)
        case .echo where request.payload == IsolatedGoldenFrames.payload && request.id == 3:
            while !isCancelled() { Thread.sleep(forTimeInterval: 0.005) }
            return .failure(.cancelled)
        case .echo, large: return .success(request.payload)
        case crash: isolated_probe_crash()
        case stall: while true { Thread.sleep(forTimeInterval: 1) }
        case spin: isolated_probe_spin()
        case pause:
            Thread.sleep(forTimeInterval: (TimeInterval(text) ?? 0) / 1000)
            return .success(word(0))
        case memory: return .success(word(isolated_probe_memory(UInt64(text) ?? 0)))
        case file: return .success(word(isolated_probe_file(text)))
        case network: return .success(word(isolated_probe_network(UInt16(text) ?? 0)))
        case process: return .success(word(isolated_probe_process()))
        case descriptors: return .success(word(isolated_probe_descriptors()))
        case identity: return .success(word(isolated_probe_identity()))
        case signal: return .success(word(isolated_probe_signal(Int32(text) ?? 0)))
        case processID: return .success(word(ProcessInfo.processInfo.processIdentifier))
        case windows: return .success(word(isolated_probe_windows(text)))
        default: break
        }
        return .failure(.unsupportedInput)
    }

    private static func word(_ value: Int32) -> Data { Data((0..<4).map { UInt8(truncatingIfNeeded: value >> (24 - 8 * $0)) }) }
    public static func value(_ word: Data) -> Int32 { word.reduce(0) { $0 << 8 | Int32($1) } }
}
