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
    public static let threadCrash = IsolatedOperationID(rawValue: 16)
    public static let progress = IsolatedOperationID(rawValue: 17)
    public static let bundle = IsolatedOperationID(rawValue: 18)
    public static let carriedCrash = IsolatedOperationID(rawValue: 19)
    public static let lateCrash = IsolatedOperationID(rawValue: 20)
    public static let fault = IsolatedOperationID(rawValue: 21)
    public static let overflow = IsolatedOperationID(rawValue: 22)
    public static let largeReplyBytes = 4 << 20

    public static let helper = IsolatedHelper(name: name, operations: operations)
    public static let readingHelper = IsolatedHelper(name: name, operations: operations, files: ["IsolatedFixture.dat", "IsolatedFixture.folder"])
    public static let concurrentHelper = IsolatedHelper(name: name, operations: operations, maximumConcurrentRequests: 4, blamesCrashes: true, messages: channelLimits)
    public static let channelLimits = IsolatedMessageLimits.channels(maximumMessageBytes: largeReplyBytes)
    public static let channelEcho: UInt16 = 1, channelQuestion: UInt16 = 2, channelCrash: UInt16 = 3, channelEnd: UInt16 = 4
    private static let operations = [.echo, operation(crash), operation(threadCrash), operation(carriedCrash), operation(lateCrash), operation(fault), operation(overflow), operation(stall, timeLimit: 0.6), operation(spin, timeLimit: 20), operation(pause, timeLimit: 10)]
        + [memory, file, network, process, descriptors, identity, processID, signal, windows, bundle].map { operation($0, timeLimit: 10) }
        + [IsolatedOperation(id: large, maximumRequestBytes: largeReplyBytes, maximumReplyBytes: largeReplyBytes, timeLimit: 10,
                             validateRequest: { _ in true }, validateReply: { $0 == $1 }),
           IsolatedOperation(id: progress, maximumRequestBytes: 4096, maximumReplyBytes: 4, timeLimit: 10, requestAttachments: .none, replyAttachments: .none,
                             reportsProgress: true, validateRequest: { !$0.data.isEmpty }, validateReply: { reply, _ in reply.data.count == 4 })]

    private static func operation(_ id: IsolatedOperationID, timeLimit: TimeInterval = 2) -> IsolatedOperation {
        IsolatedOperation(id: id, maximumRequestBytes: 4096, maximumReplyBytes: 4, timeLimit: timeLimit,
                          validateRequest: { !$0.isEmpty }, validateReply: { reply, _ in reply.count == 4 })
    }

    public static func channels() -> IsolatedChannelHost {
        IsolatedChannelHost(limits: channelLimits, maximumChannels: 4) { channel, _, body in
            guard !body.isEmpty else { return nil }
            return IsolatedChannel.Handlers(onMessage: { message in
                switch message.kind {
                case channelEcho: message.reply.map { $0(message.body) } ?? channel.send(channelEcho, body + message.body)
                case channelQuestion: channel.send(channelQuestion, channel.callAndWait(channelQuestion, message.body, timeout: 10) ?? Data())
                case channelCrash: isolated_probe_crash()
                default: channel.close()
                }
            }, onEnd: {})
        }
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
        case fault: isolated_probe_fault()
        case overflow: isolated_probe_overflow()
        case threadCrash:
            Thread.detachNewThread { isolated_probe_crash() }
            while true { Thread.sleep(forTimeInterval: 1) }
        case carriedCrash:
            let owner = IsolatedCrashOwner.current()
            Thread.detachNewThread {
                IsolatedCrashOwner.adopt(owner)
                isolated_probe_crash()
            }
            while true { Thread.sleep(forTimeInterval: 1) }
        case lateCrash:
            Thread.detachNewThread {
                Thread.sleep(forTimeInterval: 0.3)
                isolated_probe_crash()
            }
            return .success(word(0))
        case progress:
            for step in 0...4 { request.control.report(Double(step) / 4) }
            Thread.sleep(forTimeInterval: 0.1)
            return .success(word(0))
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
        case bundle: return .success(word(Bundle.main.bundleURL.appendingPathComponent(name + ".exe").path.lowercased() == URL(fileURLWithPath: CommandLine.arguments[0]).path.lowercased() ? 0 : 1))
        case windows: return .success(word(isolated_probe_windows(text)))
        default: break
        }
        return .failure(.unsupportedInput)
    }

    private static func word(_ value: Int32) -> Data { Data((0..<4).map { UInt8(truncatingIfNeeded: value >> (24 - 8 * $0)) }) }
    public static func value(_ word: Data) -> Int32 { word.reduce(0) { $0 << 8 | Int32($1) } }
}
