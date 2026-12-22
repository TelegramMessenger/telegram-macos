import Foundation
import NetworkPrimitives

private var bridgingTrace: ((String?, String?) -> Void)?
private var bridgingShortTrace: ((String?, String?) -> Void)?

public func setBridgingTraceFunction(_ f: @escaping (String?, String?) -> Void) {
    bridgingTrace = f
}

public func setBridgingShortTraceFunction(_ f: @escaping (String?, String?) -> Void) {
    bridgingShortTrace = f
}

public func NetworkRegisterLoggingFunction() {
    MTLogSetLoggingFunction { bridgingTrace?("MT", $0) }
    MTLogSetShortLoggingFunction { bridgingShortTrace?("MT", $0) }
}

public func NetworkSetLoggingEnabled(_ value: Bool) {
    MTLogSetEnabled(value)
}
