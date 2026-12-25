import Foundation
import NetworkPrimitives

private var bridgingTrace: ((String?, String?) -> Void)?

public func setBridgingTraceFunction(_ f: @escaping (String?, String?) -> Void) {
    bridgingTrace = f
}

public func setBridgingShortTraceFunction(_ f: @escaping (String?, String?) -> Void) {}

public func NetworkRegisterLoggingFunction() {
    MTLogSetLoggingFunction { bridgingTrace?("MT", $0) }
}

public func NetworkSetLoggingEnabled(_ value: Bool) {
    MTLogSetEnabled(value)
}
