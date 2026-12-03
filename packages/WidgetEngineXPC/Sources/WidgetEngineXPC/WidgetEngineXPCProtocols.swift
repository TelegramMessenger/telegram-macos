import Foundation
import LoomWireBytes
import WidgetSandbox

@objc public protocol WidgetEngineServiceXPC {
    func open(features: String, backend: String, reply: @escaping (String?) -> Void)
    func prewarm()
    func start(html: String, config: SandboxConfigWire)
    func event(_ json: String)
    func activationEvent(_ json: String, gesture: Int)
    func frame(_ time: Double)
    func viewport(width: Double, height: Double, dpr: Double)
    func resize(_ json: String)
    func theme(_ theme: String, params: NSDictionary)
    func contentSafeArea(_ area: Data)
    func setData(chatData: String?, publicData: String?)
    func setVisible(_ visible: Bool)
    func press(began: Bool)
    func stop(_ reason: String)
    func answer(request id: Int, answered: Bool, result: String?, failure: String?)
    func morph(_ html: String, reply: @escaping (Bool) -> Void)
    func evaluate(_ code: String, reply: @escaping (String?) -> Void)
    func collectGarbage()
    func holdPriority(_ reply: @escaping () -> Void)
    func releasePriority()
    func ping(_ reply: @escaping (Int32) -> Void)
}

@objc public protocol WidgetEngineClientXPC {
    func taskStarted()
    func taskCompleted()
    func ops(_ json: String, canvas: Data?)
    func binaryOps(words: Data, strings: Data, canvas: Data?)
    func query(_ json: String, reply: @escaping (String, Data?) -> Void)
    func listen(_ json: String)
    func preventDefault(_ json: String)
    func anim(_ json: String)
    func requestsFrame()
    func log(_ level: String, text: String)
    func diag(_ kind: String, detail: String)
    func bridge(_ method: String, args: Data)
    func copyText(_ text: String)
    func request(_ id: Int, data: String, wallet: Bool)
    func wallet(_ id: Int, payload: Data)
    func storage(_ payload: Data)
    func resizeAnchor(_ edge: String)
    func watchesPublicData(_ on: Bool)
    func loaded()
    func stats(_ values: Data)
    func died(_ reason: String)
}

public enum WidgetEngineXPCInterface {
    public static let bundleName = "WidgetService.xpc"
    public static let openTimeout: TimeInterval = 15
    public static let closeTimeout: TimeInterval = 15

    public static func service() -> NSXPCInterface {
        return NSXPCInterface(with: WidgetEngineServiceXPC.self)
    }

    public static func client() -> NSXPCInterface {
        return NSXPCInterface(with: WidgetEngineClientXPC.self)
    }

    public static func encode(doubles: [Double]) -> Data {
        var bytes = Data(capacity: doubles.count * 8)
        for value in doubles { LoomWireBytes.append(value.bitPattern, to: &bytes) }
        return bytes
    }

    public static func decode(doubles data: Data, max: Int) -> [Double]? {
        guard data.count % 8 == 0, data.count / 8 <= max else { return nil }
        var result: [Double] = []
        result.reserveCapacity(data.count / 8)
        for offset in stride(from: data.startIndex, to: data.endIndex, by: 8) {
            let value = Double(bitPattern: LoomWireBytes.word(data, at: offset, as: UInt64.self))
            guard value.isFinite else { return nil }
            result.append(value)
        }
        return result
    }

    public static func strings(_ dictionary: NSDictionary) -> [String: String]? {
        guard dictionary.count <= 4096, let strings = dictionary as? [String: String],
              strings.allSatisfy({ $0.key.utf8.count <= 4096 && $0.value.utf8.count <= 1 << 20 }) else { return nil }
        return strings
    }

    public static func encode(features: Set<String>) -> String {
        return Array(features).sorted().joined(separator: ",")
    }

    public static func decode(features: String) -> Set<String> {
        return Set(features.split(separator: ",").map(String.init).filter { !$0.isEmpty })
    }
}
