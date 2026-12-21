import Foundation
import LoomCore

public protocol LoomArgument {
    init?(loomArgument value: Value)
    static var loomMissing: Self? { get }
}

extension LoomArgument {
    public static var loomMissing: Self? { nil }

    @inlinable
    public static func loomArgument(_ args: [Value], _ index: Int) -> Self? {
        args.indices.contains(index) ? Self(loomArgument: args[index]) : loomMissing
    }

    fileprivate static func decodeArgument(_ value: Value?) throws -> Self {
        guard let argument = value.map(Self.init(loomArgument:)) ?? loomMissing else { throw ArgumentError.invalid }
        return argument
    }
}

extension Value: LoomArgument, LoomValueConvertible {
    public init?(loomArgument value: Value) { self = value }
    public static var loomMissing: Value? { .null }
    public var loomValue: Value { self }
}

extension String: LoomArgument, LoomValueConvertible {
    public init?(loomArgument value: Value) { self = value.text }
    public var loomValue: Value { .string(self) }
}

extension Bool: LoomArgument, LoomValueConvertible {
    public init?(loomArgument value: Value) { self = value.isTruthy }
    public var loomValue: Value { .bool(self) }
}

extension LoomArgument where Self: FixedWidthInteger {
    public init?(loomArgument value: Value) {
        guard let number = value.asInt else { return nil }
        self.init(exactly: number)
    }
}

extension Int: LoomArgument, LoomValueConvertible {
    public var loomValue: Value { .int(self) }
}

extension Int32: LoomArgument, LoomValueConvertible {
    public var loomValue: Value { .int(Int(self)) }
}

extension Int64: LoomArgument {}

extension Double: LoomArgument, LoomValueConvertible {
    public init?(loomArgument value: Value) {
        guard let number = value.asFiniteDouble else { return nil }
        self = number
    }
    public var loomValue: Value { .double(self) }
}

extension LoomRecord: LoomArgument, LoomValueConvertible {
    public init?(loomArgument value: Value) {
        guard case let .record(record) = value else { return nil }
        self = record
    }
    public var loomValue: Value { .record(self) }
}

extension Array: LoomArgument where Element: LoomArgument {
    public init?(loomArgument value: LoomCore.Value) {
        guard let list = value.asList else { return nil }
        guard let decoded = try? list.map(Element.decodeArgument) else { return nil }
        self = decoded
    }
}

extension Optional: LoomArgument where Wrapped: LoomArgument {
    public init?(loomArgument value: LoomCore.Value) {
        self = value.isNull ? nil : Wrapped(loomArgument: value)
    }

    public static var loomMissing: Wrapped?? { .some(nil) }
}

public protocol LoomValueConvertible {
    var loomValue: Value { get }
}

extension Array: LoomValueConvertible where Element: LoomValueConvertible {
    public var loomValue: LoomCore.Value { .list(map(\.loomValue)) }
}

extension Dictionary: LoomValueConvertible where Key == String, Value: LoomValueConvertible {
    public var loomValue: LoomCore.Value { .record(mapValues(\.loomValue)) }
}

extension Optional: LoomValueConvertible where Wrapped: LoomValueConvertible {
    public var loomValue: LoomCore.Value { self?.loomValue ?? .null }
}

public protocol LoomEncodableRecord: Encodable, LoomValueConvertible {}

extension LoomEncodableRecord {
    public var loomValue: Value { (try? LoomValueEncoder.encode(self)) ?? .null }
}

public struct LoomEmit {
    public let call: LoomCall
    public let update: (Value) -> Void

    public func callAsFunction(_ value: Value) { update(value) }

    @_disfavoredOverload
    public func callAsFunction<T: LoomValueConvertible>(_ value: T) { update(value.loomValue) }
}

extension LoomCall {
    @_disfavoredOverload
    public func reply<T: LoomValueConvertible>(_ value: T) { reply(value.loomValue) }
}

enum LoomBindingFailure {
    static var report: (String, [Value]) -> Void = { _, _ in }
}

private enum ArgumentError: Error { case invalid }

private func invokeBinding<each T, R>(_ body: (repeat each T) -> R, _ arguments: repeat each T) -> R {
    body(repeat each arguments)
}

public protocol LoomRowDataSource: AnyObject { func rowData(key: Int, revision: Int) -> Value }

extension LoomLibraries {
    public var bind: LoomBind { LoomBind(self) }
    public static func rowData(_ source: any LoomRowDataSource) -> LoomLibraries {
        let data = LoomLibraries([LoomTelegramLibraries.app])
        data.bindPure("app.rowData") { [weak source] (key: Int, revision: Int) in Thread.isMainThread ? source?.rowData(key: key, revision: revision) ?? .null : .null }
        return data
    }

    public func bindAction<each A: LoomArgument>(_ name: String, _ body: @escaping (repeat each A, LoomCall) -> Void) {
        implementAction(name) { args, call in
            var arguments = args[...]
            do { try invokeBinding(body, repeat (each A).decodeArgument(arguments.popFirst()), call) }
            catch { LoomBindingFailure.report(name, args) }
        }
    }

    public func bindAsync<each A: LoomArgument>(_ name: String, _ body: @escaping (repeat each A, LoomCall) -> Void) {
        implementAsync(name) { args, call in
            var arguments = args[...]
            do { try invokeBinding(body, repeat (each A).decodeArgument(arguments.popFirst()), call) }
            catch {
                LoomBindingFailure.report(name, args)
                call.fail(.string("invalid arguments"))
            }
        }
    }

    public func bindSource<each A: LoomArgument>(_ name: String, _ body: @escaping (repeat each A, LoomEmit) -> () -> Void) {
        implementSource(name) { args, call, update in
            var arguments = args[...]
            do { return try invokeBinding(body, repeat (each A).decodeArgument(arguments.popFirst()), LoomEmit(call: call, update: update)) }
            catch {
                LoomBindingFailure.report(name, args)
                return {}
            }
        }
    }

    public func bindPure<each A: LoomArgument, R: LoomValueConvertible>(_ name: String, _ body: @escaping (repeat each A) -> R) {
        implement(name) { args in
            var arguments = args[...]
            do { return try body(repeat (each A).decodeArgument(arguments.popFirst())).loomValue }
            catch {
                LoomBindingFailure.report(name, args)
                return .null
            }
        }
    }
}

public struct LoomBind {
    public let libraries: LoomLibraries

    public init(_ libraries: LoomLibraries) {
        self.libraries = libraries
    }
}
